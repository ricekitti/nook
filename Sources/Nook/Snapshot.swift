import SwiftUI

@MainActor
enum Snapshot {
    static func render<V: View>(_ v: V, size: NSSize, to path: String) {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: v)
        host.frame = NSRect(origin: .zero, size: size)
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    static func run(to dir: String) {
        let art: NSImage = {
            let img = NSImage(size: NSSize(width: 200, height: 200)); img.lockFocus()
            NSGradient(colors: [NSColor(red: 0.85, green: 0.85, blue: 0.9, alpha: 1), NSColor(red: 0.25, green: 0.25, blue: 0.3, alpha: 1)])!
                .draw(in: NSRect(x: 0, y: 0, width: 200, height: 200), angle: -60)
            img.unlockFocus(); return img
        }()
        let track = Track(app: "Spotify", title: "Breath", artist: "Sam Kim", album: "", position: 83, duration: 214, playing: true, artURL: "")
        let s = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main!
        var notch = CGSize(width: 185, height: 32)
        if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea { notch = CGSize(width: s.frame.width - l.width - r.width, height: s.safeAreaInsets.top) }

        let now = Date()
        let sampleEvents = [
            CalEvent(id: "a", title: "Design review", start: now.addingTimeInterval(290), end: now.addingTimeInterval(2090), allDay: false, color: .orange, location: nil),
            CalEvent(id: "b", title: "Lunch with Maya", start: now.addingTimeInterval(5400), end: now.addingTimeInterval(9000), allDay: false, color: Color(red: 0.3, green: 0.6, blue: 1), location: nil),
            CalEvent(id: "c", title: "Gym", start: now.addingTimeInterval(14400), end: now.addingTimeInterval(18000), allDay: false, color: .green, location: nil),
        ]
        let states: [(String, (IslandModel) -> Void)] = [
            ("1-idle", { _ in }),
            ("14-long-title", { $0.track = Track(app: "Spotify", title: "Everything In Its Right Place (Live)", artist: "Radiohead", album: "", position: 30, duration: 250, playing: true, artURL: ""); $0.art = art; $0.mediaVisible = true; $0.hovering = true }),
            ("13-hover-media", { $0.track = track; $0.art = art; $0.mediaVisible = true; $0.hovering = true }),
            ("13-hover-idle", { $0.hovering = true; $0.battery = 100; $0.charging = true }),
            ("2-media", { $0.track = track; $0.art = art; $0.mediaVisible = true }),
            ("3-peek", { $0.track = track; $0.art = art; $0.mediaVisible = true; $0.activity = .peek }),
            ("4-sound", { $0.activity = .sound(0.22, false, "airpodspro") }),
            ("5-display", { $0.activity = .display(0.62) }),
            ("6-charging", { $0.activity = .battery(76, true, false) }),
            ("9-bt-connected", { $0.activity = .bluetooth(BTEvent(name: "AirPods Pro", symbol: "airpodspro", connected: true, battery: 84, isAudio: true)) }),
            ("10-agent-claude", { $0.activity = .agent(AgentEvent(tool: .claude, project: "Nook")) }),
            ("10-agent-codex", { $0.activity = .agent(AgentEvent(tool: .codex, project: "referenced-chatgpt-conversation")) }),
            ("10-agent-running", { $0.agentRuns = [AgentRun(id: "a", tool: .claude, project: "Nook", since: Date().addingTimeInterval(-372)), AgentRun(id: "b", tool: .codex, project: "site", since: Date().addingTimeInterval(-95))] }),
            ("10-agent-running-one", { $0.agentRuns = [AgentRun(id: "a", tool: .claude, project: "Nook", since: Date().addingTimeInterval(-372))] }),
            ("10-agent-question", { $0.agentRuns = [AgentRun(id: "a", tool: .claude, project: "Nook", question: "Push it?")] }),
            ("10-usage-hover", {
                $0.hovering = true
                $0.usage = Forecast(today: 6.46, pace: 14.2, paceDays: 7, monthSoFar: 21.3, monthProjected: 418)
            }),
            ("10-agent-hover", {
                $0.hovering = true
                $0.usage = Forecast(today: 6.46, pace: 14.2, paceDays: 7, monthSoFar: 21.3, monthProjected: 418)
                $0.agentRuns = [AgentRun(id: "a", tool: .claude, project: "Nook", title: "Show how long agents run and their task list", since: Date().addingTimeInterval(-372), tasks: [
                    AgentTask(text: "Find where Claude keeps task lists", state: .done),
                    AgentTask(text: "Read running time, tasks and questions", state: .done),
                    AgentTask(text: "Show agent details on hover", state: .active),
                    AgentTask(text: "Build, install and check snapshots", state: .pending)])]
            }),
            ("10-agent-hover-question", {
                $0.hovering = true
                $0.agentRuns = [AgentRun(id: "a", tool: .claude, project: "Nook", since: Date().addingTimeInterval(-90),
                                         question: "Which sound should play when an agent finishes?"),
                                AgentRun(id: "b", tool: .codex, project: "site", title: "Fix the pricing table layout", since: Date().addingTimeInterval(-1500))]
            }),
            ("9-bt-disconnected", { $0.activity = .bluetooth(BTEvent(name: "Magic Keyboard", symbol: "keyboard.fill", connected: false, battery: nil, isAudio: false)) }),
            ("10-cal-alert", { $0.activity = .calendar(sampleEvents[0]) }),
            ("10-cal-expanded", { $0.track = track; $0.art = art; $0.mediaVisible = true; $0.expanded = true; $0.battery = 76; $0.events = sampleEvents }),
            ("10-cal-expanded-idle", { $0.expanded = true; $0.battery = 76; $0.events = sampleEvents }),
            ("11-focus", { $0.activity = .focus(FocusState(active: true, name: "Do Not Disturb", symbol: "moon.fill", color: .indigo)) }),
            ("11-lock", { $0.activity = .lock(true) }),
            ("11-unlock", { $0.activity = .lock(false) }),
            ("16-db-06", { Prefs.shared.soundStyle = 2; Prefs.shared.soundShowPercent = false; $0.activity = .sound(0.06, false, "speaker.wave.1.fill") }),
            ("16-db-30", { $0.activity = .sound(0.3, false, "speaker.wave.1.fill") }),
            ("16-db-60", { $0.activity = .sound(0.6, false, "speaker.wave.2.fill") }),
            ("16-db-100", { $0.activity = .sound(1.0, false, "speaker.wave.3.fill") }),
            ("16-white-60", { Prefs.shared.soundStyle = 0; $0.activity = .sound(0.6, false, "speaker.wave.2.fill") }),
            ("15-sound-decibel-pct", { Prefs.shared.soundShowPercent = true; $0.activity = .sound(0.8, false, "airpodspro") }),
            ("15-display-accent", { Prefs.shared.soundShowPercent = false; Prefs.shared.displayStyle = 1; $0.activity = .display(0.6) }),
            ("15-lowpower", { Prefs.shared.displayStyle = 2; $0.activity = .lowPower(true) }),
            ("15-month", { Prefs.shared.calAlwaysMonth = true; $0.expanded = true; $0.battery = 76; $0.events = sampleEvents; $0.track = Track(app: "Music", title: "Breath (feat. Someone) - 2011 Remaster", artist: "Sam Kim", album: "", position: 83, duration: 214, playing: true, artURL: "", shuffle: true, format: "AAC · 256 kbps"); $0.art = art; $0.mediaVisible = true }),
            ("7-expanded", { Prefs.shared.calAlwaysMonth = false; $0.track = Track(app: "Music", title: "Breath (feat. Someone) - 2011 Remaster", artist: "Sam Kim", album: "", position: 83, duration: 214, playing: true, artURL: "", shuffle: true, format: "AAC · 256 kbps"); $0.art = art; $0.mediaVisible = true; $0.expanded = true; $0.battery = 76 }),
            ("7-expanded-old", { $0.track = track; $0.art = art; $0.mediaVisible = true; $0.expanded = true; $0.battery = 76 }),
        ]
        for (name, setup) in states {
            let m = IslandModel(); m.notch = notch; setup(m)
            let v = IslandView(m: m).frame(width: 520, height: 200)
                .background(alignment: .top) {
                    ZStack(alignment: .top) {
                        LinearGradient(colors: [Color(red: 0.42, green: 0.48, blue: 0.62), Color(red: 0.62, green: 0.55, blue: 0.6)], startPoint: .top, endPoint: .bottom)
                        Rectangle().fill(.white.opacity(0.22)).frame(height: notch.height)   // menu bar
                        Capsule().fill(Color(white: 0.08)).frame(width: notch.width - 14, height: 20).padding(.top, 10) // camera
                    }
                }
            render(v, size: NSSize(width: 520, height: 200), to: "\(dir)/\(name).png")
        }
        AgentSource.shared.scanNow()
        for (pg, h) in [(Page.general, 1500.0), (.battery, 620), (.connectivity, 900), (.focus, 900), (.display, 720), (.sound, 820),
                        (.nowPlaying, 1350), (.calendar, 1350), (.agents, 1200), (.lockScreen, 1450)] {
            render(SettingsView(screenName: s.localizedName, accessibility: { false }, start: pg), size: NSSize(width: 660, height: h), to: "\(dir)/p-\(pg.rawValue).png")
        }
        render(SettingsView(screenName: s.localizedName, accessibility: { false }, start: .focus), size: NSSize(width: 660, height: 620), to: "\(dir)/8-settings-focus.png")
        render(SettingsView(screenName: s.localizedName, accessibility: { false }, start: .lockScreen), size: NSSize(width: 660, height: 820), to: "\(dir)/8-settings-lock.png")
        // lock screen widgets over a wallpaper-ish background
        let lm = LockModel(); lm.battery = 76; lm.charging = true
        lm.device = BTEvent(name: "AirPods Pro", symbol: "airpodspro", connected: true, battery: 84, isAudio: true)
        lm.focus = FocusState(active: true, name: "Do Not Disturb", symbol: "moon.fill", color: .indigo)
        lm.nextEvent = sampleEvents[0]
        let im = IslandModel(); im.track = track; im.art = art
        Prefs.shared.lwCalendar = true
        let lockView = ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.16, green: 0.2, blue: 0.32), Color(red: 0.45, green: 0.3, blue: 0.38)], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) {
                Text("Friday, November 27").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).padding(.top, 30)
                Text("11:42").font(.system(size: 96, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.9))
                LockWidgets(lm: lm, island: im, media: { _ in }).frame(width: 440, height: 200).padding(.top, 12)
            }
        }
        render(lockView, size: NSSize(width: 640, height: 420), to: "\(dir)/12-lockscreen.png")
        Prefs.shared.lwCalendar = false
        render(SettingsView(screenName: s.localizedName, accessibility: { false }, start: .calendar), size: NSSize(width: 660, height: 620), to: "\(dir)/8-settings-calendar.png")
        render(SettingsView(screenName: s.localizedName, accessibility: { false }, start: .connectivity), size: NSSize(width: 660, height: 620), to: "\(dir)/8-settings-connectivity.png")
        render(SettingsView(screenName: s.localizedName, accessibility: { false }), size: NSSize(width: 660, height: 620), to: "\(dir)/8-settings.png")
    }
}
