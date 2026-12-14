import Foundation

public enum WallpaperError: Error, LocalizedError {
    case unsupportedSchema(String)
    case invalidAssetID
    case externalChange
    case invalidBackup
    case unsafePath(String)
    case verificationFailed
    case reloadFailed(Int32)
    case systemCall(String, Int32)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let path):
            return "Marchand could not read the wallpaper settings at \(path). No changes were made."
        case .invalidAssetID: return "The aerial asset identifier must be a UUID."
        case .externalChange:
            return "Marchand skipped the update because the wallpaper settings changed elsewhere."
        case .invalidBackup: return "The wallpaper backup is invalid or belongs to another store."
        case .unsafePath(let path):
            return "Marchand requires a regular file you own at \(path). It cannot use a symbolic link."
        case .verificationFailed:
            return "Marchand could not verify the saved wallpaper settings. The backup is intact."
        case .reloadFailed(let status):
            return "Marchand saved the settings but could not reload WallpaperAgent (exit status \(status))."
        case .systemCall(let operation, let code):
            return "Marchand could not access the wallpaper settings (\(operation), errno \(code))."
        }
    }
}

/// Reads and updates the private property list format that WallpaperAgent uses on macOS.
public enum WallpaperTransform {
    static let aerialProvider = "com.apple.wallpaper.choice.aerials"
    typealias Dictionary = [String: Any]

    /// Uses the same aerial for the wallpaper and screen saver across displays and Spaces.
    /// Preserves unknown fields and rejects unsupported layouts.
    public static func selectingAsset(in data: Data, assetID: String, at date: Date) throws -> Data {
        guard UUID(uuidString: assetID) != nil else { throw WallpaperError.invalidAssetID }
        var root = try dictionary(in: data, path: "Index.plist")
        let before = root
        try visitScopes(&root) { scope, records in
            // Link separate settings using the Desktop record. Keep both original records.
            var template = records.first ?? Record()
            try template.select(assetID, at: date, wasLinked: scope["Type"] as? String == "linked")
            scope["Type"] = "linked"
            scope["Linked"] = template.fields
        }
        if NSDictionary(dictionary: root).isEqual(to: before) { return data }
        return try encode(root)
    }

    /// Returns the unique IDs of active aerials, ignoring other wallpaper providers.
    public static func selectedAssetIDs(in data: Data) throws -> [String] {
        var root = try dictionary(in: data, path: "Index.plist")
        var result = Set<String>()
        try visitScopes(&root) { _, records in
            result.formUnion(records.compactMap(\.assetID))
        }
        return result.sorted()
    }

    /// Ignores only the usage timestamps that WallpaperAgent updates automatically.
    static func equivalentIgnoringUsageDates(_ lhs: Data, _ rhs: Data) throws -> Bool {
        func normalized(_ data: Data) throws -> Dictionary {
            var root = try dictionary(in: data, path: "Index.plist")
            try visitScopes(&root) { scope, _ in
                for key in ["Linked", "Desktop", "Idle"] {
                    if var record = scope[key] as? Dictionary {
                        record.removeValue(forKey: "LastUse")
                        record.removeValue(forKey: "LastSet")
                        scope[key] = record
                    }
                }
            }
            return root
        }
        return NSDictionary(dictionary: try normalized(lhs)).isEqual(to: try normalized(rhs))
    }

    /// Retains the original dictionaries to preserve unknown fields and unchanged embedded plists.
    private struct Record {
        var fields: Dictionary = [:]
        private var content: Dictionary = [:]
        private var choice: Dictionary = [:]
        private var configuration: Dictionary = [:]
        private var options: (root: Dictionary, values: Dictionary)?

        var assetID: String? { configuration["assetID"] as? String }

        // Inherited settings have no local record to use as a template.
        init() {}

        init(_ object: Any?, path: String) throws {
            guard let fields = object as? Dictionary,
                let content = fields["Content"] as? Dictionary,
                let choices = content["Choices"] as? [Dictionary], choices.count == 1,
                let choice = choices.first,
                let provider = choice["Provider"] as? String,
                let data = choice["Configuration"] as? Data,
                choice["Files"] is [Any]
            else {
                throw WallpaperError.unsupportedSchema(path)
            }
            self.fields = fields
            self.content = content
            self.choice = choice
            if provider == aerialProvider {
                configuration = try dictionary(in: data, path: path + ".Configuration")
                guard let assetID, !assetID.isEmpty else {
                    throw WallpaperError.unsupportedSchema(path + ".assetID")
                }
            }
            if let encoded = content["EncodedOptionValues"] {
                if let data = encoded as? Data {
                    let root = try dictionary(in: data, path: path + ".EncodedOptionValues")
                    guard let values = root["values"] as? Dictionary else {
                        throw WallpaperError.unsupportedSchema(path + ".EncodedOptionValues.values")
                    }
                    options = (root, values)
                } else if encoded as? String != "$null" {
                    throw WallpaperError.unsupportedSchema(path + ".EncodedOptionValues")
                }
            }
        }

