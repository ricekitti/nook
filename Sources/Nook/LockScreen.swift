import AppKit
import SwiftUI
import IOKit.pwr_mgt
import IOBluetooth

/// Private SkyLight calls that place our windows in a space drawn above the lock screen.
enum SkyLight {
    private typealias MainConn = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, UnsafeRawPointer?) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    nonisolated(unsafe) private static let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static func f<T>(_ n: String, _ t: T.Type) -> T? {
        guard let h, let s = dlsym(h, n) else { return nil }
        return unsafeBitCast(s, to: t)
    }

    /// Creates a space at the lock-screen level and returns its id (nil if unavailable).
    static func makeLockSpace() -> UInt64? {
        guard let conn = f("SLSMainConnectionID", MainConn.self),
              let create = f("SLSSpaceCreate", SpaceCreate.self),
              let level = f("SLSSpaceSetAbsoluteLevel", SetLevel.self),
              let show = f("SLSShowSpaces", ShowSpaces.self) else { return nil }
        let cid = conn()
        let sid = create(cid, 1, nil)
        guard sid != 0 else { return nil }
        _ = level(cid, sid, 400)
        _ = show(cid, [NSNumber(value: sid)] as CFArray)
        return sid
    }

    static func add(_ windows: [NSWindow], to sid: UInt64) {
        guard let conn = f("SLSMainConnectionID", MainConn.self),
              let add = f("SLSSpaceAddWindowsAndRemoveFromSpaces", AddWindows.self) else { return }
        _ = add(conn(), sid, windows.map { NSNumber(value: $0.windowNumber) } as CFArray, 7)
    }
}

/// Live data the lock screen widgets show.
@MainActor
final class LockModel: ObservableObject {
    @Published var battery = 100
    @Published var charging = false
    @Published var device: BTEvent?
    @Published var focus: FocusState?
    @Published var nextEvent: CalEvent?
    @Published var volume: Float = 0.5
}

@MainActor
final class LockScreenManager {
    let island: IslandModel
    let lockModel = LockModel()
    let prefs = Prefs.shared
    var media: MediaSource?
    var onLockChange: ((Bool) -> Void)?
    private(set) var locked = false
    private(set) var space: UInt64?
    private var islandWin: NSPanel?
    private var widgetWin: NSPanel?
    private var awake: IOPMAssertionID = 0
    private var awakeTimer: Timer?

    init(island: IslandModel) { self.island = island }

    func start() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setLocked(true) }
        }
        dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setLocked(false) }
        }
        dnc.addObserver(forName: NSNotification.Name("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenSaver(true) }
        }
        dnc.addObserver(forName: NSNotification.Name("com.apple.screensaver.didstop"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenSaver(false) }
        }
        space = SkyLight.makeLockSpace()
        nookLog("lock space=\(space.map(String.init) ?? "unavailable")")
    }

    var screen: NSScreen { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0] }

    private var saverShowing = false
    private func screenSaver(_ on: Bool) {
        guard prefs.lockOn, prefs.lockShowOnScreenSaver, !locked else { return }
        saverShowing = on
        if on { refreshData(); showWindows() } else { widgetWin?.orderOut(nil); islandWin?.orderOut(nil) }
    }

    private func setLocked(_ l: Bool) {
        guard l != locked else { return }
        locked = l
        nookLog(l ? "locked" : "unlocked")
        onLockChange?(l)
        guard prefs.lockOn else { return }
        if l {
            if prefs.lockSoundLock { NSSound(named: "Tink")?.play() }
            refreshData()
            showWindows()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { island.activity = .lock(true) }
            startKeepAwake()
        } else {
            if prefs.lockSoundUnlock { NSSound(named: "Pop")?.play() }
            stopKeepAwake()
            island.flash(.lock(false), for: 1.1)
            widgetWin?.orderOut(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, !self.locked else { return }
                self.islandWin?.orderOut(nil)
            }
        }
    }

    func refreshData() {
        let lm = lockModel
        lm.battery = island.battery
        lm.charging = island.charging
        lm.device = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?
            .filter { $0.isConnected() }
            .map { BluetoothSource.event($0, connected: true) }
            .first { $0.isAudio } 
        let f = FocusSource.shared.state
        lm.focus = f.active ? f : nil
        lm.nextEvent = CalendarSource.shared.lockUpcoming.first
        lm.volume = Audio.volume()
    }

    private func makePanel(_ frame: NSRect) -> NSPanel {
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .init(rawValue: Int(CGShieldingWindowLevel()))
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.hidesOnDeactivate = false
        return p
    }

    private func showWindows() {
        let s = screen
        // island copy that lives above the lock screen
        if islandWin == nil {
            let w = makePanel(.zero)
            w.ignoresMouseEvents = true
            let host = NSHostingView(rootView: IslandView(m: island)); host.sizingOptions = []
            w.contentView = host
            islandWin = w
        }
        islandWin?.setFrame(NSRect(x: s.frame.midX - 380, y: s.frame.maxY - 260, width: 760, height: 260), display: true)

        if prefs.lockWidgets {
            if widgetWin == nil {
                let w = makePanel(.zero)
                let host = NSHostingView(rootView: LockWidgets(lm: lockModel, island: island, media: { [weak self] c in
                    self?.media?.command(c, app: self?.island.track?.app)
                }))
                host.sizingOptions = []
                w.contentView = host
                widgetWin = w
            }
            let size = NSSize(width: 440, height: 230)
            widgetWin?.setFrame(NSRect(x: s.frame.midX - size.width / 2, y: s.frame.maxY - s.frame.height * 0.33 - size.height - prefs.lwOffset,
                                       width: size.width, height: size.height), display: true)
        }
        let wins = [islandWin, prefs.lockWidgets ? widgetWin : nil].compactMap { $0 }
        wins.forEach { $0.orderFrontRegardless() }
        if let space { SkyLight.add(wins, to: space) }
    }

    private func startKeepAwake() {
        guard prefs.lockKeepAwake > 0 else { return }
        IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                    "Nook keeps the lock screen awake" as CFString, &awake)
        awakeTimer = Timer.scheduledTimer(withTimeInterval: prefs.lockKeepAwake * 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopKeepAwake() }
        }
    }
    private func stopKeepAwake() {
        awakeTimer?.invalidate(); awakeTimer = nil
        if awake != 0 { IOPMAssertionRelease(awake); awake = 0 }
    }
}

