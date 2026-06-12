import CoreAudio

/// Where the Mac's default audio output is going — used to decide whether
/// acoustic echo is even possible. Speakers (built-in, HDMI/DisplayPort
/// displays) can feed the mic; headphones can't, so echo cancellation can
/// be skipped along with its gain/fidelity costs.
public enum OutputRoute {
    /// 'hdpn' — the built-in device's data source when the headphone jack
    /// is in use (IOKit's kIOAudioOutputPortSubTypeHeadphones).
    private static let headphonesDataSource: UInt32 = 0x6864_706E

    public static func defaultOutputIsLikelySpeakers() -> Bool {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID
        ) == noErr, deviceID != kAudioObjectUnknown else { return false }

        var transport = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyTransportType
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport) == noErr
        else { return false }

        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            // Built-in covers both the internal speakers and the headphone
            // jack — the data source says which is live. If unreadable,
            // assume speakers (the common case).
            var source = UInt32(0)
            size = UInt32(MemoryLayout<UInt32>.size)
            address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDataSource,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &source) == noErr
            else { return true }
            return source != headphonesDataSource
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            // Display audio = speakers in the room.
            return true
        default:
            // Bluetooth/USB/AirPlay outputs are overwhelmingly headsets; a
            // Bluetooth *speaker* still gets the NLMS fallback canceller,
            // so misclassifying it here degrades gracefully.
            return false
        }
    }
}
