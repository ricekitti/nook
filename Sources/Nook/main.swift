import AppKit
import SwiftUI
import Combine
import ServiceManagement
import IOBluetooth

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class ClickThroughHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = IslandModel()
    let prefs = Prefs.shared
    let media = MediaSource()
    let volume = VolumeSource()
    let brightness = BrightnessSource()
    let battery = BatterySource()
    let keys = MediaKeys()
    let bluetooth = BluetoothSource()
    lazy var lock = LockScreenManager(island: model)
    var panel: IslandPanel!
    var settings: NSWindow?
    var status: NSStatusItem!
    var tick: Timer?
    var frame = 0
    var hoverSince: Date?
    var outsideSince: Date?
    var lastPlaying = Date.distantPast
    var lastSwipe = Date.distantPast
    var lastChime = -1
    var lastLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    enum Kind { case battery, connectivity, focus, display, sound }
    /// Whether a popup may show right now: Focus and the lock screen each have an allow-list.
    func allowed(_ k: Kind) -> Bool {
        if lock.locked {
            switch k {
            case .battery: if !prefs.lockAllowBattery { return false }
            case .connectivity: if !prefs.lockAllowConnectivity { return false }
            case .focus: if !prefs.lockAllowFocus { return false }
            case .display: if !prefs.lockAllowDisplay { return false }
            case .sound: if !prefs.lockAllowSound { return false }
            }
        }
        if model.focus != nil {
            switch k {
            case .battery: return prefs.focusAllowBattery
            case .connectivity: return prefs.focusAllowConnectivity
            case .display: return prefs.focusAllowDisplay
            case .sound: return prefs.focusAllowSound
            case .focus: return true
            }
        }
        return true
    }
    var monitors: [Any] = []
    var bag: [AnyCancellable] = []
    let panelSize = NSSize(width: 760, height: 260)

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildPanel()
        buildStatusItem()
        wireSources()
        wireEvents()
        wirePrefs()
        if !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            openSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings(); return true
    }

    // MARK: sources
    func wireSources() {
        model.media = media
        media.onChange = { [weak self] t, img in
            guard let self else { return }
            let changed = t != nil && (self.model.track?.title != t?.title || self.model.track?.artist != t?.artist)
            if self.model.track != t { self.model.track = t }
            LiveAudio.shared.follow(app: t?.app)
            if self.model.art !== img { withAnimation(.easeInOut(duration: 0.25)) { self.model.art = img } }
            if t?.playing == true { self.lastPlaying = Date(); self.model.lastPlayed = Date() }
            let vis = t != nil && (t!.playing || self.prefs.idleActivity == 0 || Date().timeIntervalSince(self.lastPlaying) < self.prefs.mediaIdle)
            if vis != self.model.mediaVisible { self.model.mediaVisible = vis }
            if changed, vis, self.prefs.mediaPeek, self.prefs.mediaPeekOnChange, !self.model.expanded, self.model.activity == .none {
                // stay up long enough for a long title to scroll all the way once
                let line = "♪  \(t!.title)  •  \(t!.artist)" as NSString
                let w = line.size(withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold)]).width
                let avail = self.model.notchGeo.size.width - 28
                let scroll = w > avail ? 1.6 + Double(w + 36) / 24 + 0.4 : 0
                self.model.flash(.peek, for: max(self.prefs.mediaPeekDuration, scroll))
            }
        }
        media.start()

        volume.onChange = { [weak self] v, muted in
            guard let self, self.prefs.soundOn, self.allowed(.sound) else { return }
            let sym = self.prefs.soundDeviceIcon ? self.volume.deviceSymbol(level: v, muted: muted)
                : (muted || v == 0 ? "speaker.slash.fill" : v < 0.33 ? "speaker.wave.1.fill" : v < 0.66 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
            self.model.flash(.sound(v, muted, sym), for: self.prefs.soundDuration)
        }
        volume.start()

        // Brightness popup: from the brightness keys when Nook handles them. The polled change
        // is only a fallback (no Accessibility access), and it ignores the small gradual steps
        // that auto-brightness and True Tone make so the popup doesn't appear at random.
        keys.onDisplay = { [weak self] v in
            guard let self, self.prefs.displayOn, self.allowed(.display) else { return }
            self.model.flash(.display(v), for: self.prefs.displayDuration)
        }
        brightness.onChange = { [weak self] v in
            guard let self, !self.keys.isActive, self.prefs.displayOn, self.allowed(.display) else { return }
            self.model.flash(.display(v), for: self.prefs.displayDuration)
        }
        brightness.start()

        battery.threshold = { [weak self] in Int(self?.prefs.lowBatteryThreshold ?? 10) }
        battery.onPlug = { [weak self] lvl, plugged in
            guard let self else { return }
            self.model.charging = plugged
            guard self.prefs.batteryOn, self.allowed(.battery) else { return }
            self.model.flash(.battery(lvl, plugged, false), for: self.prefs.batteryDuration)
            self.haptic(.levelChange)
        }
        battery.onLow = { [weak self] lvl in
            guard let self, self.prefs.batteryOn, self.prefs.warnLowBattery, self.allowed(.battery) else { return }
            self.model.flash(.battery(lvl, false, true), for: self.prefs.batteryDuration + 1)
            if self.prefs.lowBatterySound { NSSound(named: "Funk")?.play() }
        }
        battery.start()
        NotificationCenter.default.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let on = ProcessInfo.processInfo.isLowPowerModeEnabled
                guard on != self.lastLowPower else { return }
                self.lastLowPower = on
                guard self.prefs.batteryOn, self.prefs.notifyLowPower, self.allowed(.battery) else { return }
                self.model.flash(.lowPower(on), for: self.prefs.batteryDuration)
            }
        }

        bluetooth.onEvent = { [weak self] e in
            guard let self, self.prefs.btOn, self.allowed(.connectivity) else { return }
            if !e.connected && !self.prefs.btShowDisconnect { return }
            if self.prefs.btAudioOnly && !e.isAudio { return }
            self.model.flash(.bluetooth(e), for: self.prefs.btDuration)
            self.haptic(.levelChange)
        }
        bluetooth.lowThreshold = { [weak self] in Int(self?.prefs.btLowThreshold ?? 20) }
        bluetooth.onLow = { [weak self] e in
            guard let self, self.prefs.btOn, self.prefs.btWarnLow, self.allowed(.connectivity) else { return }
            self.model.flash(.bluetooth(e), for: self.prefs.btDuration + 1)
            if self.prefs.btLowSound { NSSound(named: "Funk")?.play() }
        }
        bluetooth.start()

        FocusSource.shared.onChange = { [weak self] f in
            guard let self else { return }
            self.model.focus = f.active ? f : nil
            guard self.prefs.focusOn, self.allowed(.focus) else { return }
            if f.active, self.prefs.focusSleepSound, f.name.lowercased().contains("sleep") { NSSound(named: "Blow")?.play() }
            if !f.active && !self.prefs.focusShowOff { return }
            self.model.flash(.focus(f), for: self.prefs.focusDuration)
            self.haptic(.levelChange)
        }
        FocusSource.shared.start()

        lock.media = media
        lock.onLockChange = { [weak self] l in
            guard let self else { return }
            if l { self.setExpanded(false) }
            self.panel.alphaValue = l ? 0 : 1
        }
        lock.start()
        // Put the island in the high-level space too, so it sits above the menu bar overlay
        // (MenuBarAgent) and actually receives hover and clicks.
        if let sp = lock.space { SkyLight.add([panel], to: sp) }

        let cal = CalendarSource.shared
        cal.onAlert = { [weak self] e in
            guard let self, self.prefs.calOn else { return }
            if self.prefs.calSound { NSSound(named: "Glass")?.play() }
            self.model.flash(.calendar(e), for: self.prefs.calDuration)
            self.haptic(.levelChange)
        }
        cal.$upcoming.sink { [weak self] ev in self?.model.events = ev }.store(in: &bag)
        cal.start()
        if !cal.authorized && !cal.denied { cal.requestAccess() }

        keys.enabledSound = { [weak self] in self?.prefs.soundOn ?? false }
        keys.enabledDisplay = { [weak self] in self?.prefs.displayOn ?? false }
        keys.start()
    }

    // MARK: events
    func wireEvents() {
        tick = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.onTick() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.position() }
        }
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            guard let self, e.window === self.panel else { return e }
            if !self.model.expanded, self.mouseInIsland(pad: 4) {
                // clicking the waveform side of the compact player toggles play/pause without opening
                let x = NSEvent.mouseLocation.x - self.screen.frame.midX
                if self.model.showsMedia, self.model.activity == .none || self.model.activity == .peek,
                   x > self.model.body.width / 2, let t = self.model.track {
                    self.media.command("playpause", app: t.app)
                    self.haptic(.alignment)
                    return nil
                }
                self.setExpanded(true); return nil
            }
            return e
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            guard let self, e.window === self.panel, e.phase == .changed || e.phase == .began else { return e }
            let dy = e.isDirectionInvertedFromDevice ? -e.scrollingDeltaY : e.scrollingDeltaY
            let dx = e.scrollingDeltaX
            guard Date().timeIntervalSince(self.lastSwipe) > 0.6 else { return e }
            if abs(dy) > abs(dx) {
                if dy > 6, !self.model.expanded, self.model.activity != .none, self.prefs.swipeDismissActivity {
                    // swipe up on a popup dismisses it
                    self.lastSwipe = Date()
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { self.model.activity = .none }
                } else if self.prefs.swipeToggleOpen {
                    if dy < -6, !self.model.expanded { self.lastSwipe = Date(); self.setExpanded(true) }
                    if dy > 6, self.model.expanded { self.lastSwipe = Date(); self.setExpanded(false) }
                }
            } else if abs(dx) > 10 {
                let hasEvent = self.prefs.calOn && self.model.events.contains { !$0.allDay }
                if !self.model.expanded, self.prefs.swipeCycleActivity, hasEvent, self.model.showsMedia || self.model.showEventInsteadOfMedia {
                    // swipe sideways on the compact island to switch between music and your next event
                    self.lastSwipe = Date()
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { self.model.showEventInsteadOfMedia.toggle() }
                    self.haptic(.alignment)
                } else if self.prefs.swipeSkipMedia, self.model.track != nil {
                    self.lastSwipe = Date()
                    self.media.command(dx < 0 ? "next track" : "previous track", app: self.model.track?.app)
                    self.haptic(.alignment)
                }
            }
            return e
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.model.expanded == true, self?.mouseInIsland(pad: 0) == false { self?.setExpanded(false) }
            }
        } as Any)
    }

    func wirePrefs() {
        prefs.$calHideAllDay.dropFirst().sink { _ in DispatchQueue.main.async { CalendarSource.shared.reload() } }.store(in: &bag)
        prefs.$liveWaveform.sink { v in LiveAudio.shared.setEnabled(v) }.store(in: &bag)
        prefs.$hideFromCapture.sink { [weak self] v in self?.panel.sharingType = v ? .none : .readOnly }.store(in: &bag)
        prefs.$forceSimulatedNotch.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.position() } }.store(in: &bag)
        prefs.$launchAtLogin.dropFirst().sink { v in
            do { if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { NSLog("Nook: launch at login failed: \(error)") }
        }.store(in: &bag)
        // re-render island when any pref changes (sizes, labels)
        prefs.objectWillChange.sink { [weak self] _ in self?.model.objectWillChange.send() }.store(in: &bag)
    }

    // MARK: panel
    var screen: NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    func notchSize(_ s: NSScreen) -> CGSize {
        if !prefs.forceSimulatedNotch, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea, s.safeAreaInsets.top > 0 {
            return CGSize(width: s.frame.width - l.width - r.width, height: s.safeAreaInsets.top)
        }
        return CGSize(width: 180, height: max(24, s.frame.maxY - s.visibleFrame.maxY, 32))
    }

    func buildPanel() {
        panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .init(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        let host = ClickThroughHost(rootView: IslandView(m: model))
        host.sizingOptions = []
        panel.contentView = host
        position()
        panel.orderFrontRegardless()
    }

    func position() {
        let s = screen
        model.notch = notchSize(s)
        panel.setFrame(NSRect(x: s.frame.midX - panelSize.width / 2, y: s.frame.maxY - panelSize.height,
                              width: panelSize.width, height: panelSize.height), display: true)
    }

    func islandRect(pad: CGFloat) -> NSRect {
        let s = screen, o = model.outerSize
        return NSRect(x: s.frame.midX - o.width / 2 - pad, y: s.frame.maxY - o.height - pad,
                      width: o.width + pad * 2, height: o.height + pad + 1)
    }
    func mouseInIsland(pad: CGFloat) -> Bool { islandRect(pad: pad).contains(NSEvent.mouseLocation) }

    func onTick() {
        frame += 1
        if frame % 30 == 0 { model.battery = battery.level; model.charging = battery.charging; checkFullscreen(); refreshMediaVisibility(); CalendarSource.shared.checkAlerts() }
        if frame % 60 == 0 { hourlyChime() }
        if prefs.naturalMovement {
            let target: CGFloat = model.hovering ? max(-6, min(6, (NSEvent.mouseLocation.x - screen.frame.midX) * 0.04)) : 0
            if abs(target - model.nudge) > 0.2 { model.nudge += (target - model.nudge) * 0.2 }
        }
        let inside = !model.hidden && mouseInIsland(pad: model.expanded ? 6 : 3)
        panel.ignoresMouseEvents = !inside
        if inside != model.hovering {
            model.hovering = inside
            if inside { haptic(.alignment) }
        }
        if inside {
            outsideSince = nil
            if hoverSince == nil { hoverSince = Date() }
            if prefs.expandOnHover, !model.expanded, let h = hoverSince, Date().timeIntervalSince(h) >= prefs.hoverDelay { setExpanded(true) }
        } else {
            hoverSince = nil
            if model.expanded {
                if outsideSince == nil { outsideSince = Date() }
                if let o = outsideSince, Date().timeIntervalSince(o) > 0.35 { setExpanded(false) }
            }
        }
    }

    func refreshMediaVisibility() {
        guard let t = model.track else { if model.mediaVisible { model.mediaVisible = false }; return }
        let vis = t.playing || prefs.idleActivity == 0 || Date().timeIntervalSince(lastPlaying) < prefs.mediaIdle
        if vis != model.mediaVisible { model.mediaVisible = vis }
    }

    func checkFullscreen() {
        let s = screen
        let front = NSWorkspace.shared.frontmostApplication
        // in a fullscreen space the menu bar is gone, so the visible frame reaches the top edge
        let full = prefs.hideInFullscreen && s.visibleFrame.maxY >= s.frame.maxY - 1
        // Mission Control makes the Dock the active app
        let mission = prefs.hideInMissionControl && front?.bundleIdentifier == "com.apple.dock"
        let gaming = prefs.hideWhileGaming && Self.isGame(front)
        let hide = (full || mission || gaming) && !model.expanded
        if hide != model.hidden { model.hidden = hide }
        let srcID = model.track?.app == "Spotify" ? "com.spotify.client" : "com.apple.Music"
        let active = model.track != nil && front?.bundleIdentifier == srcID
        if active != model.sourceActive { model.sourceActive = active }
        if model.showEventInsteadOfMedia, !(prefs.calOn && model.events.contains { !$0.allDay }) { model.showEventInsteadOfMedia = false }
    }

    static func isGame(_ app: NSRunningApplication?) -> Bool {
        guard let url = app?.bundleURL, let b = Bundle(url: url) else { return false }
        let cat = (b.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String ?? "").lowercased()
        return cat.contains("games")
    }

    func hourlyChime() {
        guard prefs.calOn, prefs.calHourlyChime else { return }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        if c.minute == 0, c.hour != lastChime {
            lastChime = c.hour ?? -1
            NSSound(named: "Purr")?.play()
        }
    }

    func setExpanded(_ e: Bool) {
        guard model.expanded != e else { return }
        if e { media.poll(); model.battery = battery.level; model.charging = battery.charging }
        model.expanded = e
        if e { haptic(.generic) }
    }

    func haptic(_ p: NSHapticFeedbackManager.FeedbackPattern) {
        if prefs.haptics { NSHapticFeedbackManager.defaultPerformer.perform(p, performanceTime: .now) }
    }

    // MARK: settings window
    @objc func openSettings() {
        if settings == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 620),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentView = NSHostingView(rootView: SettingsView(screenName: screen.localizedName, accessibility: { AXIsProcessTrusted() }))
            w.center()
            w.delegate = self
            settings = w
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func buildStatusItem() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Nook")
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Test Sound HUD", action: #selector(testSound), keyEquivalent: "")
        menu.addItem(withTitle: "Test Display HUD", action: #selector(testDisplay), keyEquivalent: "")
        menu.addItem(withTitle: "Test Charging", action: #selector(testCharge), keyEquivalent: "")
        menu.addItem(withTitle: "Test Connectivity", action: #selector(testBT), keyEquivalent: "")
        menu.addItem(withTitle: "Test Calendar", action: #selector(testCal), keyEquivalent: "")
        menu.addItem(withTitle: "Test Focus", action: #selector(testFocus), keyEquivalent: "")
        menu.addItem(withTitle: "Test Unlock", action: #selector(testUnlock), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for i in menu.items where i.action != #selector(NSApplication.terminate(_:)) { i.target = self }
        status.menu = menu
    }

    @objc func testSound() {
        let (v, m) = volume.current()
        model.flash(.sound(v, m, volume.deviceSymbol(level: v, muted: m)), for: prefs.soundDuration)
    }
    @objc func testDisplay() { model.flash(.display(brightness.current() ?? 0.6), for: prefs.displayDuration) }
    @objc func testBT() {
        let d = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?.first { $0.isConnected() }
        let e = d.map { BluetoothSource.event($0, connected: true) }
            ?? BTEvent(name: "AirPods Pro", symbol: "airpodspro", connected: true, battery: 84, isAudio: true)
        model.flash(.bluetooth(e), for: prefs.btDuration)
    }
    @objc func testCal() {
        let e = CalendarSource.shared.upcoming.first { !$0.allDay }
            ?? CalEvent(id: "test", title: "Design review", start: Date().addingTimeInterval(300), end: Date().addingTimeInterval(2100), allDay: false, color: .orange, location: nil)
        model.flash(.calendar(e), for: prefs.calDuration)
    }
    @objc func testFocus() {
        var f = FocusSource.shared.state
        if !f.active { f = FocusState(active: true, name: "Do Not Disturb", symbol: "moon.fill", color: .indigo) }
        model.flash(.focus(f), for: prefs.focusDuration)
    }
    @objc func testUnlock() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { model.activity = .lock(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.model.flash(.lock(false), for: 1.1) }
    }
    @objc func testCharge() { model.flash(.battery(battery.level, true, false), for: prefs.batteryDuration) }
}

MainActor.assumeIsolated {
    if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
        Snapshot.run(to: CommandLine.arguments[i + 1]); exit(0)
    }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
