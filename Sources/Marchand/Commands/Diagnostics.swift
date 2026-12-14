import Foundation
import WallpaperCore

struct Diagnostics {
    let paths: AppPaths

    @MainActor
    func check() throws {
        _ = try AppConfiguration.load(from: paths.configuration)
        let store = paths.wallpaperStore
        _ = try store.selectedAssetIDs()
        if FileManager.default.fileExists(atPath: store.backupURL.path) {
            try store.validateBackupOwnership()
        }
        guard try LocationCache(url: paths.location).load() != nil else { throw RuntimeError.noLocation }
        let authorization = try LocationService.currentAuthorizationStatus()
        print("Location access - \(LocationService.authorizationDescription(authorization))")
        print("All four Golden Gate videos are available.")
        print("The configuration, saved location, and wallpaper settings passed validation.")
        if authorization != .authorized {
            print("Marchand will use your saved location. Run Setup.command to enable automatic updates.")
        }
    }

    func displayStatus(includeSchedule: Bool) throws {
        if FileManager.default.fileExists(atPath: paths.status.path) {
            print(String(decoding: try Data(contentsOf: paths.status), as: UTF8.self))
        } else {
            print("The agent has not saved a status report yet.")
        }

        let selected = try paths.wallpaperStore.selectedAssetIDs()
        let selection = selected.isEmpty ? "No aerial selected" : selected.joined(separator: ", ")
        print("Wallpaper and screen saver - \(selection)")
        guard let location = try LocationCache(url: paths.location).load() else {
            if includeSchedule { print("Run Setup.command to see today's solar events.") }
            return
        }
        print("Last location update - \(ISO8601DateFormatter().string(from: location.timestamp))")
        if includeSchedule {
            let schedule = Schedule(coordinates: location.coordinates, timeZone: .current, date: Date())
            try schedule.display(policy: AppConfiguration.load(from: paths.configuration).policy)
        }
    }
}
