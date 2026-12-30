import Foundation
import Speech
import AVFoundation
import Cocoa
import CoreAudio

extension SpeechManager {

    /// Reads the current mic and speech permissions and only asks macOS for the
    /// ones that are still undecided. Safe to call on every hotkey press: a
    /// granted permission is just reflected, and a denied one never re-prompts
    /// (macOS shows its dialog once; after that the switch lives in Settings).
    func checkAuthorization() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        let speech = SFSpeechRecognizer.authorizationStatus()
        NSLog("[SimpleDictation] Checking authorization (mic=%d speech=%d)", mic.rawValue, speech.rawValue)

        switch (mic, speech) {
        case (.authorized, .authorized):
            DispatchQueue.main.async { self.isAuthorized = true }
        case (.denied, _), (.restricted, _), (_, .denied), (_, .restricted):
            DispatchQueue.main.async { self.isAuthorized = false }
            notifyPermissionDeniedOnce(micDenied: mic == .denied || mic == .restricted)
        default:
            requestUndecidedPermissions()
        }
    }

    /// True while a mic/speech requestAccess callback is outstanding.
    private var authRequestInFlight = false

    private func requestUndecidedPermissions() {
        // One prompt at a time: while a request is outstanding the status is
        // still .notDetermined, so rapid hotkey presses must not stack dialogs.
        // The flag clears only in the request callbacks, not on return.
        guard !authRequestInFlight else { return }
        authRequestInFlight = true
        let askSpeech = { [weak self] in
            guard let self else { return }
            guard SFSpeechRecognizer.authorizationStatus() == .notDetermined else {
                DispatchQueue.main.async {
                    self.isAuthorized = (SFSpeechRecognizer.authorizationStatus() == .authorized)
                }
                return
            }
            SFSpeechRecognizer.requestAuthorization { status in
                self.authRequestInFlight = false
                DispatchQueue.main.async { self.isAuthorized = (status == .authorized) }
            }
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else {
            askSpeech()
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            guard let self else { return }
            guard granted else {
                self.authRequestInFlight = false
                DispatchQueue.main.async { self.isAuthorized = false }
                return
            }
            askSpeech()
        }
    }

    /// Opens the right Settings pane once per launch instead of on every press.
    private func notifyPermissionDeniedOnce(micDenied: Bool) {
        guard !SpeechManager.permissionNudgeShown else { return }
        SpeechManager.permissionNudgeShown = true
        let pane = micDenied ? "Privacy_Microphone" : "Privacy_SpeechRecognition"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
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
        // A saved pick can go stale: the device it names (e.g. AirPods Max)
        // may be disconnected, leaving selectedMicID pointing at a device
        // that no longer exists. Drop a stale selection so the restore below
        // runs instead of silently recording from nothing.
        if selectedMicID != 0 && !mics.contains(where: { $0.id == selectedMicID }) {
            slog("Mic: selected device \(selectedMicID) is gone, re-resolving")
            selectedMicID = 0
        }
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

    /// Sets the system default input device. Returns false (and logs) if the
    /// device is gone, so callers don't assume the pick took effect.
    @discardableResult
    func setInputDevice(_ deviceID: AudioDeviceID) -> Bool {
        var deviceID = deviceID
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0, nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &deviceID
        )
        if status != noErr {
            slog("Mic: setInputDevice(\(deviceID)) failed (status \(status))")
            return false
        }
        return true
    }
}
