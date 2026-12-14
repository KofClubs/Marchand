import AppKit
import CoreGraphics
import Darwin
import Foundation

// Observe new Marchand processes without activating the app or opening a window.
// Record window counts only. Do not collect window titles or screen images.
@main
struct SilentStartObserver {
    @MainActor
    static func main() {
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            guard arguments.count == 1 || arguments.count == 2 else {
                throw ProbeError.message("Run check-silent-start OUTPUT.json [DURATION_SECONDS]")
            }
            let output = URL(fileURLWithPath: arguments[0]).standardizedFileURL
            let duration = arguments.count == 2 ? Double(arguments[1]) : 30
            guard let duration, duration.isFinite, (1...120).contains(duration) else {
                throw ProbeError.message("Choose a duration between 1 and 120 seconds.")
            }

            let started = Date()
            let deadline = started.addingTimeInterval(duration)
            let formatter = ISO8601DateFormatter()
            let bundleIdentifier = "local.marchand"
            let alreadyRunning = Set(
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
                    .map(\.processIdentifier))
            var observations: [pid_t: PIDObservation] = [:]
            var polls = 0
            var pollsWithoutApplication = 0
            var pollsWithoutLiveProcess = 0
            var skippedNonpositivePIDEntries = 0
            var skippedTerminatedApplicationEntries = 0
            var failedWindowQueries = 0
            var previousPoll = started
            var largestPollGap: TimeInterval = 0
            // Keep the run loop active while waiting for Marchand to start.
            let heartbeat = Timer(timeInterval: 0.010, repeats: true) { _ in }
            RunLoop.main.add(heartbeat, forMode: .common)
            defer { heartbeat.invalidate() }

            print("Watching for new Marchand processes for \(duration) seconds.")
            fflush(stdout)
            repeat {
                let now = Date()
                largestPollGap = max(largestPollGap, now.timeIntervalSince(previousPoll))
                previousPoll = now
                polls += 1
                let applications = NSRunningApplication.runningApplications(
                    withBundleIdentifier: bundleIdentifier)
                if applications.isEmpty { pollsWithoutApplication += 1 }
                let liveApplications = applications.filter { application in
                    // Apps without a process ID report -1. NSRunningApplication
                    // objects can also outlive the processes they represent.
                    guard application.processIdentifier > 0 else {
                        skippedNonpositivePIDEntries += 1
                        return false
                    }
                    guard !application.isTerminated else {
                        skippedTerminatedApplicationEntries += 1
                        return false
                    }
                    return !alreadyRunning.contains(application.processIdentifier)
                }
                if liveApplications.isEmpty {
                    pollsWithoutLiveProcess += 1
                } else {
                    // Count windows on every layer, including menu bar items.
                    let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]
                    if windows == nil { failedWindowQueries += 1 }
                    for application in liveApplications {
                        let pid = application.processIdentifier
                        let policy = application.activationPolicy
                        let windowCount = windows?.reduce(into: 0) { count, window in
                            if (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid {
                                count += 1
                            }
                        }
                        var observation =
                            observations[pid]
                            ?? PIDObservation(
                                firstSeenAt: now, firstPolicy: policyName(policy))
                        observation.sample(
                            at: now, policy: policyName(policy),
                            active: application.isActive, windowCount: windowCount)
                        observations[pid] = observation
                    }
                }
                // NSRunningApplication refreshes its cached properties on the next
                // pass through the main run loop.
                _ = RunLoop.main.run(
                    mode: .default,
                    before: min(deadline, Date().addingTimeInterval(0.010)))
            } while Date() < deadline

            let finished = Date()
            let rows = observations.keys.sorted().compactMap { pid in
                observations[pid]?.json(pid: pid, formatter: formatter)
            }
            let regularSeen = observations.values.contains { $0.regularSamples > 0 }
            let activeSeen = observations.values.contains { $0.activeSamples > 0 }
            let windowsSeen = observations.values.contains { $0.samplesWithWindows > 0 }
            let unknownPolicySeen = observations.values.contains {
                $0.policyCounts["unknown", default: 0] > 0
            }
            let passed =
                !observations.isEmpty && !regularSeen && !activeSeen && !windowsSeen
                && !unknownPolicySeen && failedWindowQueries == 0
            let result: [String: Any] = [
                "application": "Marchand",
                "bundleIdentifier": bundleIdentifier,
                "startedAt": formatter.string(from: started),
                "finishedAt": formatter.string(from: finished),
                "elapsedSeconds": finished.timeIntervalSince(started),
                "requestedPollIntervalMilliseconds": 10,
                "largestPollGapMilliseconds": largestPollGap * 1000,
                "pollCount": polls,
                "pollsWithoutApplication": pollsWithoutApplication,
                "pollsWithoutLiveProcess": pollsWithoutLiveProcess,
                "skippedNonpositivePIDEntryCount": skippedNonpositivePIDEntries,
                "skippedTerminatedApplicationEntryCount": skippedTerminatedApplicationEntries,
                "registeredPIDCount": observations.count,
                "anyRegularPolicy": regularSeen,
                "anyActiveApplication": activeSeen,
                "anyApplicationWindows": windowsSeen,
                "failedWindowQueryCount": failedWindowQueries,
                "passed": passed,
                "observedProcesses": rows,
                "scope":
                    "The check samples activation policies and window counts for new Marchand processes. It counts invalid process IDs and terminated apps separately. It captures no screen images.",
            ]
            try FileManager.default.createDirectory(
                at: output.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
                .write(to: output, options: .atomic)
            print(
                "\(passed ? "PASS" : "FAIL") - \(observations.count) processes, \(polls) samples, regular=\(regularSeen), active=\(activeSeen), windows=\(windowsSeen), window query failures=\(failedWindowQueries). Saved the report to \(output.path)."
            )
            exit(passed ? 0 : 1)
        } catch {
            let systemError = error as NSError
            let detail =
                (error as? ProbeError)?.errorDescription
                ?? "System error (\(systemError.domain), code \(systemError.code))."
            fputs("Could not complete the startup check. \(detail)\n", stderr)
            exit(2)
        }
    }

