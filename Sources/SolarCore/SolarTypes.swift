import Foundation

public enum SolarPhase: String, Codable, CaseIterable, Sendable {
    case day, sunset, twilight, night
}

/// Solar elevation thresholds in degrees. The sunrise and sunset threshold of -50 arcminutes
/// accounts for average atmospheric refraction and the Sun's radius.
public struct SolarPolicy: Codable, Equatable, Sendable {
    /// The elevation at which sunset gives way to twilight. The default is -6 degrees (civil dusk).
    public let sunsetEndElevation: Double
    /// The boundary between twilight and night. The default is -18 degrees at both
    /// astronomical dawn and astronomical dusk.
    public let twilightEndElevation: Double

    public static let `default` = SolarPolicy(uncheckedSunsetEnd: -6, twilight: -18)

    public init(sunsetEndElevation: Double = -6, twilightEndElevation: Double = -18) throws {
        guard sunsetEndElevation.isFinite, twilightEndElevation.isFinite,
            sunsetEndElevation < SolarCalculator.sunriseElevation,
            twilightEndElevation >= -90,
            twilightEndElevation < sunsetEndElevation
        else {
            throw ValidationError.invalidElevations
        }
        self.sunsetEndElevation = sunsetEndElevation
        self.twilightEndElevation = twilightEndElevation
    }

    private init(uncheckedSunsetEnd: Double, twilight: Double) {
        sunsetEndElevation = uncheckedSunsetEnd
        twilightEndElevation = twilight
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            sunsetEndElevation: values.decode(Double.self, forKey: .sunsetEndElevation),
            twilightEndElevation: values.decode(Double.self, forKey: .twilightEndElevation)
        )
    }

    public enum ValidationError: Error { case invalidElevations }
}

public struct SolarPosition: Equatable, Sendable {
    /// The geometric elevation of the Sun's center in degrees, without atmospheric refraction.
    public let elevation: Double
    /// Degrees clockwise from true north, in [0, 360).
    public let azimuth: Double
    /// Whether the Sun's elevation is increasing.
    public let rising: Bool
    public let declination: Double
    /// Apparent solar time minus mean solar time, in minutes.
    public let equationOfTime: Double
}

public enum SolarEventKind: String, Codable, CaseIterable, Sendable {
    case sunrise, sunset, sunsetEnd
    case civilDawn, civilDusk, nauticalDawn, nauticalDusk
    case astronomicalDawn, astronomicalDusk, twilightEnd
}

public struct SolarEvent: Equatable, Sendable {
    public let kind: SolarEventKind
    public let date: Date
    public let elevation: Double
    public let rising: Bool
}

public struct SolarTransition: Equatable, Sendable {
    public let date: Date
    /// The phase beginning at `date`.
    public let phase: SolarPhase
}
