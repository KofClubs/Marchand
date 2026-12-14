import Foundation

enum RuntimeError: LocalizedError {
    case failure(String)
    case incompatible(String)
    case alreadyRunning
    case noLocation

    var errorDescription: String? {
        switch self {
        case .failure(let message), .incompatible(let message): return message
        case .alreadyRunning: return "Marchand is already running."
        case .noLocation: return "No saved location is available. Run Setup.command to save your location."
        }
    }
}

/// Keep diagnostics in English even when macOS uses a different language.
func diagnosticMessage(for error: Error) -> String {
    if let message = (error as? LocalizedError)?.errorDescription { return message }
    if error is DecodingError { return "Marchand could not read the saved data. Check the file format." }
    let systemError = error as NSError
    return "Marchand encountered a system error (\(systemError.domain), code \(systemError.code))."
}
