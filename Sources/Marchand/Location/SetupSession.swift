import AppKit
import Foundation

@MainActor
final class SetupSession: NSObject, NSWindowDelegate {
    private var timeout: Timer?
    private var activationObserver: NSObjectProtocol?
    private var keyWindowObserver: NSObjectProtocol?
    private var window: NSWindow?
    private var message: NSTextField?
    private var automaticRequestSent = false
    private var authorizationTask: Task<Void, Never>?
    private let paths: AppPaths
    private lazy var service: LocationService = LocationService(
        cacheURL: paths.location,
        isEnabled: { [paths] in paths.completeCatalog() != nil },
        onUpdate: { [weak self] in
            guard let self, self.service.hasAuthorizedPersistedUpdate() else { return }
            self.finish(success: true)
        },
        onError: { [weak self] message in self?.showError(message) },
        requirePersistedUpdate: true
    )

    init(paths: AppPaths) {
        self.paths = paths
    }

    func windowWillClose(_ notification: Notification) {
        cancelSetup()
    }

    func start() {
        NSApp.setActivationPolicy(.regular)
        resetSetupTimeout()
        let panel = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 250),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.delegate = self
        panel.title = "Marchand Location Setup"
        panel.isReleasedWhenClosed = false
        let summary = NSTextField(
            wrappingLabelWithString: """
                Marchand uses your location to match your wallpaper and screen saver to local daylight. \
                It calculates sunrise, sunset, and twilight on this Mac and saves only your latest location.
                """)
        summary.frame = NSRect(x: 28, y: 157, width: 464, height: 68)
        panel.contentView?.addSubview(summary)
        let text = NSTextField(
            wrappingLabelWithString: "When macOS asks to use your location, click Allow.")
        text.frame = NSRect(x: 28, y: 74, width: 464, height: 76)
        panel.contentView?.addSubview(text)
        message = text
        let button = NSButton(title: "Try Again", target: self, action: #selector(retryAuthorization))
        button.frame = NSRect(x: 340, y: 25, width: 150, height: 34)
        panel.contentView?.addSubview(button)
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelSetup))
        cancel.frame = NSRect(x: 28, y: 25, width: 90, height: 34)
        panel.contentView?.addSubview(cancel)
        window = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: NSApp, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.authorize() }
        }
        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: panel, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.authorize() }
        }
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in
            if NSApp.isActive { self?.authorize() }
        }
    }

    private func resetSetupTimeout() {
        timeout?.invalidate()
        timeout = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.finish(success: false)
            }
        }
    }

    private func authorize() {
        guard !automaticRequestSent, authorizationTask == nil else { return }
        scheduleAuthorization(forceRetry: false)
    }

    @objc private func retryAuthorization() {
        resetSetupTimeout()
        scheduleAuthorization(forceRetry: true)
    }

    private func scheduleAuthorization(forceRetry: Bool) {
        guard NSApp.isActive else { return }
        authorizationTask?.cancel()
        authorizationTask = Task { @MainActor [weak self] in
            // Wait for macOS to recognize Marchand as the active app before requesting access.
            do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
            guard let self else { return }
            self.authorizationTask = nil
            guard NSApp.isActive, self.window?.isKeyWindow == true,
                NSWorkspace.shared.frontmostApplication?.processIdentifier
                    == ProcessInfo.processInfo.processIdentifier
            else {
                self.message?.stringValue = LocationService.foregroundRequired
                return
            }
            guard forceRetry || !self.automaticRequestSent else { return }
            self.automaticRequestSent = true
            self.message?.stringValue =
                "Waiting for your location. If macOS asks for permission, click Allow. If nothing happens, click Try Again."
            self.service.start(requestAuthorization: true, forceAuthorizationRetry: forceRetry)
        }
    }

    @objc private func cancelSetup() { exit(1) }

    private func showError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        self.message?.stringValue = message
    }

    private func finish(success: Bool) {
        let succeeded = success && service.hasAuthorizedPersistedUpdate()
        timeout?.invalidate()
        authorizationTask?.cancel()
        service.stop()
        if !succeeded {
            showError(
                "Location setup did not finish. Check access for Marchand in \(LocationService.settingsPath) and try again."
            )
        }
        exit(succeeded ? 0 : 1)
    }
}
