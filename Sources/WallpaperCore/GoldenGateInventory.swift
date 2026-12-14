import Darwin
import Foundation

/// The app and the installer share this read-only inventory of local aerials.
struct GoldenGateInventory: Sendable {
    enum Shot: String, CaseIterable, Sendable {
        case day = "GG_A_DAY"
        case sunset = "GG_A_SUNSET"
        case twilight = "GG_A_EVENING"
        case night = "GG_A_NIGHT"
    }

    struct Asset: Sendable {
        let shot: Shot
        let id: String
        let localURL: URL
    }

    private struct FileID: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    static let systemRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.apple.wallpaper", isDirectory: true)
    static let systemManifest = URL(
        fileURLWithPath:
            "/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/Resources/entries.json"
    )

    let assets: [Asset]
    var isComplete: Bool { assets.count == Shot.allCases.count }

    var report: String {
        let heading = "Golden Gate \(assets.count)/\(Shot.allCases.count)"
        let rows = Shot.allCases.map { shot in
            let present = assets.contains { $0.shot == shot }
            return "\(present ? "[x]" : "[ ]") \(shot.rawValue)"
        }
        return ([heading] + rows).joined(separator: "\n")
    }

    init(wallpaperRoot: URL, bundledManifest: URL = Self.systemManifest) throws {
        let aerials = wallpaperRoot.appendingPathComponent("aerials")
        let videos = aerials.appendingPathComponent("videos", isDirectory: true)
        guard FileManager.default.fileExists(atPath: videos.path) else {
            assets = []
            return
        }
        let live = aerials.appendingPathComponent("manifest/entries.json")
        let manifest = FileManager.default.fileExists(atPath: live.path) ? live : bundledManifest
        guard FileManager.default.fileExists(atPath: manifest.path) else {
            assets = []
            return
        }
        let (handle, _) = try Self.openFile(manifest)
        defer { try? handle.close() }
        guard let data = try handle.readToEnd(),
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let entries = json["assets"] as? [Any]
        else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let records = entries.compactMap { $0 as? [String: Any] }
        var seenIDs = Set<UUID>()
        var seenFiles = Set<FileID>()
        assets = Shot.allCases.compactMap { shot in
            let matches = records.filter { $0["shotID"] as? String == shot.rawValue }
            guard matches.count == 1, let id = matches.first?["id"] as? String,
                let uuid = UUID(uuidString: id), uuid.uuidString == id.uppercased(),
                !seenIDs.contains(uuid)
            else { return nil }
            let url = videos.appendingPathComponent("\(id).mov")
            guard let file = try? Self.completeVideo(at: url),
                seenFiles.insert(file).inserted
            else { return nil }
            seenIDs.insert(uuid)
            return Asset(shot: shot, id: id, localURL: url)
        }
    }

    private static func openFile(_ url: URL) throws -> (FileHandle, FileID) {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            close(fd)
            throw CocoaError(.fileReadInvalidFileName)
        }
        let identity = FileID(device: info.st_dev, inode: info.st_ino)
        return (FileHandle(fileDescriptor: fd, closeOnDealloc: true), identity)
    }

    /// Check the top-level QuickTime boxes without reading or decoding the media payload.
    private static func completeVideo(at url: URL) throws -> FileID? {
        let (handle, identity) = try openFile(url)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        guard length > 1_000_000 else { return nil }
        var offset: UInt64 = 0
        var required: Set<String> = ["ftyp", "moov", "mdat"]
        while offset < length {
            try handle.seek(toOffset: offset)
            guard let header = try handle.read(upToCount: 8), header.count == 8 else { return nil }
            var size = header.prefix(4).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            let type = String(decoding: header.suffix(4), as: UTF8.self)
            var headerSize: UInt64 = 8
            if size == 1 {
                guard let extended = try handle.read(upToCount: 8), extended.count == 8 else { return nil }
                size = extended.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                headerSize = 16
            }
            // An open-ended box (size zero) cannot prove the transfer is finished.
            guard size >= headerSize, size <= length - offset else { return nil }
            if size > headerSize { required.remove(type) }
            offset += size
        }
        return required.isEmpty ? identity : nil
    }
}
