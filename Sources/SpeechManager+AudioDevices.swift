import Foundation
import Speech
import AVFoundation
import Cocoa
import CoreAudio

extension SpeechManager {

    func checkAuthorization() {
        NSLog("[SimpleDictation] Checking authorization...")
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            NSLog("[SimpleDictation] Microphone access: %d", granted)
            guard granted else {
                DispatchQueue.main.async { self?.isAuthorized = false }
                return
            }
            SFSpeechRecognizer.requestAuthorization { status in
                NSLog("[SimpleDictation] Speech recognition status: %d", status.rawValue)
                DispatchQueue.main.async {
                    self?.isAuthorized = (status == .authorized)
                    NSLog("[SimpleDictation] isAuthorized set to: %d", self?.isAuthorized ?? false)
                }
            }
        }
    }

    func refreshMicList() {
        var propAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propAddress, 0, nil, &dataSize) == noErr else { return }

        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propAddress, 0, nil, &dataSize, &deviceIDs) == noErr else { return }

        var mics: [AudioDeviceInfo] = []
        for id in deviceIDs {
            var inputAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreamConfiguration,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var inputSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &inputAddress, 0, nil, &inputSize) == noErr else { continue }

            let bufferListPtr = UnsafeMutablePointer<AudioBufferList>.allocate(capacity: 1)
            defer { bufferListPtr.deallocate() }
            guard AudioObjectGetPropertyData(id, &inputAddress, 0, nil, &inputSize, bufferListPtr) == noErr else { continue }

            let bufferList = UnsafeMutableAudioBufferListPointer(bufferListPtr)
            let inputChannels = bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
            guard inputChannels > 0 else { continue }

            var nameAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceNameCFString,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var name: CFString = "" as CFString
            var nameSize = UInt32(MemoryLayout<CFString>.size)
            guard AudioObjectGetPropertyData(id, &nameAddress, 0, nil, &nameSize, &name) == noErr else { continue }

            mics.append(AudioDeviceInfo(id: id, name: name as String))
        }

        availableMics = mics
        if selectedMicID == 0 {
            // Restore the mic the user picked (by UID: device IDs change across
            // launches). With no saved pick, follow the system default input
            // rather than whichever device CoreAudio happens to list first.
            if let uid = UserDefaults.standard.string(forKey: Self.micUIDKey),
               let saved = mics.first(where: { Self.deviceUID($0.id) == uid }) {
                selectedMicID = saved.id
            } else if let def = Self.systemDefaultInput(), mics.contains(where: { $0.id == def }) {
                selectedMicID = def
            } else if let first = mics.first {
                selectedMicID = first.id
            }
            if let chosen = mics.first(where: { $0.id == selectedMicID }) {
                slog("Mic: \(chosen.name)")
            }
        }
    }

    func selectMic(_ deviceID: AudioDeviceID) {
        selectedMicID = deviceID
        if let uid = Self.deviceUID(deviceID) {
            UserDefaults.standard.set(uid, forKey: Self.micUIDKey)
        }
        if let chosen = availableMics.first(where: { $0.id == deviceID }) {
            slog("Mic selected: \(chosen.name)")
        }
    }

    static let micUIDKey = "selectedMicUID"

    static func deviceUID(_ id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &uid) == noErr else { return nil }
        let s = uid as String
        return s.isEmpty ? nil : s
    }

    static func systemDefaultInput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    func setInputDevice(_ deviceID: AudioDeviceID) {
        var deviceID = deviceID
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0, nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &deviceID
        )
    }
}
