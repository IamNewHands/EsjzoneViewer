import SwiftUI
import UIKit
import Observation

enum UpdateInstaller {
    static let lcSignScheme = "loadcontroller://"

    @MainActor
    static var isLCSignInstalled: Bool {
        guard let url = URL(string: lcSignScheme) else { return false }
        return UIApplication.shared.canOpenURL(url)
    }
}

@MainActor
@Observable
final class UpdateDownloader {
    var isDownloading = false
    var progress: Double = 0
    var error: String?
    var downloadedFile: URL?

    @ObservationIgnored private var session: URLSession?
    @ObservationIgnored private var task: URLSessionDownloadTask?
    @ObservationIgnored private var delegate: UpdateDownloadDelegate?

    func start(urlString: String, fileName: String) {
        guard !isDownloading, let url = URL(string: urlString) else { return }
        error = nil
        downloadedFile = nil
        progress = 0
        isDownloading = true

        let delegate = UpdateDownloadDelegate(fileName: fileName) { [weak self] value in
            Task { @MainActor [weak self] in
                self?.progress = value
            }
        } onFinish: { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isDownloading = false
                self.task = nil
                self.session?.finishTasksAndInvalidate()
                self.session = nil
                switch result {
                case .success(let file):
                    self.progress = 1
                    self.downloadedFile = file
                case .failure(let failure):
                    if (failure as NSError).code != NSURLErrorCancelled {
                        self.error = failure.localizedDescription
                    }
                }
            }
        }
        self.delegate = delegate

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        self.session = session
        let task = session.downloadTask(with: url)
        self.task = task
        task.resume()
    }

    func cancel() {
        task?.cancel()
        task = nil
        session?.invalidateAndCancel()
        session = nil
        isDownloading = false
    }
}

private final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let fileName: String
    private let onProgress: (Double) -> Void
    private let onFinish: (Result<URL, Error>) -> Void
    private let lock = NSLock()
    private var finished = false
    private var lastProgress = -1.0

    init(
        fileName: String,
        onProgress: @escaping (Double) -> Void,
        onFinish: @escaping (Result<URL, Error>) -> Void
    ) {
        self.fileName = fileName
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let value = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1)
        if value - lastProgress >= 0.01 || value >= 1 {
            lastProgress = value
            onProgress(value)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let safeName = (fileName as NSString).lastPathComponent
        let finalName = safeName.isEmpty ? "update.ipa" : safeName
        do {
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Updates", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(finalName)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            complete(.success(destination))
        } catch {
            complete(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            complete(.failure(error))
        }
    }

    private func complete(_ result: Result<URL, Error>) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        onFinish(result)
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
