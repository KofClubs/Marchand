import AppKit
import CoreLocation
import Foundation
import SolarCore

/// Creating the manager on the main actor keeps Core Location callbacks on the main run loop.
@MainActor
final class LocationService: NSObject, @preconcurrency CLLocationManagerDelegate {
    static let settingsPath = "System Settings > Privacy & Security > Location Services"
    static let foregroundRequired = "Bring the Marchand window to the front, then click Try Again."
    private static let accessDenied =
        "Location access is off. Allow Marchand to use your location in \(settingsPath)."

    private let manager: CLLocationManager
    private let cache: LocationCache
    private let isEnabled: () -> Bool
    private let onUpdate: () -> Void
    private let onError: (String) -> Void
    private let onAuthorizationChange: () -> Void
    private var lastLocation: CachedLocation?
    private var running = false
    private var awaitingAuthorization = false
    private var requestInFlight = false
    private var requestTimeout: Task<Void, Never>?
    private var lastReportedError: String?
    private var cacheNeedsSave = false
    private let requirePersistedUpdate: Bool
    private var persistedUpdateThisSession: CachedLocation?

    init(
        cacheURL: URL, isEnabled: @escaping () -> Bool, onUpdate: @escaping () -> Void,
        onError: @escaping (String) -> Void, requirePersistedUpdate: Bool = false,
        onAuthorizationChange: @escaping () -> Void = {}
    ) {
        self.manager = CLLocationManager()
        self.cache = LocationCache(url: cacheURL)
        self.isEnabled = isEnabled
        self.onUpdate = onUpdate
        self.onError = onError
        self.onAuthorizationChange = onAuthorizationChange
        self.requirePersistedUpdate = requirePersistedUpdate
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        do {
            lastLocation = try cache.load()
        } catch {
            report("Marchand could not read the saved location. A new location is required.")
        }
    }

    func cachedLocation() -> CachedLocation? {
        // A clock change can put a previously valid timestamp in the future.
        guard let lastLocation, lastLocation.isUsable(at: Date()) else { return nil }
        return lastLocation
    }

    func currentError() -> String? { lastReportedError }

    func authorizationStatusDescription() -> String {
        Self.authorizationDescription(manager.authorizationStatus)
    }

