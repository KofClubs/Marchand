import Foundation

/// Keeps the current log and one previous log, both private to the user.
final class LocalLog {
    private let url: URL

    init(url: URL) { self.url = url }

    func write(_ message: String) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 1_048_576 {
                let previous = url.appendingPathExtension("previous")
                if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
                try fm.moveItem(at: url, to: previous)
            }
            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
            fputs("Marchand could not write to the diagnostic log.\n", stderr)
        }
    }
}

/// Atomic writes keep readers from seeing a partially written JSON file.
enum PrivateFile {
    static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
