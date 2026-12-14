import AppKit
import Foundation
import SolarCore
import WallpaperCore

@MainActor
final class SolarAgent {
    private let paths: AppPaths
    private let log: LocalLog
    private let events = AgentEvents()
    private var activity: NSObjectProtocol?
    private var lock: ProcessLock?
    private var lastStatus: AgentStatus?
    private var lastLifecycleEvent = "startup"

    private lazy var location = LocationService(
        cacheURL: paths.location,
        isEnabled: { [paths] in paths.completeCatalog() != nil },
        onUpdate: { [weak self] in self?.reconcile() },
        onError: { [weak self] _ in
            // Errors can arrive synchronously while the service initializes.
            Task { @MainActor in self?.reconcile() }
        },
        onAuthorizationChange: { [weak self] in self?.reconcile() }
    )

    init(paths: AppPaths) {
        self.paths = paths
        log = LocalLog(url: paths.log)
    }

    func start() throws {
        lock = try ProcessLock(url: paths.lock)
        let configuration = try AppConfiguration.load(from: paths.configuration)
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Select wallpaper at local solar events"
        )
        reconcile()
        location.start(requestAuthorization: false)
        events.start(
            configuration: configuration,
            check: { [weak self] in self?.reconcile() },
            updateLocation: { [weak self] in self?.location.refresh() }
        )
        events.observe { [weak self] name, refresh in
            guard let self else { return }
            self.lastLifecycleEvent = name
            self.reconcile()
            if refresh { self.location.refresh() }
        }
    }

    private func reconcile() {
        // A removed or incomplete file ends this run silently. launchd watches
        // the system video directory for the next change.
        guard let catalog = paths.completeCatalog() else { exit(0) }
        let now = Date()
        let fix = location.cachedLocation()
        var status = AgentStatus(evaluatedAt: now)
        status.processIdentifier = getpid()
        status.lastLifecycleEvent = lastLifecycleEvent
        status.locationObservedAt = fix?.timestamp
        status.usingCachedLocation =
            fix.map { now.timeIntervalSince($0.timestamp) > CachedLocation.maximumFixAge } ?? false
        status.locationAuthorization = location.authorizationStatusDescription()
        status.locationError = location.currentError()
        do {
            guard let fix else { throw RuntimeError.noLocation }
            let policy = try AppConfiguration.load(from: paths.configuration).policy
            guard
                let plan = WallpaperPlan(
                    catalog: catalog, coordinates: fix.coordinates, at: now, policy: policy)
            else { return }
            status.phase = plan.phase
            status.assetID = plan.asset.id
            status.nextTransition = plan.nextTransition
            if try paths.wallpaperStore.apply(assetID: plan.asset.id, at: now) {
                log.write("Applied the \(plan.phase.rawValue) wallpaper and screen saver.")
            }
        } catch {
            status.lastError = diagnosticMessage(for: error)
        }
        events.schedule(status.nextTransition) { [weak self] in self?.reconcile() }
        record(status)
    }

    private func record(_ status: AgentStatus) {
        guard status.shouldWrite(after: lastStatus) else { return }
        if let error = status.lastError, error != lastStatus?.lastError { log.write(error) }
        if let error = status.locationError, error != lastStatus?.locationError { log.write(error) }
        do {
            try PrivateFile.write(status, to: paths.status)
            lastStatus = status
        } catch {
            log.write("Marchand could not save the agent status. \(diagnosticMessage(for: error))")
        }
    }

    static func recordStartupFailure(paths: AppPaths, message: String, willRetry: Bool) {
        var status = AgentStatus(evaluatedAt: Date())
        status.lastError = message
        status.lastLifecycleEvent =
            willRetry ? "Startup failed. A retry is pending." : "Startup failed. The agent stopped."
        do {
            try PrivateFile.write(status, to: paths.status)
        } catch {
            fputs("Marchand could not save the startup status.\n", stderr)
        }
        LocalLog(url: paths.log).write(message)
    }
}
