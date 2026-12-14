import AppKit
import Foundation
import WallpaperCore

@main
@MainActor
struct MarchandMain {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let paths = AppPaths()
        do {
            let command = try Command(arguments)
            exit(try command.run(paths: paths))
        } catch RuntimeError.alreadyRunning {
            // A second launch must never replace the active agent's status.
            if arguments.isEmpty { return }
            report(diagnosticMessage(for: RuntimeError.alreadyRunning))
            exit(1)
        } catch {
            let message = diagnosticMessage(for: error)
            report(message)
            if arguments == ["daemon"] {
                if case RuntimeError.incompatible = error {
                    SolarAgent.recordStartupFailure(paths: paths, message: message, willRetry: false)
                    return
                }
                SolarAgent.recordStartupFailure(paths: paths, message: message, willRetry: true)
            }
            exit(1)
        }
    }

    private static func report(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

struct Command {
    enum Name: String {
        case help, assets, report, setup, daemon, doctor, once, status, schedule, restore
        case checkAssets = "check-assets"
        case authorizationStatus = "authorization-status"
        case hasAuthorization = "has-authorization"
        case hasLocation = "has-location"
        case validateBackup = "validate-backup"

        // A skipped check must never signal that a prerequisite was satisfied.
        var exitCodeForIncompleteSet: Int32 {
            switch self {
            case .checkAssets, .report, .doctor, .authorizationStatus, .hasAuthorization, .hasLocation,
                .validateBackup:
                3
            case .help, .assets, .setup, .daemon, .once, .status, .schedule, .restore:
                0
            }
        }
    }

    static let usage = """
        Marchand - Golden Gate

        Usage
          marchand assets | check-assets | report | status | doctor
          marchand schedule [--latitude LAT --longitude LON] [--date YYYY-MM-DD] [--time-zone Area/City]
          marchand setup | daemon | once | restore | validate-backup
          marchand authorization-status | has-authorization | has-location

        Use assets to list local videos or report to include agent status and today's solar events.
        Checks and report return exit code 3 if any of the four videos are unavailable.
        """

    let name: Name
    private let options: [String]

    init(_ arguments: [String]) throws {
        let raw = arguments.first ?? "daemon"
        guard let parsed = Name(rawValue: ["-h", "--help"].contains(raw) ? "help" : raw),
            parsed == .schedule || arguments.count <= 1
        else {
            throw RuntimeError.failure(Self.usage)
        }
        name = parsed
        options = Array(arguments.dropFirst())
    }

    @MainActor
    func run(
        paths: AppPaths,
        loadCatalog: (URL) throws -> AerialCatalog = AerialCatalog.init(wallpaperRoot:)
    ) throws -> Int32 {
        if name == .help {
            print(Self.usage)
            return 0
        }

        // Take one snapshot before starting AppKit, checking permissions, or writing any state.
        let catalog = try? loadCatalog(paths.wallpaperRoot)
        if name == .assets || name == .report {
            guard let catalog else {
                let message = "Marchand could not read the local wallpaper catalog."
                if name == .assets { throw RuntimeError.failure(message) }
                print(message)
                return name.exitCodeForIncompleteSet
            }
            print(catalog.report)
        }
        guard let catalog, catalog.isComplete else { return name.exitCodeForIncompleteSet }

        switch name {
        case .help, .assets, .checkAssets:
            return 0
        case .setup:
            _ = NSApplication.shared
            let session = SetupSession(paths: paths)
            session.start()
            withExtendedLifetime(session) { NSApp.run() }
        case .daemon:
            try checkCompatibility()
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)
            let agent = SolarAgent(paths: paths)
            try agent.start()
            withExtendedLifetime(agent) { NSApp.run() }
        case .doctor:
            try checkCompatibility()
            try Diagnostics(paths: paths).check()
        case .once:
            try checkCompatibility()
            try applyOnce(paths: paths, catalog: catalog)
        case .status, .report:
            try Diagnostics(paths: paths).displayStatus(includeSchedule: name == .report)
        case .schedule:
            let schedule = try Schedule(arguments: options, location: LocationCache(url: paths.location))
            try schedule.display(policy: AppConfiguration.load(from: paths.configuration).policy)
        case .authorizationStatus, .hasAuthorization:
            let status = try LocationService.currentAuthorizationStatus()
            let description = LocationService.authorizationDescription(status)
            if name == .authorizationStatus {
                print(description)
            } else if status != .authorized {
                throw RuntimeError.failure(
                    "Marchand does not have permission to use your location (\(description)).")
            }
        case .hasLocation:
            guard try LocationCache(url: paths.location).load() != nil else { throw RuntimeError.noLocation }
        case .restore:
            try checkCompatibility()
            let changed = try paths.wallpaperStore.restore()
            print(changed ? "Restored your previous wallpaper and screen saver." : "No changes were needed.")
        case .validateBackup:
            try paths.wallpaperStore.validateBackupOwnership()
        }
        return 0
    }

    private func checkCompatibility() throws {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else {
            throw RuntimeError.incompatible(
                "Marchand requires macOS 27 to change the wallpaper and screen saver.")
        }
        let preferences = UserDefaults(suiteName: "com.apple.wallpaper.aerial")
        guard preferences?.bool(forKey: "AerialManifestForceLocal") != true else {
            throw RuntimeError.incompatible("Disable the custom aerial manifest before using Marchand.")
        }
    }

    private func applyOnce(paths: AppPaths, catalog: AerialCatalog) throws {
        guard let fix = try LocationCache(url: paths.location).load() else { throw RuntimeError.noLocation }
        let policy = try AppConfiguration.load(from: paths.configuration).policy
        let now = Date()
        guard
            let plan = WallpaperPlan(catalog: catalog, coordinates: fix.coordinates, at: now, policy: policy)
        else { return }
        let changed = try paths.wallpaperStore.apply(assetID: plan.asset.id, at: now)
        print("\(plan.phase.rawValue.capitalized) - \(changed ? "Applied" : "Already selected")")
    }
}
