import Foundation
import CoreAudio
import AudioToolbox
import Accelerate
import AppKit

/// Live waveform from a Core Audio process tap on the music app (macOS 14.2+).
/// Needs only the "System Audio Recording" permission — not Screen Recording.
/// The tapped audio is analysed with an FFT into five frequency bands.
@MainActor
final class LiveAudio: ObservableObject {
    static let shared = LiveAudio()
    @Published private(set) var levels: [Float] = [0, 0, 0, 0, 0]
    @Published private(set) var running = false
    @Published private(set) var denied = false
    @Published private(set) var status: Permission = .unknown

    enum Permission { case unknown, granted, denied }

    private var enabled = false
    private var targetBundle: String?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let analyzer = Analyzer()
    private let queue = DispatchQueue(label: "nook.livetap", qos: .userInteractive)

    // MARK: permission (same TCC service macOS shows as "System Audio Recording Only")
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
    nonisolated(unsafe) private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private static let service = "kTCCServiceAudioCapture" as CFString

    func refreshPermission() {
        guard let h = Self.tcc, let f = dlsym(h, "TCCAccessPreflight") else { return }
        let r = unsafeBitCast(f, to: Preflight.self)(Self.service, nil)
        status = r == 0 ? .granted : r == 1 ? .denied : .unknown
        denied = status == .denied
    }

