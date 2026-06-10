import Foundation
import Testing
@testable import MurmurCore

@Suite("SettingsStore")
struct SettingsStoreTests {
    private let store: SettingsStore
    private let defaults: UserDefaults
    private static let suiteName = "com.murmur.tests.settings"

    init() {
        defaults = UserDefaults(suiteName: Self.suiteName)!
        defaults.removePersistentDomain(forName: Self.suiteName)
        store = SettingsStore(defaults: defaults)
    }

    @Test func returnsDefaultWhenUnset() {
        let key = SettingKey<Bool>("flag", default: true)
        #expect(store.get(key) == true)
    }

    @Test func roundTripsValue() {
        let key = SettingKey<String>("name", default: "")
        store.set(key, to: "hello")
        #expect(store.get(key) == "hello")
    }

    @Test func roundTripsCodableStruct() {
        struct Mode: Codable, Equatable { var label: String; var level: Int }
        let key = SettingKey<Mode>("mode", default: Mode(label: "raw", level: 0))
        store.set(key, to: Mode(label: "prose", level: 2))
        #expect(store.get(key) == Mode(label: "prose", level: 2))
    }

    @Test func resetRestoresDefault() {
        let key = SettingKey<Int>("count", default: 7)
        store.set(key, to: 42)
        store.reset(key)
        #expect(store.get(key) == 7)
    }
}
