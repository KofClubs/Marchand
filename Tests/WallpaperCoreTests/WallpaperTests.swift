import Foundation
import XCTest

@testable import WallpaperCore

final class WallpaperTests: XCTestCase {
    private let oldID = "17647EAB-8357-48B0-BCD6-B892194267C5"
    private let dayID = "6511D2B5-E185-4886-9505-B4004E920D27"
    private let nightID = "86E89C23-C39B-44C8-A985-E56EEA6456FE"
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private typealias Plist = [String: Any]

    private func record(provider: String = WallpaperTransform.aerialProvider, configuration: Plist? = nil)
        throws -> Plist
    {
        let choice: Plist = [
            "Provider": provider,
            "Configuration": try encode(configuration ?? ["assetID": oldID, "KeepConfig": "yes"]),
            "Files": [Any](),
            "KeepChoice": "yes",
        ]
        let values: Plist = [
            "aerialVariant": ["picker": ["_0": ["id": "automatic"]]],
            "aerialShuffleFrequency": ["picker": ["_0": ["id": "shuffle_every_12_hours"]]],
            "appearance": ["picker": ["_0": ["id": "automatic"]]],
            "KeepOption": "yes",
        ]
        let content: Plist = [
            "Choices": [choice],
            "EncodedOptionValues": try encode(["values": values, "KeepOptionsRoot": "yes"]),
            "Shuffle": "$null",
            "KeepContent": "yes",
        ]
        return [
            "Content": content,
            "LastSet": Date(timeIntervalSince1970: 100),
            "LastUse": Date(timeIntervalSince1970: 200),
            "KeepRecord": "yes",
        ]
    }

    private func scope() throws -> Plist { ["Type": "linked", "Linked": try record(), "KeepScope": "yes"] }

    private func fixture() throws -> Plist {
        [
            "AllSpacesAndDisplays": try scope(), "SystemDefault": try scope(),
            "Displays": Plist(), "Spaces": Plist(), "KeepRoot": ["nested": [1, 2, 3]],
        ]
    }

    private func encode(_ root: Plist) throws -> Data { try WallpaperTransform.encode(root) }

    private func decode(_ data: Data) throws -> Plist {
        try WallpaperTransform.dictionary(in: data, path: "test")
    }

    private func firstChoice(in content: Plist) throws -> Plist {
        try XCTUnwrap((content["Choices"] as? [Plist])?.first)
    }

    private func updatingUsageDates(in store: WallpaperStore, lastUse: Date, lastSet: Date) throws -> Data {
        var root = try decode(Data(contentsOf: store.indexURL))
        for key in ["AllSpacesAndDisplays", "SystemDefault"] {
            var scope = try XCTUnwrap(root[key] as? Plist)
            var linked = try XCTUnwrap(scope["Linked"] as? Plist)
            linked["LastUse"] = lastUse
            linked["LastSet"] = lastSet
            scope["Linked"] = linked
            root[key] = scope
        }
        return try encode(root)
    }

    func testNativeAerialPreservesUnrelatedFieldsAndDisablesOnlyAerialAutomation() throws {
        let original = try fixture()
        let result = try decode(
            WallpaperTransform.selectingAsset(in: encode(original), assetID: dayID, at: date))
        XCTAssertEqual(try WallpaperTransform.selectedAssetIDs(in: encode(result)), [dayID])
        XCTAssertEqual(
            try XCTUnwrap(result["KeepRoot"] as? NSDictionary),
            try XCTUnwrap(original["KeepRoot"] as? NSDictionary))
        let scope = try XCTUnwrap(result["AllSpacesAndDisplays"] as? Plist)
        XCTAssertEqual(scope["KeepScope"] as? String, "yes")
        let linked = try XCTUnwrap(scope["Linked"] as? Plist)
        XCTAssertEqual(linked["LastSet"] as? Date, date)
        XCTAssertEqual(linked["KeepRecord"] as? String, "yes")
        let content = try XCTUnwrap(linked["Content"] as? Plist)
        XCTAssertEqual(content["KeepContent"] as? String, "yes")
        let choice = try firstChoice(in: content)
        XCTAssertEqual(choice["Provider"] as? String, WallpaperTransform.aerialProvider)
        XCTAssertEqual(choice["KeepChoice"] as? String, "yes")
        let configuration = try decode(XCTUnwrap(choice["Configuration"] as? Data))
        XCTAssertEqual(configuration["KeepConfig"] as? String, "yes")
        let options = try decode(XCTUnwrap(content["EncodedOptionValues"] as? Data))
        let values = try XCTUnwrap(options["values"] as? Plist)
        XCTAssertNil(values["aerialVariant"])
        XCTAssertNil(values["aerialShuffleFrequency"])
        XCTAssertNotNil(values["appearance"])
        XCTAssertEqual(values["KeepOption"] as? String, "yes")
        XCTAssertEqual(options["KeepOptionsRoot"] as? String, "yes")
        XCTAssertEqual(content["Shuffle"] as? String, "$null")
    }