        mutating func select(_ id: String, at date: Date, wasLinked: Bool) throws {
            if assetID != id {
                configuration["assetID"] = id
                choice["Configuration"] = try encode(configuration)
            }
            choice["Provider"] = aerialProvider
            choice["Files"] = [Any]()
            content["Choices"] = [choice]
            content["Shuffle"] = "$null"
            if var options {
                let count = options.values.count
                options.values.removeValue(forKey: "aerialVariant")
                options.values.removeValue(forKey: "aerialShuffleFrequency")
                if options.values.count != count {
                    options.root["values"] = options.values
                    content["EncodedOptionValues"] = try encode(options.root)
                }
            }
            let previous = fields
            fields["Content"] = content
            if !wasLinked || !NSDictionary(dictionary: fields).isEqual(to: previous) {
                fields["LastSet"] = date
                fields["LastUse"] = date
            }
        }
    }

    private static func activeRecords(in scope: Dictionary, path: String) throws -> [Record] {
        if scope.isEmpty { return [] }
        guard let type = scope["Type"] as? String else {
            throw WallpaperError.unsupportedSchema(path + ".Type")
        }
        let keys: [String]
        switch type {
        case "linked": keys = ["Linked"]
        case "individual": keys = ["Desktop", "Idle"]
        case "desktop": keys = ["Desktop"]
        case "idle": keys = ["Idle"]
        default: throw WallpaperError.unsupportedSchema(path + ".Type=" + type)
        }
        return try keys.map { try Record(scope[$0], path: path + "." + $0) }
    }

    private static func visitScopes(
        _ root: inout Dictionary,
        body: (inout Dictionary, [Record]) throws -> Void
    ) throws {
        func visit(_ scope: inout Dictionary, _ path: String) throws {
            // Validate both records even when only Desktop supplies the template.
            let records = try activeRecords(in: scope, path: path)
            try body(&scope, records)
        }

        for key in ["AllSpacesAndDisplays", "SystemDefault"] {
            guard var scope = root[key] as? Dictionary else { throw WallpaperError.unsupportedSchema(key) }
            try visit(&scope, key)
            root[key] = scope
        }
        guard var displays = root["Displays"] as? Dictionary,
            var spaces = root["Spaces"] as? Dictionary
        else {
            throw WallpaperError.unsupportedSchema("Displays/Spaces")
        }
        try visitMap(&displays, path: "Displays", body: visit)
        for id in spaces.keys.sorted() {
            let path = "Spaces." + id
            guard var space = spaces[id] as? Dictionary else { throw WallpaperError.unsupportedSchema(path) }
            if space["Type"] != nil || space.isEmpty {
                try visit(&space, path)
            } else {
                // A Space can have a default and separate settings for each display.
                guard var fallback = space["Default"] as? Dictionary,
                    var overrides = space["Displays"] as? Dictionary
                else {
                    throw WallpaperError.unsupportedSchema(path + ".Default/Displays")
                }
                try visit(&fallback, path + ".Default")
                try visitMap(&overrides, path: path + ".Displays", body: visit)
                space["Default"] = fallback
                space["Displays"] = overrides
            }
            spaces[id] = space
        }
        root["Displays"] = displays
        root["Spaces"] = spaces
    }

    private static func visitMap(
        _ map: inout Dictionary, path: String,
        body: (inout Dictionary, String) throws -> Void
    ) throws {
        for id in map.keys.sorted() {
            guard var scope = map[id] as? Dictionary else {
                throw WallpaperError.unsupportedSchema(path + "." + id)
            }
            try body(&scope, path + "." + id)
            map[id] = scope
        }
    }

    static func dictionary(in data: Data, path: String) throws -> Dictionary {
        do {
            guard
                let result = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                    as? Dictionary
            else { throw WallpaperError.unsupportedSchema(path) }
            return result
        } catch { throw WallpaperError.unsupportedSchema(path) }
    }

    static func encode(_ dictionary: Dictionary) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)
    }
}
