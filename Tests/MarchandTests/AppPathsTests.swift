import Foundation
import XCTest

@testable import Marchand

final class AppPathsTests: XCTestCase {
    func testAllStateLivesInPerUserApplicationSupport() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let paths = AppPaths(home: home)
        let state = home.appendingPathComponent("Library/Application Support/Marchand", isDirectory: true)
        XCTAssertEqual(paths.support, state)
        let files: [String: URL] = [
            "config.json": paths.configuration,
            "location.json": paths.location,
            "agent.log": paths.log,
            "agent.lock": paths.lock,
            "status.json": paths.status,
            "wallpaper-backup.plist": paths.wallpaperStore.backupURL,
        ]
        for (name, file) in files {
            XCTAssertEqual(file.path, state.appendingPathComponent(name).path)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.path))
    }

    func testSystemWallpaperIndexIsSeparateFromAppState() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let paths = AppPaths(home: home)
        let expected = home.appendingPathComponent("Library/Application Support/com.apple.wallpaper")
        XCTAssertEqual(paths.wallpaperRoot.path, expected.path)
        XCTAssertEqual(
            paths.wallpaperStore.indexURL.path, expected.appendingPathComponent("Store/Index.plist").path)
    }
}
