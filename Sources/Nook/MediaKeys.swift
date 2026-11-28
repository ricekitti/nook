import AppKit
import CoreAudio
import AudioToolbox

/// Intercepts the hardware volume / mute / brightness keys, applies the change itself
/// and swallows the event so macOS never shows its own on-screen display.
/// Requires Accessibility permission.
@MainActor
final class MediaKeys {
    static var shared: MediaKeys?
    var enabledSound: () -> Bool = { true }
    var enabledDisplay: () -> Bool = { true }
    var onSound: (() -> Void)?
    var onDisplay: ((Float) -> Void)?
    private var tap: CFMachPort?
    private var retry: Timer?

    // NX_KEYTYPE_* constants
    private let soundUp = 0, soundDown = 1, brightUp = 2, brightDown = 3, mute = 7

    func start() {
        MediaKeys.shared = self
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        nookLog("accessibility trusted=\(trusted)")
        if trusted { install() } else {
            // wait for the user to grant access, then install
            retry = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
                MainActor.assumeIsolated {
                    if AXIsProcessTrusted() { t.invalidate(); self?.install() }
                }
            }
        }
    }

    var isActive: Bool { tap != nil }

    private func install() {
        guard tap == nil else { return }
        let mask = CGEventMask(1 << 14) // NSEvent.EventType.systemDefined
        let cb: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                MainActor.assumeIsolated { if let t = MediaKeys.shared?.tap { CGEvent.tapEnable(tap: t, enable: true) } }
                return Unmanaged.passUnretained(event)
            }
            let swallow = MainActor.assumeIsolated { MediaKeys.shared?.handle(event) ?? false }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: cb, userInfo: nil) else { nookLog("tapCreate FAILED"); return }
        nookLog("tap installed")
        tap = t
        let src = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    private func handle(_ cg: CGEvent) -> Bool {
        guard let e = NSEvent(cgEvent: cg), e.subtype.rawValue == 8 else { return false }
        let code = Int((e.data1 & 0xFFFF0000) >> 16)
        let flags = e.data1 & 0xFFFF
        let down = ((flags & 0xFF00) >> 8) == 0xA
        let fine = e.modifierFlags.contains(.option) && e.modifierFlags.contains(.shift)
        let step: Float = fine ? 1.0 / 64 : 1.0 / 16

        switch code {
        case soundUp, soundDown, mute:
            guard enabledSound() else { return false }
            if down {
                if code == mute { Audio.toggleMute() }
                else { Audio.setVolume(Audio.volume() + (code == soundUp ? step : -step)) }
                onSound?()
            }
            return true
        case brightUp, brightDown:
            guard enabledDisplay(), let cur = Brightness.get() else { return false }
            if down {
                let v = max(0, min(1, cur + (code == brightUp ? step : -step)))
                Brightness.set(v)
                onDisplay?(v)
            }
            return true
        default:
            return false
        }
    }
}

enum Audio {
    static func device() -> AudioObjectID {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var d = AudioObjectID(0); var s = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &s, &d)
        return d
    }
    static func volume() -> Float {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var v = Float32(0); var s = UInt32(MemoryLayout<Float32>.size)
        AudioObjectGetPropertyData(device(), &a, 0, nil, &s, &v)
        return v
    }
    static func setVolume(_ v: Float) {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var x = Float32(max(0, min(1, v)))
        AudioObjectSetPropertyData(device(), &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &x)
        if x > 0, isMuted() { setMuted(false) }
    }
    static func isMuted() -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var m = UInt32(0); var s = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(device(), &a, 0, nil, &s, &m)
        return m != 0
    }
    static func setMuted(_ on: Bool) {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var m = UInt32(on ? 1 : 0)
        AudioObjectSetPropertyData(device(), &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
    }
    static func toggleMute() { setMuted(!isMuted()) }
}

enum Brightness {
    private typealias GetFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (UInt32, Float) -> Int32
    nonisolated(unsafe) private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    static func get() -> Float? {
        guard let h = handle, let s = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        var v: Float = 0
        return unsafeBitCast(s, to: GetFn.self)(CGMainDisplayID(), &v) == 0 ? v : nil
    }
    static func set(_ v: Float) {
        guard let h = handle, let s = dlsym(h, "DisplayServicesSetBrightness") else { return }
        _ = unsafeBitCast(s, to: SetFn.self)(CGMainDisplayID(), v)
    }
}

func nookLog(_ msg: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Nook.log")
    let line = "\(Date()) \(msg)\n"
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
    else { try? line.write(to: url, atomically: true, encoding: .utf8) }
}
