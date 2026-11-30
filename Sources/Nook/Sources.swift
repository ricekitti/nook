import AppKit
import CoreAudio
import AudioToolbox
import IOKit.ps

// MARK: - Now Playing (Spotify / Apple Music via AppleScript; never launches them)

struct Track: Equatable {
    var app: String          // "Spotify" or "Music"
    var title: String
    var artist: String
    var album: String
    var position: Double
    var duration: Double
    var playing: Bool
    var artURL: String
    var shuffle = false
    var repeatMode = "off"   // off / all / one
    var favorited = false
    var format = ""          // e.g. "AAC · 256 kbps"
    var url = ""             // share link when the app provides one
}

@MainActor
final class MediaSource {
    var onChange: ((Track?, NSImage?) -> Void)?
    private var timer: Timer?
    private var lastKey = ""
    private var art: NSImage?

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        poll()
    }

    private func running(_ id: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == id }
    }

    private func run(_ src: String) -> NSAppleEventDescriptor? {
        var err: NSDictionary?
        return NSAppleScript(source: src)?.executeAndReturnError(&err)
    }

    private func query(_ app: String, id: String) -> Track? {
        guard running(id), Prefs.shared.mediaSources.contains(app) else { return nil }
        let sep = "\u{1F}"
        let extra: String
        if app == "Spotify" {
            extra = """
              set ex to ""
              try
                set ex to ex & (shuffling as text)
              end try
              set ex to ex & "\(sep)"
              try
                if repeating then
                  set ex to ex & "all"
                else
                  set ex to ex & "off"
                end if
              end try
              set ex to ex & "\(sep)false\(sep)\(sep)"
              try
                set ex to ex & (spotify url of current track)
              end try
            """
        } else {
            extra = """
              set ex to ""
              try
                set ex to ex & (shuffle enabled as text)
              end try
              set ex to ex & "\(sep)"
              try
                set ex to ex & (song repeat as text)
              end try
              set ex to ex & "\(sep)"
              try
                set ex to ex & (favorited of current track as text)
              on error
                try
                  set ex to ex & (loved of current track as text)
                end try
              end try
              set ex to ex & "\(sep)"
              try
                set ex to ex & (kind of current track) & "|" & (bit rate of current track as text) & "|" & (sample rate of current track as text)
              end try
              set ex to ex & "\(sep)"
            """
        }
        let artExpr = app == "Spotify" ? "artwork url of current track" : "\"\""
        let durExpr = app == "Spotify" ? "(duration of current track) / 1000" : "duration of current track"
        let src = """
        tell application id "\(id)"
          if player state is stopped then return "stopped"
          set s to (player state as text)
        \(extra)
          return s & "\(sep)" & (name of current track) & "\(sep)" & (artist of current track) & "\(sep)" & (album of current track) & "\(sep)" & (player position as text) & "\(sep)" & (\(durExpr) as text) & "\(sep)" & \(artExpr) & "\(sep)" & ex
        end tell
        """
        guard let out = run(src)?.stringValue, out != "stopped" else { return nil }
        let f = out.components(separatedBy: sep)
        guard f.count >= 7 else { return nil }
        let num: (String) -> Double = { Double($0.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        var t = Track(app: app, title: f[1], artist: f[2], album: f[3],
                      position: num(f[4]), duration: num(f[5]),
                      playing: f[0] == "playing", artURL: f[6])
        if f.count >= 12 {
            t.shuffle = f[7] == "true"
            t.repeatMode = f[8] == "all" ? "all" : f[8] == "one" ? "one" : "off"
            t.favorited = f[9] == "true"
            t.format = Self.format(f[10])
            t.url = f[11]
        }
        return t
    }

    /// "Apple Music AAC audio file|256|44100" -> "AAC · 256 kbps"; lossless -> "Lossless · 24/96"
    static func format(_ raw: String) -> String {
        let p = raw.components(separatedBy: "|")
        guard p.count == 3 else { return "" }
        let kind = p[0].lowercased(), kbps = Int(p[1]) ?? 0, hz = Int(p[2]) ?? 0
        if kind.contains("lossless") || kind.contains("alac") {
            return hz > 48000 ? "Hi-Res Lossless" : "Lossless"
        }
        let codec = kind.contains("aac") ? "AAC" : kind.contains("mpeg") || kind.contains("mp3") ? "MP3" : "Audio"
        return kbps > 0 ? "\(codec) · \(kbps) kbps" : codec
    }

    /// Controls beyond play/pause/skip.
    func toggleShuffle(_ t: Track) {
        command(t.app == "Spotify" ? "set shuffling to not shuffling" : "set shuffle enabled to not shuffle enabled", app: t.app)
    }
    func cycleRepeat(_ t: Track) {
        if t.app == "Spotify" { command("set repeating to not repeating", app: t.app); return }
        let next = t.repeatMode == "off" ? "all" : t.repeatMode == "all" ? "one" : "off"
        command("set song repeat to \(next)", app: t.app)
    }
    func toggleFavorite(_ t: Track) {
        guard t.app == "Music" else { return }
        command("set favorited of current track to \(!t.favorited)", app: t.app)
    }

    func poll() {
        let t = query("Spotify", id: "com.spotify.client").flatMap { $0.playing ? $0 : nil }
            ?? query("Music", id: "com.apple.Music").flatMap { $0.playing ? $0 : nil }
            ?? query("Spotify", id: "com.spotify.client")
            ?? query("Music", id: "com.apple.Music")
        if let t {
            let key = t.app + t.title + t.album
            if key != lastKey {
                lastKey = key
                art = nil
                loadArt(t)
            }
        } else { lastKey = ""; art = nil }
        onChange?(t, art)
    }

    private func loadArt(_ t: Track) {
        if t.app == "Spotify", let url = URL(string: t.artURL) {
            let key = lastKey
            URLSession.shared.dataTask(with: url) { data, _, _ in
                guard let data, let img = NSImage(data: data) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    if self.lastKey == key { self.art = img; self.poll() }
                } }
            }.resume()
        } else if t.app == "Music" {
            let d = run("tell application id \"com.apple.Music\" to get raw data of artwork 1 of current track")?.data
            if let d, let img = NSImage(data: d) { art = img }
        }
    }

    private var activeID: String? {
        if running("com.spotify.client") { return "com.spotify.client" }
        if running("com.apple.Music") { return "com.apple.Music" }
        return nil
    }
    func command(_ c: String, app: String?) {
        let id = app == "Music" ? "com.apple.Music" : (app == "Spotify" ? "com.spotify.client" : activeID)
        guard let id else { return }
        _ = run("tell application id \"\(id)\" to \(c)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.poll() }
    }
    func seek(to s: Double, app: String?) { command("set player position to \(s)", app: app) }
}

