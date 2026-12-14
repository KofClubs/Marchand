import Foundation
import SolarCore
import XCTest

@testable import Marchand

final class LocationCacheTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func fix(age: TimeInterval = 0, accuracy: Double = 1_000) throws -> CachedLocation {
        try CachedLocation(
            coordinates: Coordinates(latitude: 0, longitude: 0),
            timestamp: now.addingTimeInterval(-age), horizontalAccuracy: accuracy)
    }

    private func withCache(_ body: (LocationCache) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarchandLocationTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(LocationCache(url: directory.appendingPathComponent("location.json")))
    }

    func testSavedLocationRemainsUsableAfterRestartEvenWhenStale() throws {
        try withCache { cache in
            XCTAssertNil(try cache.load(now: now))
            let saved = try fix(age: 180 * 86_400)
            try cache.save(saved, now: now)
            let restarted = LocationCache(url: cache.url)
            XCTAssertEqual(try restarted.load(now: now), saved)
            XCTAssertTrue(saved.isUsable(at: now))
            XCTAssertFalse(saved.isUsable(at: now, requireFresh: true))
        }
    }

    func testCacheAndDirectoryArePrivate() throws {
        try withCache { cache in
            try cache.save(fix(), now: now)
            let file = try FileManager.default.attributesOfItem(atPath: cache.url.path)
            let directory = try FileManager.default.attributesOfItem(
                atPath: cache.url.deletingLastPathComponent().path)
            XCTAssertEqual((file[.posixPermissions] as? NSNumber)?.intValue, 0o600)
            XCTAssertEqual((directory[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        }
    }

    func testInvalidLocationPreservesThePreviousRecord() throws {
        try withCache { cache in
            let saved = try fix()
            try cache.save(saved, now: now)
            let before = try Data(contentsOf: cache.url)
            XCTAssertThrowsError(try cache.save(fix(age: -61), now: now))
            XCTAssertEqual(try Data(contentsOf: cache.url), before)
            XCTAssertEqual(try cache.load(now: now), saved)
            XCTAssertThrowsError(try fix(accuracy: -1))
            XCTAssertThrowsError(try fix(accuracy: .nan))
            XCTAssertThrowsError(try fix(accuracy: 10_001))
        }
    }

    func testFreshnessAndFutureTimestampBoundaries() throws {
        XCTAssertTrue(try fix(age: 300).isUsable(at: now, requireFresh: true))
        XCTAssertFalse(try fix(age: 301).isUsable(at: now, requireFresh: true))
        XCTAssertTrue(try fix(age: -60).isUsable(at: now, requireFresh: true))
        XCTAssertFalse(try fix(age: -61).isUsable(at: now))
        try withCache { cache in
            try cache.save(fix(), now: now)
            XCTAssertThrowsError(try cache.load(now: now.addingTimeInterval(-61)))
        }
    }

    func testNewerLocationsTakePriorityAndAccuracyBreaksTies() throws {
        let previous = try fix(age: 30)
        XCTAssertTrue(try fix().supersedes(previous))
        XCTAssertTrue(try fix(age: 30, accuracy: 100).supersedes(previous))
        XCTAssertFalse(try fix(age: 31, accuracy: 100).supersedes(previous))
        XCTAssertFalse(try fix(age: 30).supersedes(previous))
        XCTAssertTrue(try fix().supersedes(nil))
    }

    func testLoadingRejectsInvalidCoordinatesAndMalformedJSON() throws {
        try withCache { cache in
            try cache.save(fix(), now: now)
            var record = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(contentsOf: cache.url)) as? [String: Any])
            var location = try XCTUnwrap(record["location"] as? [String: Any])
            location["coordinates"] = ["latitude": 91, "longitude": 0]
            record["location"] = location
            try JSONSerialization.data(withJSONObject: record).write(to: cache.url)
            XCTAssertThrowsError(try cache.load(now: now))
            try Data("{incomplete".utf8).write(to: cache.url)
            XCTAssertThrowsError(try cache.load(now: now))
        }
    }

    func testSymbolicLinkCannotRedirectCacheWrite() throws {
        try withCache { cache in
            try cache.save(fix(), now: now)
            let manager = FileManager.default
            let other = cache.url.deletingLastPathComponent().appendingPathComponent("other.json")
            let sentinel = Data("unchanged".utf8)
            try sentinel.write(to: other)
            try manager.removeItem(at: cache.url)
            try manager.createSymbolicLink(at: cache.url, withDestinationURL: other)
            XCTAssertThrowsError(try cache.save(fix(), now: now))
            XCTAssertThrowsError(try cache.load(now: now))
            XCTAssertEqual(try Data(contentsOf: other), sentinel)
        }
    }
}
