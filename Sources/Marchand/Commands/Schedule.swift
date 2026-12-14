import Foundation
import SolarCore

/// A read-only solar event preview. Explicit coordinates never require location permission.
struct Schedule {
    let coordinates: Coordinates
    let timeZone: TimeZone
    let date: Date
}

extension Schedule {
    init(arguments: [String], location: LocationCache) throws {
        let supported = ["--latitude", "--longitude", "--date", "--time-zone"]
        guard arguments.count.isMultiple(of: 2) else {
            throw RuntimeError.failure("Each option requires a value.")
        }
        var options: [String: String] = [:]
        for index in stride(from: 0, to: arguments.count, by: 2) {
            let key = arguments[index]
            guard supported.contains(key), options[key] == nil else {
                throw RuntimeError.failure("The option '\(key)' is unknown or appears more than once.")
            }
            options[key] = arguments[index + 1]
        }

        if options["--latitude"] != nil || options["--longitude"] != nil {
            guard let latitude = options["--latitude"].flatMap(Double.init),
                let longitude = options["--longitude"].flatMap(Double.init),
                let point = try? Coordinates(latitude: latitude, longitude: longitude)
            else {
                throw RuntimeError.failure("Provide valid values for both --latitude and --longitude.")
            }
            coordinates = point
        } else {
            guard let fix = try location.load() else { throw RuntimeError.noLocation }
            coordinates = fix.coordinates
        }

        if let name = options["--time-zone"] {
            guard let zone = TimeZone(identifier: name) else {
                throw RuntimeError.failure("Unknown time zone '\(name)'.")
            }
            timeZone = zone
        } else {
            timeZone = .current
        }

        if let rawDate = options["--date"] {
            let day = Self.formatter(for: timeZone)
            guard let parsed = day.date(from: rawDate), day.string(from: parsed) == rawDate else {
                throw RuntimeError.failure("Enter a valid date in YYYY-MM-DD format.")
            }
            date = parsed
        } else {
            date = Date()
        }
    }

    func display(policy: SolarPolicy) {
        let formatter = Self.formatter(for: timeZone)
        let zone = timeZone == .current ? "local time" : timeZone.identifier
        print("\(formatter.string(from: date)) (\(zone))")
        let events = SolarCalculator().events(
            on: date, coordinates: coordinates, timeZone: timeZone, policy: policy)
        if events.isEmpty { print("The Sun does not cross any of the selected elevations on this date.") }
        formatter.dateFormat = timeZone == .current ? "HH:mm:ss" : "HH:mm:ss zzz"
        for event in events { print("\(formatter.string(from: event.date))  \(event.kind.label)") }
    }

    private static func formatter(for zone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }
}

extension SolarEventKind {
    fileprivate var label: String {
        switch self {
        case .sunrise: "Sunrise"
        case .sunset: "Sunset"
        case .sunsetEnd: "End of sunset phase"
        case .civilDawn: "Civil dawn"
        case .civilDusk: "Civil dusk"
        case .nauticalDawn: "Nautical dawn"
        case .nauticalDusk: "Nautical dusk"
        case .astronomicalDawn: "Astronomical dawn"
        case .astronomicalDusk: "Astronomical dusk"
        case .twilightEnd: "End of twilight phase"
        }
    }
}
