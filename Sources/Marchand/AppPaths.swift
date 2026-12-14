import Foundation
import WallpaperCore

struct AppPaths: Sendable {
    let support: URL
    let wallpaperRoot: URL

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let applicationSupport = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        support = applicationSupport.appendingPathComponent("Marchand", isDirectory: true)
        wallpaperRoot = applicationSupport.appendingPathComponent("com.apple.wallpaper", isDirectory: true)
    }

    var configuration: URL { support.appendingPathComponent("config.json") }
    var location: URL { support.appendingPathComponent("location.json") }
    var status: URL { support.appendingPathComponent("status.json") }
    var lock: URL { support.appendingPathComponent("agent.lock") }
    var log: URL { support.appendingPathComponent("agent.log") }

    var wallpaperStore: WallpaperStore {
        WallpaperStore(
            indexURL: wallpaperRoot.appendingPathComponent("Store/Index.plist"),
            backupURL: support.appendingPathComponent("wallpaper-backup.plist")
        )
    }

    func completeCatalog() -> AerialCatalog? {
        guard let catalog = try? AerialCatalog(wallpaperRoot: wallpaperRoot), catalog.isComplete else {
            return nil
        }
        return catalog
    }
}
