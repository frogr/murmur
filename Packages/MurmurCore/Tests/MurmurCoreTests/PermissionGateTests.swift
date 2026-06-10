import Testing
@testable import MurmurCore

@Suite("PermissionGate")
struct PermissionGateTests {
    @Test func startsUngranted() {
        let gate = PermissionGate()
        #expect(!gate.allGranted)
    }

    @Test func allGrantedRequiresBoth() {
        #expect(!PermissionGate(microphoneGranted: true, accessibilityTrusted: false).allGranted)
        #expect(!PermissionGate(microphoneGranted: false, accessibilityTrusted: true).allGranted)
        #expect(PermissionGate(microphoneGranted: true, accessibilityTrusted: true).allGranted)
    }

    @Test func accessibilityGrantFiresEdgeOnce() {
        var gate = PermissionGate(microphoneGranted: true, accessibilityTrusted: false)
        let first = gate.update(microphoneGranted: true, accessibilityTrusted: true)
        #expect(first.accessibilityJustGranted)
        // Steady state: no repeat edge on subsequent identical readings.
        let second = gate.update(microphoneGranted: true, accessibilityTrusted: true)
        #expect(!second.accessibilityJustGranted)
    }

    @Test func becameAllGrantedFiresOnLastPermission() {
        var gate = PermissionGate(microphoneGranted: false, accessibilityTrusted: true)
        let t = gate.update(microphoneGranted: true, accessibilityTrusted: true)
        #expect(t.becameAllGranted)
        #expect(gate.allGranted)
    }

    @Test func becameAllGrantedDoesNotRepeat() {
        var gate = PermissionGate()
        _ = gate.update(microphoneGranted: true, accessibilityTrusted: false)
        let t = gate.update(microphoneGranted: true, accessibilityTrusted: true)
        #expect(t.becameAllGranted)
        let again = gate.update(microphoneGranted: true, accessibilityTrusted: true)
        #expect(!again.becameAllGranted)
    }

    @Test func grantingMicAndAxTogetherFiresBothEdges() {
        var gate = PermissionGate()
        let t = gate.update(microphoneGranted: true, accessibilityTrusted: true)
        #expect(t.accessibilityJustGranted)
        #expect(t.becameAllGranted)
    }

    @Test func revokingProducesNoEdgeButUpdatesState() {
        var gate = PermissionGate(microphoneGranted: true, accessibilityTrusted: true)
        let t = gate.update(microphoneGranted: true, accessibilityTrusted: false)
        #expect(!t.accessibilityJustGranted)
        #expect(!t.becameAllGranted)
        #expect(!gate.allGranted)
        // Re-granting after a revoke fires the edge again.
        let regrant = gate.update(microphoneGranted: true, accessibilityTrusted: true)
        #expect(regrant.accessibilityJustGranted)
        #expect(regrant.becameAllGranted)
    }

    @Test func micOnlyGrantDoesNotBecomeAllGranted() {
        var gate = PermissionGate()
        let t = gate.update(microphoneGranted: true, accessibilityTrusted: false)
        #expect(!t.becameAllGranted)
        #expect(!t.accessibilityJustGranted)
    }
}
