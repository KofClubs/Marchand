import Darwin
import Foundation

/// First-install check for Macs that do not yet have a Marchand executable.
@main
struct AssetCheck {
    static func main() {
        let inventory = try? GoldenGateInventory(wallpaperRoot: GoldenGateInventory.systemRoot)
        if CommandLine.arguments.dropFirst().first == "assets" {
            print(inventory?.report ?? "Marchand could not read the local wallpaper catalog.")
        }
        exit(inventory?.isComplete == true ? 0 : 3)
    }
}
