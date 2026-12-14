import Foundation
import SolarCore

/// Marchand keeps the last usable location so it can calculate solar events offline after a restart.
struct CachedLocation: Codable, Equatable, Sendable {
    static let maximumHorizontalAccuracy: Double = 10_000
    static let maximumFixAge: TimeInterval = 5 * 60
    static let futureTolerance: TimeInterval = 60

    let coordinates: Coordinates
    let timestamp: Date
    let horizontalAccuracy: Double

    init(coordinates: Coordinates, timestamp: Date, horizontalAccuracy: Double) throws {
        guard horizontalAccuracy.isFinite,
            (0...Self.maximumHorizontalAccuracy).contains(horizontalAccuracy),
            timestamp.timeIntervalSince1970.isFinite,
            timestamp.timeIntervalSince1970 > 0
        else {
            throw LocationCacheError.invalidFix
        }
        self.coordinates = coordinates
        self.timestamp = timestamp
        self.horizontalAccuracy = horizontalAccuracy
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            coordinates: values.decode(Coordinates.self, forKey: .coordinates),
            timestamp: values.decode(Date.self, forKey: .timestamp),
            horizontalAccuracy: values.decode(Double.self, forKey: .horizontalAccuracy))
    }

    /// The age limit applies only to new readings from Core Location.
    func isUsable(at now: Date, requireFresh: Bool = false) -> Bool {
        let age = now.timeIntervalSince(timestamp)
        return age.isFinite && age >= -Self.futureTolerance
            && (!requireFresh || age <= Self.maximumFixAge)
    }

    func supersedes(_ previous: CachedLocation?) -> Bool {
        guard let previous else { return true }
        return timestamp > previous.timestamp
            || (timestamp == previous.timestamp && horizontalAccuracy < previous.horizontalAccuracy)
    }
}

enum LocationCacheError: LocalizedError {
    case invalidFix
    case futureTimestamp
    case unsafePath
    case unsupportedVersion

    var errorDescription: String? {
        switch self {
        case .invalidFix:
            return "The location has an invalid timestamp or accuracy estimate."
        case .futureTimestamp:
            return "The location timestamp is in the future. Check the date and time on this Mac."
        case .unsafePath:
            return "Marchand cannot use a symbolic link to store location data."
        case .unsupportedVersion:
            return "This version of Marchand cannot read the saved location format."
        }
    }
}

/// Stores a single location in a private file.
struct LocationCache: Sendable {
    let url: URL

    private struct Record: Codable {
        let version: Int
        let location: CachedLocation
    }

    func load(now: Date = Date()) throws -> CachedLocation? {
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { return nil }
        try rejectSymbolicLink(at: url)
        let record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: url))
        guard record.version == 1 else { throw LocationCacheError.unsupportedVersion }
        guard record.location.isUsable(at: now) else { throw LocationCacheError.futureTimestamp }
        return record.location
    }

    func save(_ location: CachedLocation, now: Date = Date()) throws {
        guard location.isUsable(at: now) else { throw LocationCacheError.futureTimestamp }
        let manager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try rejectSymbolicLink(at: directory)
        try rejectSymbolicLink(at: url)
        try manager.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let data = try JSONEncoder().encode(Record(version: 1, location: location))
        // Replace the previous record only after the new JSON is fully written.
        try data.write(to: url, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func rejectSymbolicLink(at path: URL) throws {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
            if attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                throw LocationCacheError.unsafePath
            }
        } catch let error as NSError
            where error.domain == NSCocoaErrorDomain
            && error.code == NSFileReadNoSuchFileError
        {
            // The first write creates this path.
        }
    }
}