    func testEveryRecognizedDisplayAndSpaceShapeIsUnifiedAndMetadataSurvives() throws {
        var root = try fixture()
        let individual: Plist = [
            "Type": "individual", "Desktop": try record(provider: "com.apple.wallpaper.choice.image"),
            "Idle": try record(), "Preserve": "yes",
        ]
        root["Displays"] = ["displayA": individual]
        root["Spaces"] = [
            "spaceA": ["Default": try scope(), "Displays": ["displayB": individual], "SpaceName": "Work"],
            "spaceB": ["Type": "idle", "Idle": try record()], "spaceC": Plist(),
        ]
        let transformed = try WallpaperTransform.selectingAsset(in: encode(root), assetID: dayID, at: date)
        XCTAssertEqual(try WallpaperTransform.selectedAssetIDs(in: transformed), [dayID])
        let result = try decode(transformed)
        let display = try XCTUnwrap((result["Displays"] as? Plist)?["displayA"] as? Plist)
        XCTAssertEqual(display["Type"] as? String, "linked")
        XCTAssertEqual(display["Preserve"] as? String, "yes")
        XCTAssertNotNil(display["Desktop"])  // Linking keeps the original desktop settings.
        let space = try XCTUnwrap((result["Spaces"] as? Plist)?["spaceA"] as? Plist)
        XCTAssertEqual(space["SpaceName"] as? String, "Work")
        let content = try XCTUnwrap((display["Linked"] as? Plist)?["Content"] as? Plist)
        let chosen = try firstChoice(in: content)
        let configuration = try decode(XCTUnwrap(chosen["Configuration"] as? Data))
        XCTAssertEqual(configuration.keys.sorted(), ["assetID"])
    }

    func testIdempotenceDoesNotRewriteBytesOrDates() throws {
        let first = try WallpaperTransform.selectingAsset(in: encode(fixture()), assetID: dayID, at: date)
        let second = try WallpaperTransform.selectingAsset(
            in: first, assetID: dayID, at: date.addingTimeInterval(1000))
        XCTAssertEqual(first, second)
    }

    func testUnknownAndMalformedSchemasAreRejected() throws {
        var unknown = try fixture()
        unknown["Spaces"] = ["spaceA": ["unexpectedLayout": ["Content": "unknown"]]]
        XCTAssertThrowsError(
            try WallpaperTransform.selectingAsset(in: encode(unknown), assetID: dayID, at: date))
        var badRecord = try record()
        var badContent = try XCTUnwrap(badRecord["Content"] as? Plist)
        badContent["EncodedOptionValues"] = Data("not a plist".utf8)
        badRecord["Content"] = badContent
        unknown = try fixture()
        unknown["SystemDefault"] = ["Type": "linked", "Linked": badRecord]
        XCTAssertThrowsError(
            try WallpaperTransform.selectingAsset(in: encode(unknown), assetID: dayID, at: date))
        XCTAssertThrowsError(
            try WallpaperTransform.selectingAsset(
                in: encode(fixture()), assetID: "shuffle-all-aerials", at: date))
        XCTAssertThrowsError(try WallpaperTransform.selectedAssetIDs(in: Data("broken".utf8)))
    }

    func testMissingOrEmptyAerialAssetIDPreventsReadAndWrite() throws {
        try withStore { store, _ in
            let invalidConfigurations: [Plist] = [[:], ["assetID": ""]]
            for configuration in invalidConfigurations {
                var root = try fixture()
                // The Idle record must be valid even when Desktop supplies the template.
                root["SystemDefault"] = [
                    "Type": "individual",
                    "Desktop": try record(),
                    "Idle": try record(configuration: configuration),
                ]
                let original = try encode(root)
                try original.write(to: store.indexURL)
                XCTAssertThrowsError(try store.selectedAssetIDs())
                XCTAssertThrowsError(try store.apply(assetID: dayID, at: date, reload: false))
                XCTAssertEqual(try Data(contentsOf: store.indexURL), original)
                XCTAssertFalse(FileManager.default.fileExists(atPath: store.backupURL.path))
            }
        }
    }

