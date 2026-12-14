import Foundation
import SolarCore
import WallpaperCore
import XCTest

@testable import Marchand

final class CommandTests: XCTestCase {
    func testRejectsUnknownCommandsAndUnexpectedArguments() throws {
        XCTAssertEqual(try Command([]).name, .daemon)
        XCTAssertEqual(try Command(["--help"]).name, .help)
        XCTAssertThrowsError(try Command(["unknown"]))
        XCTAssertThrowsError(try Command(["once", "--force"]))
        XCTAssertThrowsError(try Command(["restore", "--force"]))
    }

    private func temporaryPaths(manifest: Data) throws -> AppPaths {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: home) }
        let paths = AppPaths(home: home)
        for folder in ["aerials/manifest", "aerials/videos"] {
            try FileManager.default.createDirectory(
                at: paths.wallpaperRoot.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try manifest.write(to: paths.wallpaperRoot.appendingPathComponent("aerials/manifest/entries.json"))
        return paths
    }

    @MainActor
    private func assertSkippedCommands(paths: AppPaths, manifest: Data) throws {
        for name in ["once", "restore", "setup", "daemon", "status", "schedule"] {
            XCTAssertEqual(try Command([name]).run(paths: paths), 0, name)
        }
        for name in [
            "check-assets", "doctor", "validate-backup", "has-location", "has-authorization",
            "authorization-status", "report",
        ] {
            XCTAssertEqual(try Command([name]).run(paths: paths), 3, name)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.support.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.wallpaperStore.indexURL.path))
        let file = paths.wallpaperRoot.appendingPathComponent("aerials/manifest/entries.json")
        XCTAssertEqual(try Data(contentsOf: file), manifest)
    }

    @MainActor
    func testEmptyInventorySkipsOperationsAndDoesNotPassChecks() async throws {
        let manifest = Data(#"{"assets":[]}"#.utf8)
        let paths = try temporaryPaths(manifest: manifest)
        XCTAssertTrue(try AerialCatalog(wallpaperRoot: paths.wallpaperRoot).assets.isEmpty)
        XCTAssertEqual(try Command(["assets"]).run(paths: paths), 0)
        try assertSkippedCommands(paths: paths, manifest: manifest)
    }

    @MainActor
    func testMalformedManifestSkipsOperationsAndDoesNotPassChecks() async throws {
        let manifest = Data("{".utf8)
        let paths = try temporaryPaths(manifest: manifest)
        XCTAssertThrowsError(try AerialCatalog(wallpaperRoot: paths.wallpaperRoot))
        XCTAssertThrowsError(try Command(["assets"]).run(paths: paths))
        try assertSkippedCommands(paths: paths, manifest: manifest)
    }

    @MainActor
    func testReportReadsTheCompleteCatalogOnlyOnce() async throws {
        let shots = ["GG_A_DAY", "GG_A_SUNSET", "GG_A_EVENING", "GG_A_NIGHT"]
        let entries = shots.map { ["shotID": $0, "id": UUID().uuidString] }
        let paths = try temporaryPaths(manifest: JSONEncoder().encode(["assets": entries]))
        func box(_ type: String, size: UInt32) -> Data {
            var length = size.bigEndian
            return Data(bytes: &length, count: 4) + Data(type.utf8) + Data(count: Int(size) - 8)
        }
        let movie = box("ftyp", size: 20) + box("moov", size: 72) + box("mdat", size: 1_000_000)
        for entry in entries {
            let id = try XCTUnwrap(entry["id"])
            try movie.write(to: paths.wallpaperRoot.appendingPathComponent("aerials/videos/\(id).mov"))
        }
        let index = paths.wallpaperStore.indexURL
        try FileManager.default.createDirectory(
            at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
        let store: [String: [String: String]] = [
            "AllSpacesAndDisplays": [:], "SystemDefault": [:], "Displays": [:], "Spaces": [:],
        ]
        try PropertyListEncoder().encode(store).write(to: index)
        let location = try CachedLocation(
            coordinates: Coordinates(latitude: 35, longitude: -120),
            timestamp: Date(), horizontalAccuracy: 5)
        try LocationCache(url: paths.location).save(location)

        var reads = 0
        let result = try Command(["report"]).run(paths: paths) { root in
            reads += 1
            return try AerialCatalog(wallpaperRoot: root)
        }
        XCTAssertEqual(result, 0)
        XCTAssertEqual(reads, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.status.path))
    }

    func testDiagnosticsAvoidLocalizedSystemMessages() {
        let error = NSError(
            domain: "TestError", code: 42, userInfo: [NSLocalizedDescriptionKey: "Placeholder"])
        XCTAssertEqual(
            diagnosticMessage(for: error), "Marchand encountered a system error (TestError, code 42).")
        XCTAssertEqual(diagnosticMessage(for: RuntimeError.alreadyRunning), "Marchand is already running.")
    }

    func testScheduleRequiresValidOptionsAndHonorsExplicitCoordinates() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let location = LocationCache(url: missing)
        let point = ["--latitude", "35", "--longitude", "-120"]
        let schedule = try Schedule(
            arguments: point + ["--date", "2024-02-29", "--time-zone", "America/Los_Angeles"],
            location: location
        )
        XCTAssertEqual(schedule.coordinates, try Coordinates(latitude: 35, longitude: -120))
        XCTAssertEqual(schedule.timeZone.identifier, "America/Los_Angeles")
        XCTAssertEqual(schedule.date, ISO8601DateFormatter().date(from: "2024-02-29T08:00:00Z"))
        for arguments in [
            [], ["--latitude"], ["--latitude", "0"], ["--latitude", "-91", "--longitude", "0"],
            point + ["--date", "2025-02-29"], point + ["--time-zone", "Missing/Zone"],
            point + ["--other", "foo"], point + point,
        ] {
            XCTAssertThrowsError(try Schedule(arguments: arguments, location: location), "\(arguments)")
        }
    }

    func testStatusWritesOnChangeOrAfterFiveMinutes() {
        let previous = AgentStatus(evaluatedAt: Date(), phase: .day)
        var status = previous
        status.evaluatedAt.addTimeInterval(30)
        XCTAssertFalse(status.shouldWrite(after: previous))
        status.phase = .sunset
        XCTAssertTrue(status.shouldWrite(after: previous))
        status.phase = .day
        status.evaluatedAt.addTimeInterval(270)
        XCTAssertTrue(status.shouldWrite(after: previous))
    }

    func testConfigurationDefaultsAndBounds() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var configuration = try AppConfiguration.load(from: file)
        XCTAssertEqual(configuration, AppConfiguration())
        configuration.reconciliationSeconds = 5
        try JSONEncoder().encode(configuration).write(to: file)
        XCTAssertEqual(try AppConfiguration.load(from: file), configuration)
        configuration.reconciliationSeconds = 4
        try JSONEncoder().encode(configuration).write(to: file)
        XCTAssertThrowsError(try AppConfiguration.load(from: file))
    }
}
