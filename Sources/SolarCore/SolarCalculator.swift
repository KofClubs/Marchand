import Foundation

/// Uses the NOAA and Meeus formulas to calculate the Sun's position and event
/// times offline for modern dates. Calculations assume a level horizon and
/// average atmospheric refraction. Terrain and weather can affect observed times.
public struct SolarCalculator: Sendable {
    /// By USNO convention, the Sun's center is 50 arcminutes below the horizon at sunrise and sunset.
    public static let sunriseElevation = -50.0 / 60.0

    public init() {}

    public func position(at date: Date, coordinates: Coordinates) -> SolarPosition {
        let result = geometry(at: date, coordinates: coordinates)
        return SolarPosition(
            elevation: result.elevation, azimuth: result.azimuth,
            rising: slope(at: date, coordinates: coordinates) > 0,
            declination: result.declination,
            equationOfTime: result.equationOfTime)
    }

    /// Determines the phase from the Sun's elevation and direction of motion,
    /// even on days without a sunrise or sunset. By default, the sunset phase
    /// lasts until civil dusk. Dawn and evening twilight share the same phase.
    public func phase(
        at date: Date, coordinates: Coordinates,
        policy: SolarPolicy = .default
    ) -> SolarPhase {
        let sun = position(at: date, coordinates: coordinates)
        if sun.elevation >= Self.sunriseElevation {
            return .day
        }
        if sun.elevation <= policy.twilightEndElevation { return .night }
        return !sun.rising && sun.elevation > policy.sunsetEndElevation ? .sunset : .twilight
    }

