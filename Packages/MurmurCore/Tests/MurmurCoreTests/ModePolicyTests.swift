import Foundation
import Testing
@testable import MurmurCore

@Suite("ModePolicy")
struct ModePolicyTests {
    @Test func unknownAppGetsDefault() {
        let policy = ModePolicy(defaultMode: .prose)
        #expect(policy.mode(for: "com.example.app") == .prose)
        #expect(policy.mode(for: nil) == .prose)
    }

    @Test func perAppOverrideWins() {
        var policy = ModePolicy(defaultMode: .raw)
        policy.set(.bullets, for: "com.tinyspeck.slackmacgap")
        #expect(policy.mode(for: "com.tinyspeck.slackmacgap") == .bullets)
        #expect(policy.mode(for: "com.apple.TextEdit") == .raw)
    }

    @Test func settingWithNilBundleIDChangesDefault() {
        var policy = ModePolicy(defaultMode: .raw)
        policy.set(.email, for: nil)
        #expect(policy.defaultMode == .email)
        #expect(policy.mode(for: "anything") == .email)
    }

    @Test func overrideMatchingDefaultIsDropped() {
        var policy = ModePolicy(defaultMode: .prose)
        policy.set(.bullets, for: "com.example.app")
        policy.set(.prose, for: "com.example.app")
        #expect(policy.perApp.isEmpty)
        #expect(policy.mode(for: "com.example.app") == .prose)
    }

    @Test func roundTripsThroughSettingsStore() {
        let suite = "com.murmur.tests.modepolicy"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)

        var policy = ModePolicy(defaultMode: .prose)
        policy.set(.email, for: "com.apple.mail")
        store.set(.modePolicy, to: policy)

        #expect(store.get(.modePolicy) == policy)
        #expect(store.get(.modePolicy).mode(for: "com.apple.mail") == .email)
    }
}
