import Foundation
import Observation

private let diagnosticsEnabledKey = "esj.diagnosticsEnabled"

@MainActor
@Observable
final class Diagnostics {
    static let shared = Diagnostics()

    private static let maxEntries = 600
    private static let maxFileBytes = 512 * 1024
    private static let ioQueue = DispatchQueue(label: "com.iamnewhands.esjzone.diagnostics", qos: .utility)

    var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: diagnosticsEnabledKey)
            append("Diag", enabled ? "日志记录已开启" : "日志记录已关闭")
        }
    }

    private(set) var entries: [String] = []
    private let fileURL: URL

    private init() {
        enabled = UserDefaults.standard.bool(forKey: diagnosticsEnabledKey)
        fileURL = LocalStore.url(for: "diagnostics.log")
        if let data = try? Data(contentsOf: fileURL), let text = String(data: data, encoding: .utf8) {
            entries = Array(text.split(separator: "\n").map(String.init).suffix(Self.maxEntries))
        }
    }

    nonisolated static func log(_ category: String, _ message: String) {
        guard UserDefaults.standard.bool(forKey: diagnosticsEnabledKey) else { return }
        let line = formattedLine(category: category, message: message)
        Task { @MainActor in
            Diagnostics.shared.appendPrepared(line)
        }
    }

    nonisolated private static func formattedLine(category: String, message: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return "[\(formatter.string(from: Date()))] [\(category)] \(message)"
    }

    func clear() {
        entries.removeAll()
        let url = fileURL
        Self.ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    var exportText: String {
        entries.joined(separator: "\n")
    }

    private func appendPrepared(_ line: String) {
        guard enabled else { return }
        entries.append(line)
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
        persist(line)
    }

    private func append(_ category: String, _ message: String) {
        let line = Self.formattedLine(category: category, message: message)
        entries.append(line)
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
        persist(line)
    }

    private func persist(_ line: String) {
        let url = fileURL
        let maxBytes = Self.maxFileBytes
        let snapshot = entries.suffix(300).joined(separator: "\n") + "\n"
        Self.ioQueue.async {
            var data = (try? Data(contentsOf: url)) ?? Data()
            if let lineData = (line + "\n").data(using: .utf8) {
                data.append(lineData)
            }
            if data.count > maxBytes {
                data = Data(snapshot.utf8)
            }
            try? data.write(to: url, options: .atomic)
        }
    }
}