    /// Returns events from the start of the local Gregorian day up to, but excluding,
    /// the start of the next day. Events can coincide, as astronomical dusk and
    /// the end of twilight do under the default policy.
    public func events(
        on date: Date, coordinates: Coordinates, timeZone: TimeZone,
        policy: SolarPolicy = .default
    ) -> [SolarEvent] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let day = calendar.dateInterval(of: .day, for: date) else { return [] }
        let intervals = monotonicBoundaries(from: day.start, to: day.end, coordinates: coordinates)
        let definitions: [(Double, SolarEventKind?, SolarEventKind?)] = [
            (Self.sunriseElevation, .sunrise, .sunset),
            (policy.sunsetEndElevation, nil, .sunsetEnd),
            (-6, .civilDawn, .civilDusk),
            (-12, .nauticalDawn, .nauticalDusk),
            (-18, .astronomicalDawn, .astronomicalDusk),
            (policy.twilightEndElevation, nil, .twilightEnd),
        ]
        var result: [SolarEvent] = []
        for (elevation, morning, evening) in definitions {
            for crossing in crossings(elevation: elevation, boundaries: intervals, coordinates: coordinates) {
                guard crossing.date >= day.start, crossing.date < day.end,
                    let kind = crossing.rising ? morning : evening
                else { continue }
                result.append(
                    SolarEvent(
                        kind: kind, date: crossing.date,
                        elevation: elevation, rising: crossing.rising))
            }
        }
        return result.sorted {
            $0.date == $1.date ? $0.kind.rawValue < $1.kind.rawValue : $0.date < $1.date
        }
    }

    /// Finds the next phase change within the search interval. Recalculate when
    /// the Mac wakes or when the clock, time zone, or location changes.
    public func nextTransition(
        after date: Date, coordinates: Coordinates,
        policy: SolarPolicy = .default,
        within interval: TimeInterval = 172_800
    ) -> SolarTransition? {
        guard interval.isFinite, interval > 0 else { return nil }
        let end = date.addingTimeInterval(interval)
        let boundaries = monotonicBoundaries(from: date, to: end, coordinates: coordinates)
        var candidates = Array(boundaries.dropFirst().dropLast())
        for elevation in [Self.sunriseElevation, policy.sunsetEndElevation, policy.twilightEndElevation] {
            candidates += crossings(
                elevation: elevation, boundaries: boundaries,
                coordinates: coordinates
            ).map(\.date)
        }
        // During continuous civil twilight, the phase can change when the Sun
        // starts rising or setting, even without crossing an elevation threshold.
        for candidate in candidates.sorted() where candidate > date && candidate <= end {
            // Check both sides to skip tangencies. This can miss phases shorter
            // than 0.2 seconds, especially when floating-point values nearly cancel.
            let before = phase(
                at: candidate.addingTimeInterval(-0.1), coordinates: coordinates, policy: policy)
            let afterDate = candidate.addingTimeInterval(0.1)
            let after = phase(at: afterDate, coordinates: coordinates, policy: policy)
            if before != after, afterDate <= end {
                // Schedule just after the crossing so a new lookup returns the same phase.
                return SolarTransition(date: afterDate, phase: after)
            }
        }
        return nil
    }

    private struct Geometry {
        let elevation: Double
        let azimuth: Double
        let declination: Double
        let equationOfTime: Double
    }

    private func geometry(at date: Date, coordinates: Coordinates) -> Geometry {
        let julianDay = date.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let t = (julianDay - 2_451_545) / 36_525
        let longitude = normalized(280.46646 + t * (36_000.76983 + t * 0.0003032), period: 360)
        let anomaly = radians(357.52911 + t * (35_999.05029 - 0.0001537 * t))
        let eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let center =
            sin(anomaly) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin(2 * anomaly) * (0.019993 - 0.000101 * t) + sin(3 * anomaly) * 0.000289
        let omega = radians(125.04 - 1934.136 * t)
        let apparentLongitude = radians(longitude + center - 0.00569 - 0.00478 * sin(omega))
        let meanObliquity = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliquity = radians(meanObliquity + 0.00256 * cos(omega))
        let declination = asin(sin(obliquity) * sin(apparentLongitude))
        let y = pow(tan(obliquity / 2), 2)
        let l = radians(longitude)
        let equationOfTime =
            4
            * degrees(
                y * sin(2 * l) - 2 * eccentricity * sin(anomaly)
                    + 4 * eccentricity * y * sin(anomaly) * cos(2 * l)
                    - 0.5 * y * y * sin(4 * l) - 1.25 * eccentricity * eccentricity * sin(2 * anomaly))
        let utcMinutes = normalized(date.timeIntervalSince1970, period: 86_400) / 60
        let solarMinutes = normalized(utcMinutes + equationOfTime + 4 * coordinates.longitude, period: 1440)
        let hourAngle = radians(solarMinutes / 4 - 180)
        let latitude = radians(coordinates.latitude)
        let sineElevation =
            sin(latitude) * sin(declination)
            + cos(latitude) * cos(declination) * cos(hourAngle)
        let elevation = degrees(asin(min(1, max(-1, sineElevation))))
        let azimuth = normalized(
            degrees(
                atan2(
                    sin(hourAngle),
                    cos(hourAngle) * sin(latitude) - tan(declination) * cos(latitude))) + 180, period: 360)
        return Geometry(
            elevation: elevation, azimuth: azimuth,
            declination: degrees(declination), equationOfTime: equationOfTime)
    }

    private func slope(at date: Date, coordinates: Coordinates) -> Double {
        geometry(at: date.addingTimeInterval(30), coordinates: coordinates).elevation
            - geometry(at: date.addingTimeInterval(-30), coordinates: coordinates).elevation
    }

    /// Splits the search at local maxima and minima of solar elevation.
    /// Near the poles, changes in declination can nearly cancel the Sun's daily
    /// motion. Check the slope's extrema to catch two reversals within 20 minutes.
    private func monotonicBoundaries(
        from start: Date, to end: Date,
        coordinates: Coordinates
    ) -> [Date] {
        var result = [start]
        var left = start
        var leftSlope = slope(at: left, coordinates: coordinates)
        while left < end {
            let right = min(left.addingTimeInterval(1200), end)
            let rightSlope = slope(at: right, coordinates: coordinates)
            var samples = [(date: left, value: leftSlope)]
            if abs(coordinates.latitude) >= 89,
                (leftSlope > 0 && rightSlope > 0) || (leftSlope < 0 && rightSlope < 0)
            {
                let leftCurvature = curvature(at: left, coordinates: coordinates)
                let rightCurvature = curvature(at: right, coordinates: coordinates)
                if (leftCurvature < 0 && rightCurvature > 0)
                    || (leftCurvature > 0 && rightCurvature < 0)
                {
                    let extremum = bisect(from: left, to: right) {
                        curvature(at: $0, coordinates: coordinates)
                    }
                    samples.append(
                        (
                            date: extremum,
                            value: slope(at: extremum, coordinates: coordinates)
                        ))
                }
            }
            samples.append((date: right, value: rightSlope))
            for (a, b) in zip(samples, samples.dropFirst()) {
                if (a.value < 0 && b.value >= 0) || (a.value > 0 && b.value <= 0) {
                    let root = bisect(from: a.date, to: b.date) {
                        slope(at: $0, coordinates: coordinates)
                    }
                    if root > start && root < end { result.append(root) }
                }
            }
            left = right
            leftSlope = rightSlope
        }
        result.append(end)
        return result
    }

    /// Estimates the change in slope using the same 60-second interval as the
    /// phase calculation. Only the sign matters when locating extrema.
    private func curvature(at date: Date, coordinates: Coordinates) -> Double {
        geometry(at: date.addingTimeInterval(60), coordinates: coordinates).elevation
            - 2 * geometry(at: date, coordinates: coordinates).elevation
            + geometry(at: date.addingTimeInterval(-60), coordinates: coordinates).elevation
    }

    private func crossings(
        elevation: Double, boundaries: [Date],
        coordinates: Coordinates
    ) -> [(date: Date, rising: Bool)] {
        var result: [(date: Date, rising: Bool)] = []
        for (left, right) in zip(boundaries, boundaries.dropFirst()) {
            let a = geometry(at: left, coordinates: coordinates).elevation - elevation
            let b = geometry(at: right, coordinates: coordinates).elevation - elevation
            guard (a <= 0 && b > 0) || (a >= 0 && b < 0) else { continue }
            let root =
                a == 0
                ? left
                : bisect(from: left, to: right) {
                    geometry(at: $0, coordinates: coordinates).elevation - elevation
                }
            if result.last.map({ abs($0.date.timeIntervalSince(root)) < 0.1 }) == true { continue }
            result.append((date: root, rising: b > a))
        }
        return result
    }

    private func bisect(from start: Date, to end: Date, value: (Date) -> Double) -> Date {
        var left = start
        var right = end
        let increasing = value(right) > value(left)
        while right.timeIntervalSince(left) > 0.01 {
            let middle = left.addingTimeInterval(right.timeIntervalSince(left) / 2)
            if (value(middle) < 0) == increasing { left = middle } else { right = middle }
        }
        return left.addingTimeInterval(right.timeIntervalSince(left) / 2)
    }

    private func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
    private func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
    private func normalized(_ value: Double, period: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: period)
        return remainder < 0 ? remainder + period : remainder
    }
}
