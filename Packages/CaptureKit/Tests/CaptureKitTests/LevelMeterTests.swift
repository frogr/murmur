import Foundation
import Testing
@testable import CaptureKit

@Suite("LevelMeter")
struct LevelMeterTests {
    @Test func rmsOfEmptyIsZero() {
        #expect(LevelMeter.rms([]) == 0)
    }

    @Test func rmsOfSilenceIsZero() {
        #expect(LevelMeter.rms([Float](repeating: 0, count: 1024)) == 0)
    }

    @Test func rmsOfConstantSignalEqualsItsMagnitude() {
        let rms = LevelMeter.rms([Float](repeating: 0.5, count: 1024))
        #expect(abs(rms - 0.5) < 0.0001)
    }

    @Test func rmsOfFullScaleSineIsAboutPointSevenOne() {
        let samples = (0..<16_000).map { Float(sin(2 * Double.pi * 440 * Double($0) / 16_000)) }
        let rms = LevelMeter.rms(samples)
        #expect(abs(rms - 0.7071) < 0.01)
    }

    @Test func rmsIsSignInsensitive() {
        #expect(LevelMeter.rms([-0.5, -0.5]) == LevelMeter.rms([0.5, 0.5]))
    }

    @Test func normalizedLevelOfSilenceIsZero() {
        #expect(LevelMeter.normalizedLevel(rms: 0) == 0)
    }

    @Test func normalizedLevelOfFullScaleIsOne() {
        #expect(abs(LevelMeter.normalizedLevel(rms: 1.0) - 1.0) < 0.0001)
    }

    @Test func normalizedLevelClampsAboveFullScale() {
        #expect(LevelMeter.normalizedLevel(rms: 2.0) == 1.0)
    }

    @Test func normalizedLevelClampsBelowFloor() {
        // -80 dB is below the -50 dB floor.
        #expect(LevelMeter.normalizedLevel(rms: 0.0001) == 0)
    }

    @Test func normalizedLevelIsMonotonic() {
        let quiet = LevelMeter.normalizedLevel(rms: 0.01)
        let medium = LevelMeter.normalizedLevel(rms: 0.1)
        let loud = LevelMeter.normalizedLevel(rms: 0.8)
        #expect(quiet < medium)
        #expect(medium < loud)
    }

    @Test func normalizedLevelMidpointMatchesDBMath() {
        // -25 dB with a -50 dB floor should land exactly at 0.5.
        let rms = pow(10, Float(-25) / 20)
        #expect(abs(LevelMeter.normalizedLevel(rms: rms) - 0.5) < 0.0001)
    }
}