    private func withStore(_ test: (WallpaperStore, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "WallpaperTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WallpaperStore(
            indexURL: directory.appendingPathComponent("Index.plist"),
            backupURL: directory.appendingPathComponent("state/original.plist"))
        try encode(fixture()).write(to: store.indexURL)
        try test(store, directory)
    }

    func testStoreSnapshotIdempotenceAndExactRestore() throws {
        try withStore { originalStore, _ in
            var store = originalStore
            var reloadCount = 0
            store.reloadAgent = { reloadCount += 1 }
            let original = try Data(contentsOf: store.indexURL)
            XCTAssertTrue(try store.apply(assetID: dayID, at: date))
            XCTAssertEqual(reloadCount, 1)
            let backupAfterFirst = try Data(contentsOf: store.backupURL)
            XCTAssertFalse(try store.apply(assetID: dayID, at: date.addingTimeInterval(100)))
            XCTAssertEqual(try Data(contentsOf: store.backupURL), backupAfterFirst)
            XCTAssertEqual(reloadCount, 1)
            XCTAssertTrue(try store.apply(assetID: nightID, at: date.addingTimeInterval(200)))
            XCTAssertTrue(try store.restore())
            XCTAssertEqual(try Data(contentsOf: store.indexURL), original)
            XCTAssertEqual(reloadCount, 3)
            XCTAssertFalse(try store.restore())
            XCTAssertEqual(reloadCount, 3)
        }
    }

    func testFailedApplyReloadSurvivesRestartAndRetriesWithoutChangingSelection() throws {
        try withStore { initial, _ in
            var failed = initial
            var failedAttempts = 0
            failed.reloadAgent = {
                failedAttempts += 1
                throw WallpaperError.reloadFailed(2)
            }
            XCTAssertThrowsError(try failed.apply(assetID: dayID, at: date))
            let selectedBytes = try Data(contentsOf: initial.indexURL)
            XCTAssertEqual(try initial.selectedAssetIDs(), [dayID])
            XCTAssertEqual(try decode(Data(contentsOf: initial.backupURL))["pendingReload"] as? Bool, true)
            // Retrying the same selection must still report a reload failure.
            XCTAssertThrowsError(try failed.apply(assetID: dayID, at: date.addingTimeInterval(30)))
            XCTAssertEqual(failedAttempts, 2)
            XCTAssertEqual(try Data(contentsOf: initial.indexURL), selectedBytes)

            var restarted = WallpaperStore(indexURL: initial.indexURL, backupURL: initial.backupURL)
            var successfulReloads = 0
            restarted.reloadAgent = { successfulReloads += 1 }
            XCTAssertFalse(try restarted.apply(assetID: dayID, at: date.addingTimeInterval(60)))
            XCTAssertEqual(successfulReloads, 1)
            XCTAssertEqual(try Data(contentsOf: initial.indexURL), selectedBytes)
            XCTAssertEqual(try decode(Data(contentsOf: initial.backupURL))["pendingReload"] as? Bool, false)
            XCTAssertFalse(try restarted.apply(assetID: dayID, at: date.addingTimeInterval(90)))
            XCTAssertEqual(successfulReloads, 1)
        }
    }

