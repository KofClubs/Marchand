import Foundation
import SolarCore

public struct AerialAsset: Equatable, Sendable {
    public let phase: SolarPhase
    public let id: String
    public let localURL: URL
}

/// Diagnostics can show partial inventories. Selection requires the entire set.
public struct AerialCatalog: Sendable {
    private let inventory: GoldenGateInventory
    public var isComplete: Bool { inventory.isComplete }
    public var report: String { inventory.report }

    public init(wallpaperRoot: URL) throws {
        try self.init(wallpaperRoot: wallpaperRoot, bundledManifest: GoldenGateInventory.systemManifest)
    }

    init(wallpaperRoot: URL, bundledManifest: URL) throws {
        inventory = try GoldenGateInventory(
            wallpaperRoot: wallpaperRoot, bundledManifest: bundledManifest)
    }

    public var assets: [AerialAsset] {
        inventory.assets.map { asset in
            let phase: SolarPhase =
                switch asset.shot {
                case .day: .day
                case .sunset: .sunset
                case .twilight: .twilight
                case .night: .night
                }
            return AerialAsset(phase: phase, id: asset.id, localURL: asset.localURL)
        }
    }

    public func asset(for phase: SolarPhase) -> AerialAsset? {
        guard isComplete else { return nil }
        return assets.first { $0.phase == phase }
    }
}