    private static func policyName(_ policy: NSApplication.ActivationPolicy) -> String {
        switch policy {
        case .regular: "regular"
        case .accessory: "accessory"
        case .prohibited: "prohibited"
        @unknown default: "unknown"
        }
    }
}

private struct PIDObservation {
    let firstSeenAt: Date
    let firstPolicy: String
    var lastSeenAt: Date?
    var sampleCount = 0
    var policyCounts: [String: Int] = [:]
    var regularSamples = 0
    var activeSamples = 0
    var windowQuerySamples = 0
    var samplesWithWindows = 0
    var maximumWindowCount = 0

    mutating func sample(at date: Date, policy: String, active: Bool, windowCount: Int?) {
        lastSeenAt = date
        sampleCount += 1
        policyCounts[policy, default: 0] += 1
        if policy == "regular" { regularSamples += 1 }
        if active { activeSamples += 1 }
        if let windowCount {
            windowQuerySamples += 1
            if windowCount > 0 { samplesWithWindows += 1 }
            maximumWindowCount = max(maximumWindowCount, windowCount)
        }
    }

    func json(pid: pid_t, formatter: ISO8601DateFormatter) -> [String: Any] {
        [
            "processIdentifier": pid,
            "firstSeenAt": formatter.string(from: firstSeenAt),
            "lastSeenAt": formatter.string(from: lastSeenAt ?? firstSeenAt),
            "firstAppearancePolicy": firstPolicy,
            "sampleCount": sampleCount,
            "policySampleCounts": policyCounts,
            "regularPolicySampleCount": regularSamples,
            "activeSampleCount": activeSamples,
            "windowQuerySampleCount": windowQuerySamples,
            "samplesWithWindows": samplesWithWindows,
            "maximumWindowCount": maximumWindowCount,
        ]
    }
}

private enum ProbeError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let message): message
        }
    }
}
