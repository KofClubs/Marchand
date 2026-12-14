import AppKit
import Darwin
import Foundation

// Finder stores the icon in the app folder's metadata, outside the signed contents.
guard CommandLine.arguments.count == 3 else {
    fputs("Run apply-icon APP_OR_DIRECTORY ICON.png\n", stderr)
    exit(2)
}
let application = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
let artwork = URL(fileURLWithPath: CommandLine.arguments[2]).standardizedFileURL
guard let image = NSImage(contentsOf: artwork) else {
    fputs("Could not read the icon image.\n", stderr)
    exit(1)
}
guard NSWorkspace.shared.setIcon(image, forFile: application.path, options: []) else {
    fputs("macOS could not set the Finder icon.\n", stderr)
    exit(1)
}
print("Updated Marchand's Finder icon.")
