import Foundation
import Observation

private let diagnosticsEnabledKey = "esj.diagnosticsEnabled"

@MainActor
@Observable
final class Diagnostics {
    static let shared = Diagnostics()

    private static let maxEntries = 600
    private static let maxFileBytes = 512 * 1024
    nonisolated(unsafe) private static let ioQueue = DispatchQueue(label: "com.iamnewhands.esjzone.diagnostics", qos: .utility)
    nonisolated(unsafe) private static let stateLock = NSLock()
    nonisolated(unsafe) private static var cachedEnabled = false
    nonisolated(unsafe) private static var pendingLines: [String] = []
    nonisolated(unsafe) private static var flushScheduled = false
    nonisolated(unsafe) private static let fileURL: URL = LocalStore.url(for: "diagnostics.log")
    nonisolated(unsafe) private static let lineFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: diagnosticsEnabledKey)
            Self.setCachedEnabled(enabled)
            append("Diag", enabled ? "日志记录已开启" : "日志记录已关闭")
        }
    }

    private(set) var entries: [String] = []

    private init() {
        enabled = UserDefaults.standard.bool(forKey: diagnosticsEnabledKey)
        Self.setCachedEnabled(enabled)
        if let data = try? Data(contentsOf: Self.fileURL), let text = String(data: data, encoding: .utf8) {
            entries = Array(text.split(separator: "\n").map(String.init).suffix(Self.maxEntries))
        }
    }

    nonisolated private static func setCachedEnabled(_ value: Bool) {
        stateLock.lock()
        cachedEnabled = value
        stateLock.unlock()
    }

    nonisolated private static func isEnabledCached() -> Bool {
        stateLock.lock()
        let value = cachedEnabled
        stateLock.unlock()
        return value
    }

    nonisolated static func log(_ category: String, _ message: String) {
        guard isEnabledCached() else { return }
        let line = formattedLine(category: category, message: message)
        Task { @MainActor in
            Diagnostics.shared.appendPrepared(line)
        }
    }

    nonisolated private static func formattedLine(category: String, message: String) -> String {
        let timestamp = lineFormatter.string(from: Date())
        return "[\(timestamp)] [\(category)] \(message)"
    }

    func clear() {
        entries.removeAll()
        Self.stateLock.lock()
        Self.pendingLines.removeAll()
        Self.stateLock.unlock()
        let url = Self.fileURL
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
        let url = Self.fileURL
        let maxBytes = Self.maxFileBytes
        Self.stateLock.lock()
        Self.pendingLines.append(line)
        let shouldSchedule = !Self.flushScheduled
        if shouldSchedule { Self.flushScheduled = true }
        Self.stateLock.unlock()
        guard shouldSchedule else { return }
        Self.ioQueue.asyncAfter(deadline: .now() + 0.4) {
            Self.flushPending(url: url, maxBytes: maxBytes)
        }
    }

    nonisolated private static func flushPending(url: URL, maxBytes: Int) {
        stateLock.lock()
        let lines = pendingLines
        pendingLines.removeAll(keepingCapacity: true)
        flushScheduled = false
        stateLock.unlock()
        guard !lines.isEmpty else { return }
        var data = (try? Data(contentsOf: url)) ?? Data()
        if let batch = (lines.joined(separator: "\n") + "\n").data(using: .utf8) {
            data.append(batch)
        }
        if data.count > maxBytes {
            let text = String(decoding: data, as: UTF8.self)
            let tail = text.split(separator: "\n").suffix(300).joined(separator: "\n") + "\n"
            data = Data(tail.utf8)
        }
        try? data.write(to: url, options: .atomic)
    }
}
