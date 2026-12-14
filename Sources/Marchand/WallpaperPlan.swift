import Foundation
import SolarCore
import WallpaperCore

/// A plan exists only when the exact video for every phase is available.
struct WallpaperPlan {
    let phase: SolarPhase
    let asset: AerialAsset
    let nextTransition: Date?

    init?(catalog: AerialCatalog, coordinates: Coordinates, at date: Date, policy: SolarPolicy) {
        let calculator = SolarCalculator()
        let current = calculator.phase(at: date, coordinates: coordinates, policy: policy)
        guard let selected = catalog.asset(for: current) else { return nil }
        phase = current
        asset = selected
        nextTransition =
            calculator.nextTransition(after: date, coordinates: coordinates, policy: policy)?.date
    }
}