// MARK: - System volume (CoreAudio)

@MainActor
final class VolumeSource {
    var onChange: ((Float, Bool) -> Void)?
    private var device = AudioObjectID(0)
    private var ready = false

    private static func addr(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private var blocks: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)] = []

    func start() {
        rebind(Self.defaultDevice())
        // follow the output when it changes (headphones, AirPods, a display's speakers...)
        var da = Self.addr(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &da, DispatchQueue.main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.rebind(Self.defaultDevice()) }
        }
        // ignore the initial settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.ready = true }
    }

    private static func defaultDevice() -> AudioObjectID {
        var a = addr(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        var d = AudioObjectID(0); var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &d)
        return d
    }

    /// Show the popup now (used by the volume keys, so it appears even at 0% or 100%).
    func show() { if ready { let (v, m) = current(); last = (v, m); onChange?(v, m) } }

    func current() -> (Float, Bool) {
        var v = Float32(0); var size = UInt32(MemoryLayout<Float32>.size)
        var a = Self.addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v)
        var m = UInt32(0); size = UInt32(MemoryLayout<UInt32>.size)
        var am = Self.addr(kAudioDevicePropertyMute)
        AudioObjectGetPropertyData(device, &am, 0, nil, &size, &m)
        return (v, m != 0)
    }

    /// SF Symbol for the current output device (AirPods, headphones, speakers).
    func deviceSymbol(level v: Float, muted: Bool) -> String {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var dev = AudioObjectID(0); var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &dev)
        if dev != device { rebind(dev) }
        var na = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?; size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        AudioObjectGetPropertyData(dev, &na, 0, nil, &size, &name)
        let n = (name?.takeRetainedValue() as String? ?? "").lowercased()
        if muted || v == 0 { return "speaker.slash.fill" }
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        if n.contains("beats") || n.contains("headphone") || n.contains("buds") { return "headphones" }
        return v < 0.33 ? "speaker.wave.1.fill" : v < 0.66 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    private func rebind(_ dev: AudioObjectID) {
        guard dev != device || blocks.isEmpty else { return }
        for (sel, b) in blocks {
            var pa = Self.addr(sel)
            AudioObjectRemovePropertyListenerBlock(device, &pa, DispatchQueue.main, b)
        }
        blocks.removeAll()
        device = dev
        quietUntil = Date().addingTimeInterval(1.5)   // a new device settles its volume on its own
        last = current()
        for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
            var pa = Self.addr(sel)
            let b: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.fire() }
            }
            AudioObjectAddPropertyListenerBlock(device, &pa, DispatchQueue.main, b)
            blocks.append((sel, b))
        }
    }

    private var last: (Float, Bool)?
    private var quietUntil = Date.distantPast

    /// Only a real change in level or mute shows the popup. macOS and Bluetooth headphones
    /// re-announce the same volume when playback starts, a device wakes or the output switches.
    private func fire() {
        let (v, m) = current()
        defer { last = (v, m) }
        guard ready, Date() > quietUntil, let (lv, lm) = last else { return }
        guard abs(v - lv) > 0.004 || m != lm else { return }
        onChange?(v, m)
    }
}

