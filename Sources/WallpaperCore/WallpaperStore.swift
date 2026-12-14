import Darwin
import Foundation

/// Updates wallpaper and screen saver settings and keeps a backup for recovery.
/// Checks for external changes before writing and verifies each update on disk.
public struct WallpaperStore {
    public let indexURL: URL
    public let backupURL: URL
    // Tests use this hook to simulate a concurrent write.
    var beforeCommit: (() throws -> Void)?
    var reloadAgent: () throws -> Void = { try WallpaperStore.requestAgentReload() }

    public init(indexURL: URL, backupURL: URL) {
        self.indexURL = indexURL.standardizedFileURL
        self.backupURL = backupURL.standardizedFileURL
    }

    public func selectedAssetIDs() throws -> [String] {
        try WallpaperTransform.selectedAssetIDs(in: read(indexURL))
    }

    /// Checks that the current settings match a snapshot in the backup.
    public func validateBackupOwnership() throws {
        try withLock {
            guard let receipt = try readReceipt() else { throw WallpaperError.invalidBackup }
            try validateOwnership(try read(indexURL), receipt: receipt)
        }
    }

    /// Returns false if the settings already match. A pending reload can still
    /// run without changing the selection timestamps.
    @discardableResult
    public func apply(assetID: String, at date: Date, reload: Bool = true) throws -> Bool {
        try withLock {
            let current = try read(indexURL)
            let existing = try readReceipt()
            if let existing { try validateOwnership(current, receipt: existing) }
            let desired = try WallpaperTransform.selectingAsset(in: current, assetID: assetID, at: date)
            guard desired != current else {
                if reload, var existing, existing.pendingReload == true {
                    try reloadAgent()
                    existing.lastApplied = current
                    existing.previous = nil
                    existing.pendingReload = false
                    try save(existing)
                }
                return false
            }
            var receipt =
                existing
                ?? Receipt(
                    version: 1, indexPath: indexURL.path, original: current,
                    lastApplied: current, previous: nil, pendingReload: nil)
            try commit(desired, replacing: current, receipt: &receipt, reload: reload)
            if reload {
                try reloadAgent()
                receipt.pendingReload = false
                try save(receipt)
            }
            return true
        }
    }

    /// Restores the original file byte for byte. If the settings have changed
    /// outside Marchand, the current file and backup stay intact.
    @discardableResult
    public func restore(reload: Bool = true) throws -> Bool {
        try withLock {
            guard var receipt = try readReceipt() else { return false }
            let current = try read(indexURL)
            let changed = current != receipt.original
            if changed {
                try validateOwnership(current, receipt: receipt)
                try commit(receipt.original, replacing: current, receipt: &receipt, reload: reload)
            } else if reload {
                // A previous restore may have stopped after writing the file but before reloading.
                receipt.lastApplied = current
                receipt.previous = nil
                receipt.pendingReload = true
                try save(receipt)
            }
            if reload { try reloadAgent() }
            if reload || receipt.pendingReload != true {
                try FileManager.default.removeItem(at: backupURL)
            }
            return changed
        }
    }

    private struct Receipt: Codable {
        let version: Int
        let indexPath: String
        let original: Data
        var lastApplied: Data
        var previous: Data?
        /// Early releases omitted this field from version 1 receipts.
        var pendingReload: Bool?
    }

    private func readReceipt() throws -> Receipt? {
        guard FileManager.default.fileExists(atPath: backupURL.path) else { return nil }
        let data = try read(backupURL)
        guard let receipt = try? PropertyListDecoder().decode(Receipt.self, from: data),
            receipt.version == 1, receipt.indexPath == indexURL.path,
            !receipt.original.isEmpty, !receipt.lastApplied.isEmpty
        else { throw WallpaperError.invalidBackup }
        // A valid receipt can still contain a corrupt snapshot.
        _ = try WallpaperTransform.selectedAssetIDs(in: receipt.original)
        _ = try WallpaperTransform.selectedAssetIDs(in: receipt.lastApplied)
        if let previous = receipt.previous { _ = try WallpaperTransform.selectedAssetIDs(in: previous) }
        return receipt
    }

    private func validateOwnership(_ current: Data, receipt: Receipt) throws {
        // Skip normalization when the file matches a validated snapshot exactly.
        if current == receipt.lastApplied || current == receipt.previous { return }
        if try WallpaperTransform.equivalentIgnoringUsageDates(current, receipt.lastApplied) { return }
        if let previous = receipt.previous,
            try WallpaperTransform.equivalentIgnoringUsageDates(current, previous)
        {
            return
        }
        throw WallpaperError.externalChange
    }

    private func save(_ receipt: Receipt) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try validateFile(backupURL, mayBeMissing: true)
        try encoder.encode(receipt).write(to: backupURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
    }

    /// Saves both snapshots before writing so recovery can recognize either state after a crash.
    private func commit(_ desired: Data, replacing current: Data, receipt: inout Receipt, reload: Bool) throws
    {
        receipt.previous = current
        receipt.lastApplied = desired
        receipt.pendingReload = reload || receipt.pendingReload == true
        try save(receipt)
        try writeIndex(desired, replacing: current)
        receipt.previous = nil
        try save(receipt)
    }

    private func writeIndex(_ desired: Data, replacing expected: Data) throws {
        try beforeCommit?()
        // Only Marchand honors the lock. Check again before replacing the file.
        // macOS can still write between this check and the replacement.
        guard try read(indexURL) == expected else { throw WallpaperError.externalChange }
        let attributes = try FileManager.default.attributesOfItem(atPath: indexURL.path)
        try desired.write(to: indexURL, options: .atomic)
        if let mode = attributes[.posixPermissions] {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: indexURL.path)
        }
        guard try read(indexURL) == desired else { throw WallpaperError.verificationFailed }
    }

    private func read(_ url: URL) throws -> Data {
        try validateFile(url)
        return try Data(contentsOf: url)
    }

    private func validateFile(_ url: URL, mayBeMissing: Bool = false) throws {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if mayBeMissing && errno == ENOENT { return }
            throw WallpaperError.systemCall("lstat", errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid() else {
            throw WallpaperError.unsafePath(url.path)
        }
    }

    private func withLock<T>(_ body: () throws -> T) throws -> T {
        guard indexURL != backupURL,
            indexURL.resolvingSymlinksInPath() != backupURL.resolvingSymlinksInPath()
        else {
            throw WallpaperError.invalidBackup
        }
        let directory = backupURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lockURL = backupURL.appendingPathExtension("lock")
        let fd = open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw WallpaperError.systemCall("open lock", errno) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
            info.st_uid == getuid()
        else { throw WallpaperError.unsafePath(lockURL.path) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw WallpaperError.systemCall("lock (another update may be running)", errno)
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    private static func requestAgentReload() throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        task.arguments = ["-TERM", "-u", String(getuid()), "-x", "WallpaperAgent"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        // Status 1 means this user has no running WallpaperAgent. It will read
        // the saved settings the next time it starts.
        guard task.terminationStatus == 0 || task.terminationStatus == 1 else {
            throw WallpaperError.reloadFailed(task.terminationStatus)
        }
    }
}
