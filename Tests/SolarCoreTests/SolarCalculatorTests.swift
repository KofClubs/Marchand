import Foundation
import XCTest

@testable import SolarCore

final class SolarCalculatorTests: XCTestCase {
    private let calculator = SolarCalculator()

    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    private func coordinates(_ latitude: Double, _ longitude: Double) throws -> Coordinates {
        try Coordinates(latitude: latitude, longitude: longitude)
    }

    func testPublishedNRELPositionExample() throws {
        // The SPA test case uses Golden, Colorado, on 2003-10-17 at 12:30:30 UTC-7.
        // https://midcdmz.nlr.gov/spa/spa_tester.c
        // The tolerance of 0.03 degrees accounts for refraction and parallax in the SPA
        // zenith angle. This comparison does not establish SPA-level precision.
        let sun = calculator.position(
            at: date("2003-10-17T19:30:30Z"),
            coordinates: try coordinates(39.742476, -105.1786))
        XCTAssertEqual(sun.elevation, 90 - 50.111622, accuracy: 0.03)
        XCTAssertEqual(sun.azimuth, 194.340241, accuracy: 0.03)
        XCTAssertFalse(sun.rising)
        XCTAssertTrue((-23.5...23.5).contains(sun.declination))
        XCTAssertTrue((-17...17).contains(sun.equationOfTime))
    }

    func testPublishedNOAANewYorkRiseSetAndDST() throws {
        // Expected times from NOAA's 2024 table for 40.72 N, 74.02 W include local DST adjustments.
        // https://gml.noaa.gov/grad/solcalc/table.php?lat=40.72&lon=-74.02&year=2024
        // Allow 90 seconds because NOAA rounds to whole minutes.
        let cases = [
            ("2024-06-21T12:00:00-04:00", "2024-06-21T05:25:00-04:00", "2024-06-21T20:31:00-04:00"),
            ("2024-12-21T12:00:00-05:00", "2024-12-21T07:17:00-05:00", "2024-12-21T16:32:00-05:00"),
            ("2024-03-10T12:00:00-04:00", "2024-03-10T07:15:00-04:00", "2024-03-10T18:58:00-04:00"),
            ("2024-11-03T12:00:00-05:00", "2024-11-03T06:29:00-05:00", "2024-11-03T16:49:00-05:00"),
        ]
        let zone = TimeZone(identifier: "America/New_York")!
        let location = try coordinates(40.72, -74.02)
        for (day, sunrise, sunset) in cases {
            let events = calculator.events(on: date(day), coordinates: location, timeZone: zone)
            let rise = try XCTUnwrap(events.first { $0.kind == .sunrise })
            let set = try XCTUnwrap(events.first { $0.kind == .sunset })
            XCTAssertEqual(rise.date.timeIntervalSince(date(sunrise)), 0, accuracy: 90, day)
            XCTAssertEqual(set.date.timeIntervalSince(date(sunset)), 0, accuracy: 90, day)
            XCTAssertTrue(rise.rising)
            XCTAssertFalse(set.rising)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let dayInterval = try XCTUnwrap(calendar.dateInterval(of: .day, for: date(day)))
            XCTAssertTrue(events.allSatisfy { $0.date >= dayInterval.start && $0.date < dayInterval.end })
            if day.hasPrefix("2024-03-10") { XCTAssertEqual(dayInterval.duration, 23 * 3600) }
            if day.hasPrefix("2024-11-03") { XCTAssertEqual(dayInterval.duration, 25 * 3600) }
        }
    }

