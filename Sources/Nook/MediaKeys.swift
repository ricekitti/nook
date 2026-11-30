import AppKit
import CoreAudio
import AudioToolbox

/// Takes over the hardware volume / mute / brightness keys: applies the change itself and
/// swallows the key so macOS never shows its own overlay. Needs Accessibility permission.
///
/// The event tap runs on its own thread with its own run loop. If it lived on the main thread,
/// any moment the UI is busy could make macOS time the tap out; a key press would then reach
/// macOS while its release was swallowed, and macOS would keep repeating the key ("stuck").
@MainActor
final class MediaKeys {
    static var shared: MediaKeys?
    var enabledSound: () -> Bool = { true } { didSet { refreshFlags() } }
    var enabledDisplay: () -> Bool = { true } { didSet { refreshFlags() } }
    var onSound: (() -> Void)?
    var onDisplay: ((Float) -> Void)?
    private var retry: Timer?
    private var flagTimer: Timer?

    var isActive: Bool { KeyTap.running }

    func start() {
        MediaKeys.shared = self
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        nookLog("accessibility trusted=\(trusted)")
        refreshFlags()
        // keep the tap thread's copy of the on/off switches current
        flagTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFlags() }
        }
        KeyTap.onSound = { DispatchQueue.main.async { MainActor.assumeIsolated { MediaKeys.shared?.onSound?() } } }
        KeyTap.onDisplay = { v in DispatchQueue.main.async { MainActor.assumeIsolated { MediaKeys.shared?.onDisplay?(v) } } }
        if trusted { KeyTap.start() } else {
            retry = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { t in
                if AXIsProcessTrusted() { t.invalidate(); KeyTap.start() }
            }
        }
    }

    private func refreshFlags() {
        KeyTap.soundOn.store(enabledSound())
        KeyTap.displayOn.store(enabledDisplay())
    }
}

/// A tiny thread-safe Bool.
final class AtomicBool: @unchecked Sendable {
    private var v: Bool
    private let lock = NSLock()
    init(_ v: Bool) { self.v = v }
    func load() -> Bool { lock.lock(); defer { lock.unlock() }; return v }
    func store(_ n: Bool) { lock.lock(); v = n; lock.unlock() }
}

/// The event tap itself, entirely off the main thread.
enum KeyTap {
    nonisolated(unsafe) static var port: CFMachPort?
    nonisolated(unsafe) static var onSound: (@Sendable () -> Void)?
    nonisolated(unsafe) static var onDisplay: (@Sendable (Float) -> Void)?
    static let soundOn = AtomicBool(true)
    static let displayOn = AtomicBool(true)
    nonisolated(unsafe) private static var swallowedDown = Set<Int>()   // keys whose press we kept from macOS
    private static let lock = NSLock()
    static var running: Bool { port != nil }

    // NX_KEYTYPE_* constants
    private static let soundUp = 0, soundDown = 1, brightUp = 2, brightDown = 3, mute = 7

    static func start() {
        guard port == nil else { return }
        let t = Thread {
            let mask = CGEventMask(1 << 14)   // NSEvent.EventType.systemDefined
            let cb: CGEventTapCallBack = { _, type, event, _ in
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    // switch straight back on, and forget half-finished presses so nothing sticks
                    if let p = KeyTap.port { CGEvent.tapEnable(tap: p, enable: true) }
                    KeyTap.lock.lock(); KeyTap.swallowedDown.removeAll(); KeyTap.lock.unlock()
                    nookLog("key tap was disabled by macOS (\(type.rawValue)); re-enabled")
                    return Unmanaged.passUnretained(event)
                }
                return KeyTap.handle(event) ? nil : Unmanaged.passUnretained(event)
            }
            guard let p = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                            eventsOfInterest: mask, callback: cb, userInfo: nil) else {
                nookLog("tapCreate FAILED"); return
            }
            KeyTap.port = p
            let src = CFMachPortCreateRunLoopSource(nil, p, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: p, enable: true)
            nookLog("tap installed (own thread)")
            CFRunLoopRun()
        }
        t.name = "Nook key tap"
        t.qualityOfService = .userInteractive
        t.start()
    }

    /// Returns true when the event should be kept from macOS.
    static func handle(_ cg: CGEvent) -> Bool {
        guard let e = NSEvent(cgEvent: cg), e.type == .systemDefined, e.subtype.rawValue == 8 else { return false }
        let code = Int((e.data1 & 0xFFFF0000) >> 16)
        let flags = e.data1 & 0xFFFF
        let state = (flags & 0xFF00) >> 8          // 0xA = press (also auto-repeat), 0xB = release
        let isDown = state == 0xA
        let isUp = state == 0xB

        let isSound = code == soundUp || code == soundDown || code == mute
        let isBright = code == brightUp || code == brightDown
        guard isSound || isBright else { return false }

        if isUp {
            // a release goes wherever its press went, so macOS never sees half a key press
            lock.lock(); let ours = swallowedDown.remove(code) != nil; lock.unlock()
            return ours
        }
        guard isDown else { return false }
        guard (isSound && soundOn.load()) || (isBright && displayOn.load()) else { return false }

        let fine = e.modifierFlags.contains(.option) && e.modifierFlags.contains(.shift)
        let step: Float = fine ? 1.0 / 64 : 1.0 / 16
        if isSound {
            if code == mute { Audio.toggleMute() }
            else { Audio.setVolume(Audio.volume() + (code == soundUp ? step : -step)) }
            onSound?()
        } else {
            guard let cur = Brightness.get() else { return false }   // can't control it: let macOS handle it
            let v = max(0, min(1, cur + (code == brightUp ? step : -step)))
            Brightness.set(v)
            onDisplay?(v)
        }
        lock.lock(); swallowedDown.insert(code); lock.unlock()
        return true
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
