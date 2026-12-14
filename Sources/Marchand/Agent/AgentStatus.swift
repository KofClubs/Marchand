import Foundation
import SolarCore

/// Preserve the flat JSON format read by the LaunchAgent health checks.
struct AgentStatus: Codable, Equatable {
    var evaluatedAt: Date
    var phase: SolarPhase?
    var assetID: String?
    var locationObservedAt: Date?
    var usingCachedLocation = false
    var nextTransition: Date?
    var lastError: String?
    var locationError: String?
    var locationAuthorization: String?
    var processIdentifier: Int32?
    var lastLifecycleEvent: String?

    func shouldWrite(after previous: AgentStatus?) -> Bool {
        guard let previous, (0..<300).contains(evaluatedAt.timeIntervalSince(previous.evaluatedAt)) else {
            return true
        }
        var comparable = self
        comparable.evaluatedAt = previous.evaluatedAt
        // Recomputing the same crossing can shift its estimate by milliseconds.
        if let nextTransition, let prior = previous.nextTransition,
            abs(nextTransition.timeIntervalSince(prior)) < 0.1
        {
            comparable.nextTransition = prior
        }
        return comparable != previous
    }
}