// MARK: - Battery (IOKit power sources)

@MainActor
final class BatterySource {
    var onPlug: ((Int, Bool) -> Void)?
    var onLow: ((Int) -> Void)?
    var threshold: () -> Int = { 10 }
    private var warned = false
    private(set) var level = 100
    private(set) var charging = false
    private var onAC: Bool?
    private var timer: Timer?

    func start() {
        read()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
    }

    private func read() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            level = max > 0 ? cur * 100 / max : cur
            charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let ac = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            if let prev = onAC, prev != ac { onPlug?(level, ac) }
            if !ac, level <= threshold() { if !warned { warned = true; onLow?(level) } } else { warned = false }
            onAC = ac
        }
    }
}

// MARK: - Display brightness (DisplayServices, polled)

@MainActor
final class BrightnessSource {
    var onChange: ((Float) -> Void)?
    private typealias GetFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private var get: GetFn?
    private var last: Float?
    private var timer: Timer?

    func start() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let sym = dlsym(h, "DisplayServicesGetBrightness") else { return }
        get = unsafeBitCast(sym, to: GetFn.self)
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func current() -> Float? {
        guard let get else { return nil }
        var v: Float = 0
        return get(CGMainDisplayID(), &v) == 0 ? v : nil
    }

    /// Slowly follow gradual changes so they never add up to a jump.
    private var settle = 0
    private func drift(_ v: Float) {
        settle += 1
        if settle >= 12 { settle = 0; last = v }   // re-baseline about once a second
    }

    private func poll() {
        guard let v = current() else { return }
        // a key press jumps ~1/16 at once; auto-brightness drifts in tiny steps
        if let l = last, abs(l - v) > 0.03 { onChange?(v); last = v }
        else if last == nil || abs((last ?? v) - v) > 0.15 { last = v }
        drift(v)
    }
}