    func testFailedRestoreReloadRetainsRecordAndRecoversAfterRestart() throws {
        try withStore { initial, _ in
            let original = try Data(contentsOf: initial.indexURL)
            try initial.apply(assetID: dayID, at: date, reload: false)
            var failed = initial
            failed.reloadAgent = { throw WallpaperError.reloadFailed(2) }
            XCTAssertThrowsError(try failed.restore())
            XCTAssertEqual(try Data(contentsOf: initial.indexURL), original)
            XCTAssertTrue(FileManager.default.fileExists(atPath: initial.backupURL.path))
            XCTAssertEqual(try decode(Data(contentsOf: initial.backupURL))["pendingReload"] as? Bool, true)
            XCTAssertThrowsError(try failed.restore())
            XCTAssertTrue(FileManager.default.fileExists(atPath: initial.backupURL.path))

            var restarted = WallpaperStore(indexURL: initial.indexURL, backupURL: initial.backupURL)
            var reloads = 0
            restarted.reloadAgent = { reloads += 1 }
            XCTAssertFalse(try restarted.restore())  // The first attempt already restored the file.
            XCTAssertEqual(reloads, 1)
            XCTAssertEqual(try Data(contentsOf: initial.indexURL), original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: initial.backupURL.path))
        }
    }

    func testInterruptedRestoreBeforeCommitRetainsBothOwnedStates() throws {
        try withStore { initial, _ in
            let original = try Data(contentsOf: initial.indexURL)
            try initial.apply(assetID: dayID, at: date, reload: false)
            let applied = try Data(contentsOf: initial.indexURL)
            var interrupted = initial
            interrupted.beforeCommit = { throw WallpaperError.systemCall("simulated interrupted restore", 5) }
            XCTAssertThrowsError(try interrupted.restore(reload: false))
            XCTAssertEqual(try Data(contentsOf: initial.indexURL), applied)
            let record = try decode(Data(contentsOf: initial.backupURL))
            XCTAssertEqual(record["original"] as? Data, original)
            XCTAssertEqual(record["previous"] as? Data, applied)
            XCTAssertEqual(record["lastApplied"] as? Data, original)

            let restarted = WallpaperStore(indexURL: initial.indexURL, backupURL: initial.backupURL)
            XCTAssertTrue(try restarted.restore(reload: false))
            XCTAssertEqual(try Data(contentsOf: initial.indexURL), original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: initial.backupURL.path))
        }
    }

    func testLegacyVersionOneReceiptWithoutReloadMarkerRemainsReadable() throws {
        try withStore { initial, _ in
            let original = try Data(contentsOf: initial.indexURL)
            try initial.apply(assetID: dayID, at: date, reload: false)
            var legacy = try decode(Data(contentsOf: initial.backupURL))
            legacy.removeValue(forKey: "pendingReload")
            try encode(legacy).write(to: initial.backupURL)
            let restarted = WallpaperStore(indexURL: initial.indexURL, backupURL: initial.backupURL)
            XCTAssertTrue(
                try restarted.apply(assetID: nightID, at: date.addingTimeInterval(60), reload: false))
            XCTAssertTrue(try restarted.restore(reload: false))
            XCTAssertEqual(try Data(contentsOf: initial.indexURL), original)
        }
    }

    func testPendingReloadDoesNotBypassExternalChangeProtection() throws {
        try withStore { initial, _ in
            var failed = initial
            failed.reloadAgent = { throw WallpaperError.reloadFailed(2) }
            XCTAssertThrowsError(try failed.apply(assetID: dayID, at: date))
            var external = try decode(Data(contentsOf: initial.indexURL))
            external["ManualChange"] = true
            let changed = try encode(external)
            try changed.write(to: initial.indexURL)
            let backup = try Data(contentsOf: initial.backupURL)
            var reloads = 0
            failed.reloadAgent = { reloads += 1 }
            XCTAssertThrowsError(try failed.apply(assetID: dayID, at: date))
            XCTAssertThrowsError(try failed.restore())
            XCTAssertEqual(reloads, 0)
            XCTAssertEqual(try Data(contentsOf: initial.indexURL), changed)
            XCTAssertEqual(try Data(contentsOf: initial.backupURL), backup)
        }
    }

    func testColdRestartAllowsSystemTimestampChurnThenNewSelection() throws {
        try withStore { store, _ in
            let original = try Data(contentsOf: store.indexURL)
            try store.apply(assetID: dayID, at: date, reload: false)
            let updated = try updatingUsageDates(
                in: store, lastUse: date.addingTimeInterval(1000),
                lastSet: date.addingTimeInterval(999))
            try updated.write(to: store.indexURL)
            let restarted = WallpaperStore(indexURL: store.indexURL, backupURL: store.backupURL)
            XCTAssertTrue(
                try restarted.apply(assetID: nightID, at: date.addingTimeInterval(2000), reload: false))
            XCTAssertEqual(try restarted.selectedAssetIDs(), [nightID])
            XCTAssertTrue(try restarted.restore(reload: false))
            XCTAssertEqual(try Data(contentsOf: store.indexURL), original)
        }
    }

    func testManualSettingsChangePreventsApplyAndRestore() throws {
        try withStore { store, _ in
            try store.apply(assetID: dayID, at: date, reload: false)
            let backup = try Data(contentsOf: store.backupURL)
            var external = try decode(Data(contentsOf: store.indexURL))
            external["UserChangedUnrelatedSetting"] = true
            let externalBytes = try encode(external)
            try externalBytes.write(to: store.indexURL)
            XCTAssertThrowsError(try store.apply(assetID: nightID, at: date, reload: false))
            XCTAssertThrowsError(try store.restore(reload: false))
            XCTAssertEqual(try Data(contentsOf: store.indexURL), externalBytes)
            XCTAssertEqual(try Data(contentsOf: store.backupURL), backup)
        }
    }

    func testObservedConcurrentWriterIsNotOverwritten() throws {
        try withStore { initial, _ in
            var store = initial
            let changed = try encode(["somebodyElse": true])
            var reloadCount = 0
            store.reloadAgent = { reloadCount += 1 }
            store.beforeCommit = { try changed.write(to: initial.indexURL) }
            XCTAssertThrowsError(try store.apply(assetID: dayID, at: date))
            XCTAssertEqual(try Data(contentsOf: store.indexURL), changed)
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.backupURL.path))
            XCTAssertEqual(reloadCount, 0)
        }
    }

    func testMalformedStoreAndCorruptBackupAreNeverOverwritten() throws {
        try withStore { store, _ in
            let invalid = Data("malformed plist".utf8)
            try invalid.write(to: store.indexURL)
            XCTAssertThrowsError(try store.apply(assetID: dayID, at: date, reload: false))
            XCTAssertEqual(try Data(contentsOf: store.indexURL), invalid)
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.backupURL.path))
            try encode(fixture()).write(to: store.indexURL)
            try store.apply(assetID: dayID, at: date, reload: false)
            let healthy = try Data(contentsOf: store.indexURL)
            try invalid.write(to: store.backupURL)
            XCTAssertThrowsError(try store.restore(reload: false))
            XCTAssertEqual(try Data(contentsOf: store.indexURL), healthy)
            XCTAssertEqual(try Data(contentsOf: store.backupURL), invalid)
        }
    }

    func testSymbolicLinkStoreIsRefused() throws {
        try withStore { store, directory in
            let target = directory.appendingPathComponent("real.plist")
            try FileManager.default.moveItem(at: store.indexURL, to: target)
            try FileManager.default.createSymbolicLink(at: store.indexURL, withDestinationURL: target)
            XCTAssertThrowsError(try store.apply(assetID: dayID, at: date, reload: false))
            XCTAssertEqual(try WallpaperTransform.selectedAssetIDs(in: Data(contentsOf: target)), [oldID])
        }
    }

    func testBackupValidationAcceptsInterruptedWriteAndUsageDateChangesWithoutMutation() throws {
        try withStore { initial, _ in
            var store = initial
            var reloadCount = 0
            store.reloadAgent = { reloadCount += 1 }
            store.beforeCommit = { throw WallpaperError.systemCall("interrupted", 1) }
            XCTAssertThrowsError(try store.apply(assetID: dayID, at: date))
            let current = try updatingUsageDates(in: store, lastUse: date, lastSet: date)
            try current.write(to: store.indexURL)
            let receipt = try Data(contentsOf: store.backupURL)
            try store.validateBackupOwnership()
            XCTAssertEqual(try Data(contentsOf: store.indexURL), current)
            XCTAssertEqual(try Data(contentsOf: store.backupURL), receipt)
            XCTAssertEqual(reloadCount, 0)
        }
    }

    func testBackupValidationRejectsExternalChangeEvenWithSameAssetWithoutMutation() throws {
        try withStore { initial, _ in
            var store = initial
            var reloadCount = 0
            store.reloadAgent = { reloadCount += 1 }
            store.beforeCommit = { throw WallpaperError.systemCall("interrupted", 1) }
            XCTAssertThrowsError(try store.apply(assetID: dayID, at: date))
            var root = try decode(Data(contentsOf: store.indexURL))
            root["UserChangedUnrelatedSetting"] = true
            let current = try encode(root)
            try current.write(to: store.indexURL)
            let receipt = try Data(contentsOf: store.backupURL)
            XCTAssertThrowsError(try store.validateBackupOwnership()) { error in
                guard case WallpaperError.externalChange = error else {
                    return XCTFail("Expected an external change error, but got \(error).")
                }
            }
            XCTAssertEqual(try Data(contentsOf: store.indexURL), current)
            XCTAssertEqual(try Data(contentsOf: store.backupURL), receipt)
            XCTAssertEqual(reloadCount, 0)
        }
    }

}
