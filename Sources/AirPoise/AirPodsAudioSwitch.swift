import AVFoundation
import CoreAudio
import Foundation

@MainActor
final class AirPodsAudioSwitch {
    private var player: AVAudioPlayer?
    private let system = AudioObjectID(kAudioObjectSystemObject)

    func useAirPodsOnMac() async -> String {
        let output = selectAirPods()
        guard playChime() else { return "Could not play the AirPods chime." }
        if output != nil { return "AirPods are the Mac’s audio output." }

        // Playback can prompt macOS to switch a nearby pair from another device.
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return "" }
            if selectAirPods() != nil {
                _ = playChime()
                return "AirPods are the Mac’s audio output."
            }
        }
        return "Chime played. If needed, choose AirPods in the Mac’s Bluetooth menu."
    }

    private func playChime() -> Bool {
        let sound = URL(fileURLWithPath: "/System/Library/Sounds/Tink.aiff")
        guard let chime = try? AVAudioPlayer(contentsOf: sound) else { return false }
        chime.volume = 0.35
        player?.stop()
        player = chime
        return chime.play()
    }

    private func selectAirPods() -> AudioDeviceID? {
        var outputAddress = address(kAudioHardwarePropertyDefaultOutputDevice)
        if let current = scalar(system, outputAddress, initial: AudioDeviceID(kAudioObjectUnknown)),
           current != kAudioObjectUnknown, isAirPodsOutput(current) {
            return current
        }

        var devicesAddress = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &devicesAddress, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioDeviceID>.size else { return nil }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        let read = devices.withUnsafeMutableBufferPointer { data in
            guard let baseAddress = data.baseAddress else { return OSStatus(kAudioHardwareBadPropertySizeError) }
            return AudioObjectGetPropertyData(system, &devicesAddress, 0, nil, &size, baseAddress)
        }
        guard read == noErr else { return nil }
        // Keep the current route if there is no unambiguous AirPods output.
        let candidates = devices.filter(isAirPodsOutput)
        guard candidates.count == 1, var selected = candidates.first else { return nil }
        let written = AudioObjectSetPropertyData(system, &outputAddress, 0, nil,
                                                 UInt32(MemoryLayout<AudioDeviceID>.size), &selected)
        guard written == noErr,
              scalar(system, outputAddress, initial: AudioDeviceID(kAudioObjectUnknown)) == selected else {
            return nil
        }
        return selected
    }

    private func isAirPodsOutput(_ device: AudioDeviceID) -> Bool {
        let transport = scalar(device, address(kAudioDevicePropertyTransportType), initial: UInt32(0))
        guard transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
              scalar(device, address(kAudioDevicePropertyDeviceIsAlive), initial: UInt32(0)) == 1 else {
            return false
        }
        var streams = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &size) == noErr, size > 0 else {
            return false
        }
        return [kAudioObjectPropertyName, kAudioObjectPropertyModelName, kAudioDevicePropertyModelUID].contains {
            string(device, address($0))?.localizedCaseInsensitiveContains("AirPods") == true
        }
    }

    private func address(_ selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func scalar<T>(_ object: AudioObjectID, _ property: AudioObjectPropertyAddress, initial: T) -> T? {
        var property = property
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let read = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &property, 0, nil, &size, $0)
        }
        return read == noErr && size == MemoryLayout<T>.size ? value : nil
    }

    private func string(_ object: AudioObjectID, _ property: AudioObjectPropertyAddress) -> String? {
        scalar(object, property, initial: Optional<Unmanaged<CFString>>.none)?.map {
            $0.takeRetainedValue() as String
        }
    }
}
