import Foundation

/// A typed key into `SettingsStore`. Declare keys as static constants near the
/// feature that owns them, e.g.
/// `extension SettingKey { static let saveTranscripts = SettingKey<Bool>("saveTranscripts", default: true) }`
public struct SettingKey<Value: Codable>: Sendable where Value: Sendable {
    public let name: String
    public let defaultValue: Value

    public init(_ name: String, default defaultValue: Value) {
        self.name = name
        self.defaultValue = defaultValue
    }
}

/// UserDefaults-backed settings store shared by all packages. Values are
/// JSON-encoded so any Codable type works, and stores are injectable for tests.
public final class SettingsStore: @unchecked Sendable {
    public static let shared = SettingsStore()

    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "com.murmur.settings")

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func get<Value>(_ key: SettingKey<Value>) -> Value {
        queue.sync {
            guard let data = defaults.data(forKey: key.name),
                  let value = try? JSONDecoder().decode(Value.self, from: data)
            else { return key.defaultValue }
            return value
        }
    }

    public func set<Value>(_ key: SettingKey<Value>, to value: Value) {
        queue.sync {
            guard let data = try? JSONEncoder().encode(value) else { return }
            defaults.set(data, forKey: key.name)
        }
    }

    public func reset<Value>(_ key: SettingKey<Value>) {
        queue.sync { defaults.removeObject(forKey: key.name) }
    }
}
