import AppKit
import Foundation

/// The main run loop drives both the solar deadline and periodic checks.
@MainActor
final class AgentEvents {
    private var observations: [NSObjectProtocol] = []
    private var transition: Timer?
    private var periodic: Timer?
    private var refresh: Timer?

    func observe(_ handler: @escaping @MainActor (String, Bool) -> Void) {
        func listen(_ center: NotificationCenter, _ name: Notification.Name, refresh: Bool) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in handler(name.rawValue, refresh) }
            }
            observations.append(token)
        }

        let workspace = NSWorkspace.shared.notificationCenter
        listen(workspace, NSWorkspace.didWakeNotification, refresh: true)
        listen(workspace, NSWorkspace.screensDidWakeNotification, refresh: true)
        listen(workspace, NSWorkspace.sessionDidBecomeActiveNotification, refresh: true)
        listen(workspace, NSWorkspace.sessionDidResignActiveNotification, refresh: false)

        listen(.default, .NSSystemTimeZoneDidChange, refresh: true)
        listen(.default, .NSCalendarDayChanged, refresh: true)
        listen(.default, Notification.Name("NSSystemClockDidChangeNotification"), refresh: true)

        // These are additional hints. Periodic checks also run while the screen is locked.
        let distributed = DistributedNotificationCenter.default()
        listen(distributed, Notification.Name("com.apple.screenIsLocked"), refresh: false)
        listen(distributed, Notification.Name("com.apple.screenIsUnlocked"), refresh: true)
        listen(distributed, Notification.Name("com.apple.screensaver.didstart"), refresh: false)
        listen(distributed, Notification.Name("com.apple.screensaver.didstop"), refresh: true)
    }

    func start(
        configuration: AppConfiguration, check: @escaping @MainActor () -> Void,
        updateLocation: @escaping @MainActor () -> Void
    ) {
        periodic = timer(after: configuration.reconciliationSeconds, repeats: true, action: check)
        refresh = timer(after: configuration.locationRefreshSeconds, repeats: true, action: updateLocation)
        periodic?.tolerance = min(5, configuration.reconciliationSeconds / 10)
        refresh?.tolerance = min(60, configuration.locationRefreshSeconds / 10)
    }

    func schedule(_ date: Date?, action: @escaping @MainActor () -> Void) {
        if let date, let transition, transition.isValid,
            abs(transition.fireDate.timeIntervalSince(date)) < 0.5
        {
            return
        }
        transition?.invalidate()
        transition = date.map {
            timer(after: max(0.5, $0.timeIntervalSinceNow + 0.25), repeats: false, action: action)
        }
    }

    private func timer(after interval: TimeInterval, repeats: Bool, action: @escaping @MainActor () -> Void)
        -> Timer
    {
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in
            Task { @MainActor in action() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
