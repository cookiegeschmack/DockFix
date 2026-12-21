// DockFix – Standard-Tonausgabe und -Mikrofon (CoreAudio).
//
// Profile können eine Tonausgabe und ein Mikrofon festlegen. Ohne Angabe („unverändert“) fasst DockFix
// den Ton nicht an. Geräte erkennt DockFix an ihrer UID, die nach dem Neu-Einstecken gleich bleibt.

import CoreAudio
import Foundation

struct AudioDevice {
    var id: AudioDeviceID
    var uid: String
    var name: String
    var hasOutput: Bool
    var hasInput: Bool
}

/// Im Profil gespeichertes Gerät (Name nur zur Anzeige, falls es gerade fehlt).
struct AudioChoice: Codable, Equatable {
    var uid: String
    var name: String
}

private func address(_ selector: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

private func stringProperty(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var addr = address(selector)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
    return v.takeRetainedValue() as String
}

private func hasStreams(_ id: AudioObjectID, input: Bool) -> Bool {
    var addr = address(kAudioDevicePropertyStreams, input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput)
    var size: UInt32 = 0
    return AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr && size > 0
}

func audioDevices() -> [AudioDevice] {
    var addr = address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
    return ids.compactMap { id in
        guard let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) else { return nil }
        let name = stringProperty(id, kAudioObjectPropertyName) ?? uid
        return AudioDevice(id: id, uid: uid, name: name,
                           hasOutput: hasStreams(id, input: false), hasInput: hasStreams(id, input: true))
    }
}

private func defaultSelector(input: Bool) -> AudioObjectPropertySelector {
    input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
}

/// UID des aktuellen Standardgeräts.
func defaultAudioUID(input: Bool) -> String? {
    var addr = address(defaultSelector(input: input))
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
        id != 0
    else { return nil }
    return stringProperty(id, kAudioDevicePropertyDeviceUID)
}

/// Standardgerät setzen. Gibt true zurück, wenn es geklappt hat (false auch, wenn das Gerät fehlt).
@discardableResult
func setDefaultAudio(uid: String, input: Bool) -> Bool {
    guard var device = audioDevices().first(where: { $0.uid == uid && (input ? $0.hasInput : $0.hasOutput) })?.id
    else { return false }
    let system = AudioObjectID(kAudioObjectSystemObject)
    let size = UInt32(MemoryLayout<AudioDeviceID>.size)
    var addr = address(defaultSelector(input: input))
    guard AudioObjectSetPropertyData(system, &addr, 0, nil, size, &device) == noErr else { return false }
    if !input {
        // Hinweistöne folgen sonst weiter dem alten Gerät.
        var sys = address(kAudioHardwarePropertyDefaultSystemOutputDevice)
        _ = AudioObjectSetPropertyData(system, &sys, 0, nil, size, &device)
    }
    return true
}

/// Ton aus einem Profil einstellen. Gibt true zurück, wenn sich etwas geändert hat.
@discardableResult
func applyProfileAudio(_ profile: Profile) -> Bool {
    var changed = false
    for (choice, input) in [(profile.audioOutput, false), (profile.audioInput, true)] {
        guard let choice, defaultAudioUID(input: input) != choice.uid else { continue }
        let what = input ? "Mikrofon" : "Tonausgabe"
        if setDefaultAudio(uid: choice.uid, input: input) {
            log("Profil „\(profile.name)“: \(what) → \(choice.name)")
            changed = true
        }
        // Fehlt das Gerät gerade, still weitermachen – beim nächsten Einstecken klappt es.
    }
    return changed
}

/// Geräteliste für die Oberfläche.
func audioStates() -> [String: Any] {
    let devices = audioDevices()
    let entry = { (d: AudioDevice) -> [String: Any] in ["uid": d.uid, "name": d.name] }
    return [
        "outputs": devices.filter(\.hasOutput).map(entry),
        "inputs": devices.filter(\.hasInput).map(entry),
        "output": defaultAudioUID(input: false) as Any,
        "input": defaultAudioUID(input: true) as Any,
    ]
}
