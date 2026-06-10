import Foundation

/// Which formatting mode applies where: a global default plus per-app
/// overrides keyed by bundle identifier (PRD: "remember mode per frontmost
/// bundle ID"). Pure value type; persisted via SettingsStore.
public struct ModePolicy: Codable, Equatable, Sendable {
    public var defaultMode: FormattingMode
    public var perApp: [String: FormattingMode]

    public init(
        defaultMode: FormattingMode = .raw,
        perApp: [String: FormattingMode] = [:]
    ) {
        self.defaultMode = defaultMode
        self.perApp = perApp
    }

    public func mode(for bundleID: String?) -> FormattingMode {
        guard let bundleID, let override = perApp[bundleID] else {
            return defaultMode
        }
        return override
    }

    /// Remembers `mode` for `bundleID`; with nil bundle ID sets the default.
    /// An override matching the default is dropped rather than stored.
    public mutating func set(_ mode: FormattingMode, for bundleID: String?) {
        guard let bundleID else {
            defaultMode = mode
            return
        }
        if mode == defaultMode {
            perApp.removeValue(forKey: bundleID)
        } else {
            perApp[bundleID] = mode
        }
    }
}

public extension SettingKey where Value == ModePolicy {
    static let modePolicy = SettingKey<ModePolicy>("modePolicy", default: ModePolicy())
}
