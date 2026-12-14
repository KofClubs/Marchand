import Foundation
import SolarCore
import XCTest

@testable import WallpaperCore

final class AerialCatalogTests: XCTestCase {
    private let shots = ["GG_A_DAY", "GG_A_SUNSET", "GG_A_EVENING", "GG_A_NIGHT"]
    private let ids = (0..<4).map { _ in UUID().uuidString }

    private func withRoot(_ test: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for directory in ["aerials/manifest", "aerials/videos"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(directory),
                withIntermediateDirectories: true)
        }
        try test(root)
    }

    private func writeManifest(_ indices: [Int], to file: URL, extra: [[String: String]] = []) throws {
        let entries = extra + indices.map { ["shotID": shots[$0], "id": ids[$0]] }
        try JSONSerialization.data(withJSONObject: ["assets": entries]).write(to: file)
    }

    private func video(_ index: Int, in root: URL) -> URL {
        root.appendingPathComponent("aerials/videos/\(ids[index]).mov")
    }

    private func box(_ type: String, bytes: Int) -> Data {
        var size = UInt32(8 + bytes).bigEndian
        return Data(bytes: &size, count: 4) + Data(type.utf8) + Data(count: bytes)
    }

    private var movie: Data {
        box("ftyp", bytes: 12) + box("moov", bytes: 64) + box("mdat", bytes: 1_000_000)
    }

    func testOnlyCompleteSetEnablesSelectionAcrossAllSixteenCombinations() throws {
        let phases: [SolarPhase] = [.day, .sunset, .twilight, .night]
        try withRoot { root in
            let manifest = root.appendingPathComponent("aerials/manifest/entries.json")
            try writeManifest([3, 2, 1, 0], to: manifest)
            let data = movie
            for mask in 0..<16 {
                let available = phases.indices.filter { mask & (1 << $0) != 0 }
                for index in available { try data.write(to: video(index, in: root)) }
                let catalog = try AerialCatalog(wallpaperRoot: root)
                let inventory = try GoldenGateInventory(wallpaperRoot: root)
                XCTAssertEqual(inventory.isComplete, mask == 15)
                XCTAssertEqual(catalog.isComplete, inventory.isComplete)
                XCTAssertEqual(catalog.assets.map(\.phase), available.map { phases[$0] })
                XCTAssertEqual(catalog.assets.map(\.id), available.map { ids[$0] })
                let rows = catalog.report.components(separatedBy: "\n")
                XCTAssertEqual(rows.first, "Golden Gate \(available.count)/4")
                XCTAssertEqual(
                    Array(rows.dropFirst()),
                    shots.enumerated().map { index, shot in
                        "\(available.contains(index) ? "[x]" : "[ ]") \(shot)"
                    })
                for (index, phase) in phases.enumerated() {
                    XCTAssertEqual(
                        catalog.asset(for: phase)?.id, mask == 15 ? ids[index] : nil, "mask \(mask)")
                }
                for index in available { try FileManager.default.removeItem(at: video(index, in: root)) }
            }
        }
    }

    func testRescanFindsNewVideosAndDropsDeletedOnes() throws {
        try withRoot { root in
            let manifest = root.appendingPathComponent("aerials/manifest/entries.json")
            try writeManifest([0, 1, 2, 3], to: manifest)
            for index in 0..<3 { try movie.write(to: video(index, in: root)) }
            func selected() throws -> URL? {
                try AerialCatalog(wallpaperRoot: root).asset(for: .day)?.localURL
            }
            XCTAssertNil(try selected())
            try movie.dropLast().write(to: video(3, in: root))
            XCTAssertNil(try selected())
            try movie.write(to: video(3, in: root))
            XCTAssertEqual(try selected(), video(0, in: root))
            try FileManager.default.removeItem(at: video(3, in: root))
            XCTAssertNil(try selected())
        }
    }

    func testLiveManifestTakesPrecedenceAndUnrelatedEntriesAreIgnored() throws {
        try withRoot { root in
            let bundled = root.appendingPathComponent("bundled.json")
            func phases() throws -> [SolarPhase] {
                try AerialCatalog(wallpaperRoot: root, bundledManifest: bundled).assets.map(\.phase)
            }
            for index in ids.indices { try movie.write(to: video(index, in: root)) }
            XCTAssertEqual(try phases(), [])
            try writeManifest([3], to: bundled)
            XCTAssertEqual(try phases(), [.night])
            let manifest = root.appendingPathComponent("aerials/manifest/entries.json")
            try writeManifest(
                [2], to: manifest,
                extra: [
                    ["shotID": "OTHER_DAY", "id": ids[0]],
                    ["shotID": shots[1], "id": "../invalid"],
                    ["shotID": shots[3]],
                ])
            XCTAssertEqual(try phases(), [.twilight])
            try Data("invalid".utf8).write(to: manifest)
            XCTAssertThrowsError(try phases())
        }
    }

    func testTruncatedFilesNonVideosAndSymlinksAreExcluded() throws {
        try withRoot { root in
            try writeManifest([0, 1, 2, 3], to: root.appendingPathComponent("aerials/manifest/entries.json"))
            try movie.dropLast().write(to: video(0, in: root))
            try box("free", bytes: 1_000_001).write(to: video(1, in: root))
            try movie.write(to: video(3, in: root))
            try FileManager.default.createSymbolicLink(
                at: video(2, in: root), withDestinationURL: video(3, in: root))
            let catalog = try AerialCatalog(wallpaperRoot: root)
            XCTAssertEqual(catalog.assets.map(\.phase), [.night])
            XCTAssertNil(catalog.asset(for: .night))
        }
    }

    func testOpenEndedMediaCannotProveTheFourthVideoIsComplete() throws {
        try withRoot { root in
            try writeManifest([0, 1, 2, 3], to: root.appendingPathComponent("aerials/manifest/entries.json"))
            for index in 0..<3 { try movie.write(to: video(index, in: root)) }
            let metadata = box("ftyp", bytes: 12) + box("moov", bytes: 64)
            let openMedia = Data(count: 4) + Data("mdat".utf8) + Data(count: 1_000_000)
            try (metadata + openMedia).write(to: video(3, in: root))
            let catalog = try AerialCatalog(wallpaperRoot: root)
            XCTAssertEqual(catalog.assets.count, 3)
            XCTAssertFalse(catalog.isComplete)
            XCTAssertNil(catalog.asset(for: .day))
        }
    }

    func testAmbiguousShotsRepeatedIDsAndHardLinksCannotCompleteTheSet() throws {
        try withRoot { root in
            let manifest = root.appendingPathComponent("aerials/manifest/entries.json")
            for index in 0..<3 { try movie.write(to: video(index, in: root)) }
            try writeManifest([0, 1, 2], to: manifest, extra: [["shotID": shots[3], "id": ids[0]]])
            XCTAssertEqual(try AerialCatalog(wallpaperRoot: root).assets.count, 3)

            try writeManifest([0, 1, 2, 3], to: manifest)
            try FileManager.default.linkItem(at: video(0, in: root), to: video(3, in: root))
            let linked = try AerialCatalog(wallpaperRoot: root)
            XCTAssertEqual(linked.assets.count, 3)
            XCTAssertFalse(linked.isComplete)
            XCTAssertNil(linked.asset(for: .day))

            try FileManager.default.removeItem(at: video(3, in: root))
            try movie.write(to: video(3, in: root))
            try writeManifest([0, 1, 2, 3, 3], to: manifest)
            XCTAssertFalse(try AerialCatalog(wallpaperRoot: root).isComplete)
        }
    }
}