// MARK: - Widgets

struct LockWidgets: View {
    @ObservedObject var lm: LockModel
    @ObservedObject var island: IslandModel
    @ObservedObject var prefs = Prefs.shared
    let media: (String) -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                if prefs.lwBattery { Gauge(value: Double(lm.battery) / 100, tint: lm.charging ? .green : lm.battery <= 20 ? .red : .white) {
                    VStack(spacing: 0) {
                        Image(systemName: lm.charging ? "bolt.fill" : "battery.100").font(.system(size: 11, weight: .bold))
                        Text("\(lm.battery)").font(.system(size: 15, weight: .semibold, design: .rounded))
                    }
                } }
                if prefs.lwConnectivity, let d = lm.device {
                    Gauge(value: Double(d.battery ?? 0) / 100, tint: .white) {
                        VStack(spacing: 1) {
                            Image(systemName: d.symbol).font(.system(size: 17, weight: .semibold))
                            if let b = d.battery { Text("\(b)").font(.system(size: 11, weight: .semibold, design: .rounded)) }
                        }
                    }
                }
                if prefs.lwFocus, let f = lm.focus {
                    GlassTile(style: prefs.lwStyle) {
                        Image(systemName: f.symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(f.color)
                    }.frame(width: 64, height: 64)
                }
                if prefs.lwCalendar, let e = lm.nextEvent {
                    GlassTile(style: prefs.lwStyle) {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2).fill(e.color).frame(width: 4, height: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                Text(e.allDay ? "All day" : CalFormat.range(e)).font(.system(size: 11, weight: .medium)).opacity(0.7).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 12)
                    }.frame(width: 160, height: 64)
                }
            }
            if prefs.lwMedia, island.prefs.mediaOn, let t = island.track, island.mediaFreshForLock {
                GlassTile(style: prefs.lwStyle) {
                    HStack(spacing: 12) {
                        Artwork(image: island.art, size: 48, radius: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Text(t.artist).font(.system(size: 12)).opacity(0.65).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        ControlButton(icon: "backward.fill", size: 13) { media("previous track") }
                        ControlButton(icon: t.playing ? "pause.fill" : "play.fill", size: 18) { media("playpause") }
                        ControlButton(icon: "forward.fill", size: 13) { media("next track") }
                    }.padding(.horizontal, 12)
                }.frame(width: 380, height: 72)
                if prefs.lwVolume {
                    GlassTile(style: prefs.lwStyle) {
                        HStack(spacing: 10) {
                            Image(systemName: "speaker.fill").font(.system(size: 11)).opacity(0.7)
                            Slider(value: Binding(get: { Double(lm.volume) }, set: { lm.volume = Float($0); Audio.setVolume(Float($0)) }), in: 0...1)
                                .controlSize(.small).tint(.white)
                            Image(systemName: "speaker.wave.3.fill").font(.system(size: 11)).opacity(0.7)
                        }.padding(.horizontal, 14)
                    }.frame(width: 380, height: 34)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
    }
}

struct GlassTile<C: View>: View {
    var style: Int     // 0 glass, 1 clear
    @ViewBuilder var content: C
    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if style == 0 {
                    ZStack { VisualEffect(material: .hudWindow); Color.white.opacity(0.06) }
                } else {
                    Color.black.opacity(0.28)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(style == 0 ? 0.14 : 0.08), lineWidth: 1))
    }
}

struct Gauge<C: View>: View {
    let value: Double; let tint: Color
    @ViewBuilder var center: C
    @ObservedObject var prefs = Prefs.shared
    var body: some View {
        GlassTile(style: prefs.lwStyle) {
            ZStack {
                Circle().stroke(.white.opacity(0.18), lineWidth: 4)
                Circle().trim(from: 0, to: max(0.001, min(1, value)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                center
            }
            .padding(9)
        }
        .frame(width: 64, height: 64)
    }
}