    /// Checks permission without requesting access or reading the current location.
    static func currentAuthorizationStatus() throws -> CLAuthorizationStatus {
        // Core Location registers a new process asynchronously. Until registration
        // finishes, even an authorized app can briefly report .notDetermined.
        _ = NSApplication.shared
        let probe = AuthorizationProbe()
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            if probe.receivedCallback && probe.manager.authorizationStatus != .notDetermined {
                break
            }
            _ = RunLoop.main.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.1)))
        }
        guard probe.receivedCallback else {
            throw RuntimeError.failure("Marchand timed out while checking location access. Try again.")
        }
        return probe.manager.authorizationStatus
    }

    static func authorizationDescription(_ status: CLAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not-determined"
        default: return "unknown"
        }
    }

    /// Setup succeeds only after this session receives and saves a recent location.
    func hasAuthorizedPersistedUpdate() -> Bool {
        guard manager.authorizationStatus == .authorized,
            let fix = persistedUpdateThisSession,
            fix.isUsable(at: Date(), requireFresh: true)
        else { return false }
        return (try? cache.load()) == fix
    }

    func start(requestAuthorization: Bool, forceAuthorizationRetry: Bool = false) {
        running = true
        if manager.authorizationStatus == .notDetermined && requestAuthorization {
            guard isEnabled() else { return }
            guard NSApplication.shared.isActive else {
                report(Self.foregroundRequired)
                return
            }
            // macOS can ignore a request during activation. Allow an explicit retry.
            if forceAuthorizationRetry { awaitingAuthorization = false }
            guard !awaitingAuthorization else { return }
            awaitingAuthorization = true
            manager.requestWhenInUseAuthorization()
            return
        }
        refresh()
    }

    /// Requests a single location update only if the user has already granted access.
    func refresh() {
        guard running, !requestInFlight, isEnabled() else { return }
        switch manager.authorizationStatus {
        case .authorized:
            awaitingAuthorization = false
            requestInFlight = true
            manager.requestLocation()
            requestTimeout = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard let self, self.running, self.requestInFlight else { return }
                self.finishRequest()
                self.reportAvailability("Location Services did not respond in time.")
            }
        case .denied:
            reportAvailability(Self.accessDenied)
        case .restricted:
            reportAvailability("System policy restricts location access on this Mac.")
        case .notDetermined:
            if !awaitingAuthorization {
                reportAvailability(
                    "Marchand needs permission to use your location. Run Setup.command to grant access.")
            }
        default:
            reportAvailability("Marchand cannot reach Location Services right now.")
        }
    }

    func stop() {
        running = false
        awaitingAuthorization = false
        finishRequest()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard running else { return }
        if manager.authorizationStatus != .notDetermined {
            awaitingAuthorization = false
        }
        if manager.authorizationStatus != .authorized {
            finishRequest()
        } else {
            lastReportedError = nil
        }
        refresh()
        onAuthorizationChange()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard running, requestInFlight, manager.authorizationStatus == .authorized else { return }
        finishRequest()
        // A wallpaper video may have been removed while the request was pending.
        guard isEnabled() else { return }
        let now = Date()
        let valid = locations.compactMap { fix -> CachedLocation? in
            guard
                let coordinates = try? Coordinates(
                    latitude: fix.coordinate.latitude,
                    longitude: fix.coordinate.longitude),
                let candidate = try? CachedLocation(
                    coordinates: coordinates,
                    timestamp: fix.timestamp,
                    horizontalAccuracy: fix.horizontalAccuracy),
                candidate.isUsable(at: now, requireFresh: true)
            else { return nil }
            return candidate
        }
        guard
            let newest = valid.max(by: { first, second in
                first.timestamp == second.timestamp
                    ? first.horizontalAccuracy > second.horizontalAccuracy
                    : first.timestamp < second.timestamp
            })
        else {
            reportAvailability("The location was too old or too imprecise to use.")
            return
        }
        lastReportedError = nil
        if newest.supersedes(cachedLocation()) {
            lastLocation = newest
            cacheNeedsSave = true
        }
        // Setup must verify that it can save the location even if the reading is unchanged.
        if let lastLocation,
            cacheNeedsSave || (requirePersistedUpdate && newest == lastLocation)
        {
            do {
                try cache.save(lastLocation, now: now)
                cacheNeedsSave = false
                if newest == lastLocation { persistedUpdateThisSession = newest }
            } catch {
                report("Marchand can use the current location but could not save it for the next launch.")
            }
        }
        // An unchanged reading can still clear a previous error.
        onUpdate()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        guard running, requestInFlight else { return }
        finishRequest()
        if (error as? CLError)?.code == .denied {
            reportAvailability(Self.accessDenied)
        } else {
            // Keep coordinates and Core Location error details out of the log.
            reportAvailability("Marchand could not determine your current location.")
        }
    }

    private func finishRequest() {
        requestTimeout?.cancel()
        requestTimeout = nil
        manager.stopUpdatingLocation()
        requestInFlight = false
    }

    private func reportAvailability(_ reason: String) {
        let fallback =
            cachedLocation() == nil
            ? "Automatic switching will wait until a location is available."
            : "Marchand will use the last known location for now."
        report("\(reason) \(fallback)")
    }

    private func report(_ message: String) {
        guard message != lastReportedError else { return }
        lastReportedError = message
        onError(message)
    }
}

@MainActor
private final class AuthorizationProbe: NSObject, @preconcurrency CLLocationManagerDelegate {
    let manager = CLLocationManager()
    var receivedCallback = false
    override init() {
        super.init()
        manager.delegate = self
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        receivedCallback = true
    }
}
