import Foundation
import SolarCore

/// User-editable settings based on standard horizon and twilight events.
struct AppConfiguration: Codable, Equatable, Sendable {
    var schemaVersion: Int = 1
    var policy: SolarPolicy = .default
    var locationRefreshSeconds: Double = 900
    var reconciliationSeconds: Double = 30

    func validate() throws {
        guard schemaVersion == 1,
            locationRefreshSeconds.isFinite, (60...86400).contains(locationRefreshSeconds),
            reconciliationSeconds.isFinite, (5...300).contains(reconciliationSeconds)
        else {
            throw RuntimeError.failure("Check the schema version and refresh intervals in config.json.")
        }
        _ = try SolarPolicy(
            sunsetEndElevation: policy.sunsetEndElevation,
            twilightEndElevation: policy.twilightEndElevation)
    }

    static func load(from url: URL) throws -> AppConfiguration {
        guard FileManager.default.fileExists(atPath: url.path) else { return AppConfiguration() }
        let data = try Data(contentsOf: url)
        guard let value = try? JSONDecoder().decode(Self.self, from: data) else {
            throw RuntimeError.failure(
                "Marchand could not read config.json. Check the format and solar elevation settings.")
        }
        try value.validate()
        return value
    }
}
