import Foundation

enum LocalStore {
    private static let ioQueue = DispatchQueue(label: "com.iamnewhands.esjzone.localstore", qos: .utility)

    static var rootDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("Esjzone", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func url(for name: String) -> URL {
        rootDirectory.appendingPathComponent(name)
    }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        let file = url(for: name)
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        let file = url(for: name)
        ioQueue.async {
            guard let data = try? JSONEncoder().encode(value) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }

    static func delete(_ name: String) {
        let file = url(for: name)
        ioQueue.async {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