    func testAstronomicalNightAndSharedMorningTwilight() throws {
        let location = try coordinates(35, -120)
        let events = calculator.events(
            on: date("2024-09-22T12:00:00-07:00"), coordinates: location,
            timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        for event in events {
            let sun = calculator.position(at: event.date, coordinates: location)
            XCTAssertEqual(sun.elevation, event.elevation, accuracy: 0.0001, event.kind.rawValue)
            XCTAssertEqual(sun.rising, event.rising)
        }
        let expected: [(SolarEventKind, SolarPhase, SolarPhase)] = [
            (.sunrise, .twilight, .day), (.sunset, .day, .sunset),
            (.civilDusk, .sunset, .twilight), (.sunsetEnd, .sunset, .twilight),
            (.nauticalDusk, .twilight, .twilight), (.astronomicalDusk, .twilight, .night),
            (.civilDawn, .twilight, .twilight), (.nauticalDawn, .twilight, .twilight),
            (.astronomicalDawn, .night, .twilight),
        ]
        for (kind, before, after) in expected {
            let event = try XCTUnwrap(events.first { $0.kind == kind })
            XCTAssertEqual(
                calculator.phase(at: event.date.addingTimeInterval(-1), coordinates: location), before)
            XCTAssertEqual(
                calculator.phase(at: event.date.addingTimeInterval(1), coordinates: location), after)
        }
        XCTAssertEqual(
            events.filter { $0.kind == .astronomicalDusk }.first?.date,
            events.filter { $0.kind == .twilightEnd }.first?.date)
        XCTAssertEqual(
            events.filter { $0.kind == .civilDusk }.first?.date,
            events.filter { $0.kind == .sunsetEnd }.first?.date)
        XCTAssertEqual(SolarPolicy.default.sunsetEndElevation, -6)
        XCTAssertEqual(SolarPolicy.default.twilightEndElevation, -18)
        XCTAssertEqual(SolarCalculator.sunriseElevation, -50.0 / 60.0)
    }

    func testNauticalSunsetEndPolicyAndAstronomicalNight() throws {
        let location = try coordinates(51.5074, -0.1278)
        let policy = try SolarPolicy(sunsetEndElevation: -12, twilightEndElevation: -18)
        let events = calculator.events(
            on: date("2024-03-20T12:00:00Z"), coordinates: location,
            timeZone: TimeZone(identifier: "Europe/London")!, policy: policy)
        let civil = try XCTUnwrap(events.first { $0.kind == .civilDusk })
        let nautical = try XCTUnwrap(events.first { $0.kind == .nauticalDusk })
        let dusk = try XCTUnwrap(events.first { $0.kind == .astronomicalDusk })
        let dawn = try XCTUnwrap(events.first { $0.kind == .astronomicalDawn })
        XCTAssertEqual(
            calculator.phase(at: civil.date.addingTimeInterval(1), coordinates: location, policy: policy),
            .sunset)
        XCTAssertEqual(
            calculator.phase(at: nautical.date.addingTimeInterval(1), coordinates: location, policy: policy),
            .twilight)
        XCTAssertEqual(
            calculator.phase(at: dusk.date.addingTimeInterval(1), coordinates: location, policy: policy),
            .night)
        XCTAssertEqual(
            calculator.phase(at: dawn.date.addingTimeInterval(-1), coordinates: location, policy: policy),
            .night)
        XCTAssertEqual(
            calculator.phase(at: dawn.date.addingTimeInterval(1), coordinates: location, policy: policy),
            .twilight)
        XCTAssertEqual(events.first { $0.kind == .sunsetEnd }?.date, nautical.date)
        XCTAssertEqual(events.first { $0.kind == .twilightEnd }?.date, dusk.date)
    }

    func testPolarDayRemainsDayWhenTheDescendingSunFallsBelowSixDegrees() throws {
        let location = try coordinates(68, 15)
        let instant = date("2024-06-21T00:00:00Z")
        let events = calculator.events(
            on: instant, coordinates: location,
            timeZone: TimeZone(identifier: "Arctic/Longyearbyen")!)
        XCTAssertFalse(events.contains { $0.kind == .sunrise || $0.kind == .sunset })
        var hasDescendingLowSun = false
        for minutes in stride(from: 0, to: 24 * 60, by: 15) {
            let now = instant.addingTimeInterval(Double(minutes) * 60)
            let sun = calculator.position(at: now, coordinates: location)
            XCTAssertGreaterThan(sun.elevation, SolarCalculator.sunriseElevation)
            XCTAssertEqual(calculator.phase(at: now, coordinates: location), .day)
            if !sun.rising && sun.elevation < 6 { hasDescendingLowSun = true }
        }
        XCTAssertTrue(hasDescendingLowSun)
        XCTAssertNil(calculator.nextTransition(after: instant, coordinates: location))
    }

    func testLocalDayAcrossDateLineAndFractionalTimeZones() throws {
        let locations = [
            (1.8721, -157.4278, "Pacific/Kiritimati", "2024-03-20T12:00:00+14:00"),
            (-13.8333, -171.75, "Pacific/Apia", "2024-03-20T12:00:00+13:00"),
            (27.7172, 85.324, "Asia/Kathmandu", "2024-03-20T12:00:00+05:45"),
        ]
        for (latitude, longitude, name, localDate) in locations {
            let zone = TimeZone(identifier: name)!
            let location = try coordinates(latitude, longitude)
            let events = calculator.events(on: date(localDate), coordinates: location, timeZone: zone)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let interval = try XCTUnwrap(calendar.dateInterval(of: .day, for: date(localDate)))
            XCTAssertTrue(events.allSatisfy { $0.date >= interval.start && $0.date < interval.end }, name)
            XCTAssertEqual(events.filter { $0.kind == .sunrise }.count, 1, name)
            XCTAssertEqual(events.filter { $0.kind == .sunset }.count, 1, name)
            let rise = try XCTUnwrap(events.first { $0.kind == .sunrise })
            let set = try XCTUnwrap(events.first { $0.kind == .sunset })
            XCTAssertTrue((5...8).contains(calendar.component(.hour, from: rise.date)), name)
            XCTAssertTrue((17...20).contains(calendar.component(.hour, from: set.date)), name)
        }
    }

    func testPolarDayAndNightHaveNoInventedSunriseOrSunset() throws {
        let location = try coordinates(89, 15)
        let zone = TimeZone(identifier: "Arctic/Longyearbyen")!
        for (day, expected) in [
            ("2024-06-21T12:00:00Z", SolarPhase.day),
            ("2024-12-21T12:00:00Z", SolarPhase.night),
        ] {
            let instant = date(day)
            let events = calculator.events(on: instant, coordinates: location, timeZone: zone)
            XCTAssertFalse(events.contains { $0.kind == .sunrise || $0.kind == .sunset })
            for hours in stride(from: 0, to: 24, by: 2) {
                XCTAssertEqual(
                    calculator.phase(
                        at: instant.addingTimeInterval(Double(hours) * 3600), coordinates: location), expected
                )
            }
            XCTAssertNil(calculator.nextTransition(after: instant, coordinates: location))
        }
    }

    func testContinuousPolarTwilightStaysTwilightAcrossBothSolarDirections() throws {
        // The Sun stays between -18 degrees and -6 degrees all day, so the phase should
        // remain twilight through solar noon and midnight.
        let location = try coordinates(89, 15)
        let instant = date("2024-03-01T00:00:00Z")
        let events = calculator.events(
            on: instant, coordinates: location,
            timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertFalse(
            events.contains {
                [.sunrise, .sunset, .astronomicalDawn, .astronomicalDusk].contains($0.kind)
            })
        var directions = Set<Bool>()
        for minutes in stride(from: 0, to: 24 * 60, by: 30) {
            let now = instant.addingTimeInterval(Double(minutes) * 60)
            let sun = calculator.position(at: now, coordinates: location)
            XCTAssertLessThan(sun.elevation, SolarPolicy.default.sunsetEndElevation)
            XCTAssertGreaterThan(sun.elevation, SolarPolicy.default.twilightEndElevation)
            XCTAssertEqual(calculator.phase(at: now, coordinates: location), .twilight)
            directions.insert(sun.rising)
        }
        XCTAssertEqual(directions, [true, false])
        // Limit the search to this UTC day. Civil twilight can return on later days.
        XCTAssertNil(calculator.nextTransition(after: instant, coordinates: location, within: 86_400))
    }

    func testStandardPhaseTransitionsTrackRealSolarEvents() throws {
        let location = try coordinates(35, -120)
        let events = calculator.events(
            on: date("2024-09-22T12:00:00-07:00"),
            coordinates: location,
            timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        for (kind, before, after) in [
            (SolarEventKind.astronomicalDawn, SolarPhase.night, SolarPhase.twilight),
            (SolarEventKind.sunrise, SolarPhase.twilight, SolarPhase.day),
            (SolarEventKind.sunset, SolarPhase.day, SolarPhase.sunset),
            (SolarEventKind.civilDusk, SolarPhase.sunset, SolarPhase.twilight),
            (SolarEventKind.astronomicalDusk, SolarPhase.twilight, SolarPhase.night),
        ] {
            let event = try XCTUnwrap(events.first { $0.kind == kind })
            XCTAssertEqual(
                calculator.phase(at: event.date.addingTimeInterval(-1), coordinates: location), before)
            XCTAssertEqual(
                calculator.phase(at: event.date.addingTimeInterval(1), coordinates: location), after)
            let transition = try XCTUnwrap(
                calculator.nextTransition(
                    after: event.date.addingTimeInterval(-1),
                    coordinates: location))
            XCTAssertEqual(transition.phase, after)
            XCTAssertEqual(transition.date.timeIntervalSince(event.date), 0, accuracy: 0.2)
        }
    }

    func testBriefSunriseNearPolarCircleIsNotSkippedBySampling() throws {
        // Near the edge of polar night, sunrise and sunset can both occur
        // between consecutive samples taken 20 minutes apart.
        let location = try coordinates(67.39, 0)
        let events = calculator.events(
            on: date("2024-12-21T12:00:00Z"), coordinates: location,
            timeZone: TimeZone(secondsFromGMT: 0)!)
        let rise = try XCTUnwrap(events.first { $0.kind == .sunrise })
        let set = try XCTUnwrap(events.first { $0.kind == .sunset })
        XCTAssertGreaterThan(set.date.timeIntervalSince(rise.date), 0)
        XCTAssertLessThan(set.date.timeIntervalSince(rise.date), 20 * 60)
        let midpoint = rise.date.addingTimeInterval(set.date.timeIntervalSince(rise.date) / 2)
        XCTAssertGreaterThan(
            calculator.position(at: midpoint, coordinates: location).elevation,
            SolarCalculator.sunriseElevation)
    }

    func testBriefPolarDirectionReversalIsNotSkippedByTwentyMinuteSamples() throws {
        // The seasonal change in declination nearly cancels the Sun's daily motion.
        // The Sun reverses direction twice between 18:00 and 18:20 UTC while its
        // elevation stays near -4.874 degrees, within civil twilight.
        let location = try coordinates(89.93791501879214, 0)
        let start = date("2024-03-07T00:00:00Z")
        XCTAssertEqual(calculator.phase(at: date("2024-03-07T18:08:00Z"), coordinates: location), .twilight)
        XCTAssertEqual(calculator.phase(at: date("2024-03-07T18:10:00Z"), coordinates: location), .sunset)
        XCTAssertEqual(calculator.phase(at: date("2024-03-07T18:13:00Z"), coordinates: location), .twilight)

        let first = try XCTUnwrap(
            calculator.nextTransition(after: start, coordinates: location, within: 86_400))
        XCTAssertEqual(first.phase, .sunset)
        XCTAssertEqual(first.date.timeIntervalSince(date("2024-03-07T18:09:00Z")), 0, accuracy: 15)
        XCTAssertEqual(calculator.phase(at: first.date, coordinates: location), first.phase)
        let second = try XCTUnwrap(calculator.nextTransition(after: first.date, coordinates: location))
        XCTAssertEqual(second.phase, .twilight)
        XCTAssertEqual(second.date.timeIntervalSince(date("2024-03-07T18:12:30Z")), 0, accuracy: 15)
        XCTAssertEqual(calculator.phase(at: second.date, coordinates: location), second.phase)
        XCTAssertGreaterThan(second.date.timeIntervalSince(first.date), 120)
        XCTAssertLessThan(second.date.timeIntervalSince(first.date), 300)
    }

    func testNearTangentPolarSlopeDoesNotInventADirectionChange() throws {
        // At this slightly higher latitude, the slope stays positive even
        // at its minimum, so the sunset phase never begins.
        let location = try coordinates(89.93791901879214, 0)
        let start = date("2024-03-07T00:00:00Z")
        for minutes in stride(from: 0, to: 24 * 60, by: 20) {
            let now = start.addingTimeInterval(Double(minutes) * 60)
            XCTAssertTrue(calculator.position(at: now, coordinates: location).rising)
            XCTAssertEqual(calculator.phase(at: now, coordinates: location), .twilight)
        }
        XCTAssertTrue(calculator.position(at: date("2024-03-07T18:10:00Z"), coordinates: location).rising)
        XCTAssertNil(calculator.nextTransition(after: start, coordinates: location, within: 86_400))
    }

    func testColdStartEqualsTransitionDrivenDayWalk() throws {
        let locations = [
            (35, -120), (-33.87, 151.21), (65.7, 24.57), (69.65, 18.96), (1.87, -157.43),
        ]
        for (latitude, longitude) in locations {
            let location = try coordinates(latitude, longitude)
            for start in [date("2024-06-20T00:00:00Z"), date("2024-12-20T00:00:00Z")] {
                let end = start.addingTimeInterval(48 * 3600)
                var active = calculator.phase(at: start, coordinates: location)
                var transition = calculator.nextTransition(after: start, coordinates: location)
                var changes = 0
                for seconds in stride(from: 0.0, through: 48 * 3600, by: 137) {
                    let now = start.addingTimeInterval(seconds)
                    while let next = transition, next.date <= now {
                        XCTAssertEqual(calculator.phase(at: next.date, coordinates: location), next.phase)
                        active = next.phase
                        transition = calculator.nextTransition(after: next.date, coordinates: location)
                        if let future = transition { XCTAssertGreaterThan(future.date, next.date) }
                        changes += 1
                        XCTAssertLessThan(changes, 20)
                    }
                    XCTAssertEqual(
                        active, calculator.phase(at: now, coordinates: location),
                        "\(latitude), \(longitude), \(now)")
                }
                XCTAssertTrue(transition == nil || transition!.date > end.addingTimeInterval(-137))
            }
        }
    }

    func testPolesAndLongitudeEndpointsRemainFinite() throws {
        for latitude in [-90.0, 0, 90] {
            for longitude in [-180.0, 0, 180] {
                let sun = calculator.position(
                    at: date("2024-03-20T12:00:00Z"),
                    coordinates: try coordinates(latitude, longitude))
                XCTAssertTrue(sun.elevation.isFinite)
                XCTAssertTrue(sun.azimuth.isFinite)
                XCTAssertTrue((0..<360).contains(sun.azimuth))
            }
        }
        let east = calculator.position(
            at: date("2024-03-20T12:00:00Z"), coordinates: try coordinates(30, 180))
        let west = calculator.position(
            at: date("2024-03-20T12:00:00Z"), coordinates: try coordinates(30, -180))
        XCTAssertEqual(east.elevation, west.elevation, accuracy: 1e-10)
        XCTAssertEqual(east.azimuth, west.azimuth, accuracy: 1e-10)
    }

    func testPolicyValidationAlsoAppliesToDecoding() throws {
        XCTAssertEqual(try SolarPolicy(), .default)
        XCTAssertThrowsError(try SolarPolicy(sunsetEndElevation: .nan))
        XCTAssertThrowsError(try SolarPolicy(sunsetEndElevation: SolarCalculator.sunriseElevation))
        XCTAssertThrowsError(try SolarPolicy(sunsetEndElevation: -0.5))
        XCTAssertThrowsError(try SolarPolicy(sunsetEndElevation: -18))
        XCTAssertThrowsError(try SolarPolicy(twilightEndElevation: -6))
        XCTAssertThrowsError(try SolarPolicy(twilightEndElevation: 0))
        XCTAssertThrowsError(try SolarPolicy(twilightEndElevation: -.infinity))
        let invalid = Data(#"{"sunsetEndElevation":-6,"twilightEndElevation":-1}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(SolarPolicy.self, from: invalid))
        XCTAssertEqual(
            try JSONDecoder().decode(SolarPolicy.self, from: JSONEncoder().encode(SolarPolicy.default)),
            .default)
    }
}