    /// Shows the system prompt "Allow Nook to record system audio?".
    func requestPermission(_ done: (@MainActor (Bool) -> Void)? = nil) {
        guard let h = Self.tcc, let f = dlsym(h, "TCCAccessRequest") else { done?(false); return }
        unsafeBitCast(f, to: Request.self)(Self.service, nil) { ok in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                LiveAudio.shared.status = ok ? .granted : .denied
                LiveAudio.shared.denied = !ok
                nookLog("audio capture permission granted=\(ok)")
                done?(ok)
            } }
        }
    }

    // MARK: lifecycle
    func setEnabled(_ on: Bool) {
        enabled = on
        if on {
            refreshPermission()
            if status == .granted { restart() }
            else { requestPermission { ok in if ok { LiveAudio.shared.restart() } } }
        } else { stop() }
    }

    /// Point the tap at the app that's currently playing (Spotify or Music).
    func follow(app: String?) {
        let id = app == "Spotify" ? "com.spotify.client" : app == "Music" ? "com.apple.Music" : nil
        guard id != targetBundle else { return }
        targetBundle = id
        if enabled && status == .granted { restart() }
    }

    func restart() {
        stop()
        guard enabled else { return }
        do { try start(); running = true; nookLog("live tap started for \(targetBundle ?? "all audio")") }
        catch { running = false; nookLog("live tap failed: \(error)") }
    }

    private func stop() {
        if let procID, aggID != kAudioObjectUnknown {
            AudioDeviceStop(aggID, procID)
            AudioDeviceDestroyIOProcID(aggID, procID)
        }
        procID = nil
        if aggID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggID); aggID = kAudioObjectUnknown }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID); tapID = kAudioObjectUnknown }
        running = false
        levels = [0, 0, 0, 0, 0]
    }

    struct TapError: Error, CustomStringConvertible { let description: String }

    private func start() throws {
        // 1. tap the music app's audio processes (helpers included); fall back to all system audio
        let procs = Self.audioProcesses(bundlePrefix: targetBundle)
        let desc: CATapDescription
        if procs.isEmpty {
            desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        } else {
            desc = CATapDescription(stereoMixdownOfProcesses: procs)
        }
        desc.uuid = UUID()
        desc.muteBehavior = .unmuted
        desc.isPrivate = true
        desc.name = "Nook Live Waveform"
        var tap = AudioObjectID(kAudioObjectUnknown)
        var err = AudioHardwareCreateProcessTap(desc, &tap)
        guard err == noErr else { throw TapError(description: "create tap \(err)") }
        tapID = tap

        // 2. a private aggregate device that carries the tap
        let outUID = try Self.defaultOutputUID()
        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Nook Tap",
            kAudioAggregateDeviceUIDKey: "nook.tap." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        var aggDev = AudioObjectID(kAudioObjectUnknown)
        err = AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggDev)
        guard err == noErr else { throw TapError(description: "create aggregate \(err)") }
        aggID = aggDev

        // 3. read buffers and analyse them off the main thread
        let analyzer = self.analyzer
        var proc: AudioDeviceIOProcID?
        err = AudioDeviceCreateIOProcIDWithBlock(&proc, aggDev, queue) { _, inData, _, _, _ in
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
            guard let buf = abl.first, let p = buf.mData else { return }
            let channels = Int(max(1, buf.mNumberChannels))
            let frames = Int(buf.mDataByteSize) / MemoryLayout<Float>.size / channels
            guard frames > 0 else { return }
            let samples = p.assumingMemoryBound(to: Float.self)
            if let out = analyzer.push(samples, frames: frames, channels: channels) {
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    LiveAudio.shared.levels = out
                    LiveAudio.shared.logSample(out)
                } }
            }
        }
        guard err == noErr, let proc else { throw TapError(description: "ioproc \(err)") }
        procID = proc
        err = AudioDeviceStart(aggDev, proc)
        guard err == noErr else { throw TapError(description: "start \(err)") }
    }

    private var logged = 0
    /// Writes a few level samples to the log so the tap can be checked.
    func logSample(_ l: [Float]) {
        guard logged < 3, l.max() ?? 0 > 0.02 else { return }
        logged += 1
        nookLog("live levels " + l.map { String(format: "%.2f", $0) }.joined(separator: " "))
    }

    // MARK: Core Audio helpers
    private static func audioProcesses(bundlePrefix: String?) -> [AudioObjectID] {
        guard let prefix = bundlePrefix else { return [] }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            var a = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var s = UInt32(MemoryLayout<CFString?>.size)
            var v: Unmanaged<CFString>?
            guard AudioObjectGetPropertyData(id, &a, 0, nil, &s, &v) == noErr, let b = v?.takeRetainedValue() as String? else { return false }
            return b.hasPrefix(prefix)
        }
    }

    private static func defaultOutputUID() throws -> String {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var dev = AudioObjectID(0); var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr else { throw TapError(description: "no output device") }
        var ua = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?; size = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(dev, &ua, 0, nil, &size, &uid) == noErr, let u = uid?.takeRetainedValue() as String? else { throw TapError(description: "no output uid") }
        return u
    }

    // MARK: FFT analysis
    /// Collects 1024 mono samples, runs an FFT and reduces it to five log-spaced bands.
    final class Analyzer: @unchecked Sendable {
        private let n = 1024
        private let log2n = vDSP_Length(10)
        private let setup: FFTSetup
        private var ring = [Float](repeating: 0, count: 1024)
        private var fill = 0
        private var window = [Float](repeating: 0, count: 1024)
        private var smooth: [Float] = [0, 0, 0, 0, 0]
        private var bandAvg: [Float] = [0.5, 0.5, 0.5, 0.5, 0.5]   // each band's recent level
        private var lastEmit = Date.distantPast
        private let sampleRate: Float = 48000
        // band edges in Hz: bass, low-mid, mid, high-mid, treble
        private let edges: [Float] = [40, 150, 400, 1200, 3500, 10000]
        // music has far less energy up high, so lift the upper bands to keep every bar lively
        private let tilt: [Float] = [0, 4, 10, 18, 26]

        init() {
            setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))!
            vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        }

        func push(_ s: UnsafePointer<Float>, frames: Int, channels: Int) -> [Float]? {
            for i in 0..<frames {
                var v: Float = 0
                for c in 0..<channels { v += s[i * channels + c] }
                ring[fill] = v / Float(channels)
                fill += 1
                if fill == n { fill = 0; analyse() }
            }
            // ~40 updates per second is plenty for the bars
            guard Date().timeIntervalSince(lastEmit) > 0.025 else { return nil }
            lastEmit = Date()
            return smooth
        }

        private func analyse() {
            var x = [Float](repeating: 0, count: n)
            vDSP_vmul(ring, 1, window, 1, &x, 1, vDSP_Length(n))
            var re = [Float](repeating: 0, count: n / 2), im = [Float](repeating: 0, count: n / 2)
            var mags = [Float](repeating: 0, count: n / 2)
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    x.withUnsafeBufferPointer { xp in
                        xp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(n / 2))
                }
            }
            let binHz = sampleRate / Float(n)
            for b in 0..<5 {
                let lo = max(1, Int(edges[b] / binHz)), hi = min(n / 2 - 1, max(lo + 1, Int(edges[b + 1] / binHz)))
                var sum: Float = 0
                for k in lo..<hi { sum += mags[k] }
                let avg = sum / Float(hi - lo)
                // to decibels, then map roughly -70…-10 dB onto 0…1
                let db = 10 * log10(max(avg, 1e-12)) - 20 * log10(Float(n)) + tilt[b]
                let raw = min(1, max(0, (db + 70) / 60))
                // compare with this band's recent average so beats and changes stand out,
                // instead of every bar sitting high whenever the music is loud
                bandAvg[b] += 0.015 * (raw - bandAvg[b])
                let silent = raw < 0.05
                let v: Float = silent ? 0 : min(1, max(0.12, 0.4 + 2.6 * (raw - bandAvg[b])))
                let k: Float = v > smooth[b] ? 0.6 : 0.18   // fast rise, gentle fall
                smooth[b] += k * (v - smooth[b])
            }
        }
    }
}
