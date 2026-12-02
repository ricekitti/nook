import SwiftUI
import AppKit

enum Page: String, CaseIterable, Identifiable {
    case general, battery, connectivity, focus, display, sound
    case nowPlaying, calendar, agents, fileTray, lockScreen
    case permissions, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"; case .battery: "Battery"; case .connectivity: "Connectivity"
        case .focus: "Focus"; case .display: "Display"; case .sound: "Sound"
        case .nowPlaying: "Now Playing"; case .calendar: "Calendar"; case .agents: "Agents"; case .fileTray: "File Tray"
        case .lockScreen: "Lock Screen"; case .permissions: "Permissions"; case .about: "About"
        }
    }
    var icon: String {
        switch self {
        case .general: "gearshape.fill"; case .battery: "bolt.fill"; case .connectivity: "headphones"
        case .focus: "moon.fill"; case .display: "sun.max.fill"; case .sound: "speaker.wave.2.fill"
        case .nowPlaying: "play.fill"; case .calendar: "calendar"; case .agents: "sparkles"; case .fileTray: "tray.fill"
        case .lockScreen: "lock.fill"; case .permissions: "hand.raised.fill"; case .about: "info"
        }
    }
    var color: Color {
        switch self {
        case .general: Color(white: 0.45); case .battery: Color(red: 0.93, green: 0.55, blue: 0.25)
        case .connectivity: Color(red: 0.25, green: 0.72, blue: 0.55); case .focus: Color(red: 0.42, green: 0.40, blue: 0.92)
        case .display: Color(red: 0.62, green: 0.42, blue: 0.95); case .sound: Color(red: 0.85, green: 0.35, blue: 0.75)
        case .nowPlaying: Color(red: 0.93, green: 0.30, blue: 0.38); case .calendar: Color(red: 0.92, green: 0.30, blue: 0.28)
        case .agents: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .fileTray: Color(white: 0.5); case .lockScreen: Color(white: 0.2)
        case .permissions: Color(red: 0.25, green: 0.55, blue: 0.95); case .about: Color(white: 0.45)
        }
    }
    var soon: Bool { [.fileTray].contains(self) }
}

struct SettingsView: View {
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var cal = CalendarSource.shared
    @ObservedObject var focus = FocusSource.shared
    @ObservedObject var live = LiveAudio.shared
    @StateObject private var sel: Box<Page>
    var screenName: String
    var accessibility: () -> Bool
    init(screenName: String, accessibility: @escaping () -> Bool, start: Page = .general) {
        self.screenName = screenName; self.accessibility = accessibility
        _sel = StateObject(wrappedValue: Box(start))
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 220)
                .background(VisualEffect(material: .sidebar))
            Divider().opacity(0.4)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 10) {
                        IconTile(page: sel.v, size: 26)
                        Text(sel.v.title).font(.system(size: 17, weight: .semibold))
                    }
                    .padding(.top, 2)
                    page(sel.v)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(white: 0.13))
        }
        .ignoresSafeArea()
        .frame(minWidth: 640, minHeight: 560)
        .preferredColorScheme(.dark)
        .toggleStyle(.switch)
    }

    // MARK: sidebar
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Color.clear.frame(height: 44)
            item(.general)
            header("Notifications")
            ForEach([Page.battery, .connectivity, .focus, .display, .sound]) { item($0) }
            header("Live Activities")
            ForEach([Page.nowPlaying, .calendar, .agents, .fileTray, .lockScreen]) { item($0) }
            header("Nook")
            item(.permissions); item(.about)
            Spacer()
        }
        .padding(.horizontal, 10)
    }

    func header(_ t: String) -> some View {
        Text(t).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 8).padding(.top, 14).padding(.bottom, 4)
    }

    func item(_ p: Page) -> some View {
        Button { withAnimation(.easeOut(duration: 0.12)) { sel.v = p } } label: {
            HStack(spacing: 9) {
                IconTile(page: p, size: 22)
                Text(p.title).font(.system(size: 13)).foregroundStyle(p.soon ? .secondary : .primary)
                Spacer()
                if p.soon {
                    Text("Soon").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .overlay(Capsule().stroke(.secondary.opacity(0.5), lineWidth: 1))
                }
            }
            .padding(.horizontal, 8).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(sel.v == p ? Color.white.opacity(0.1) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: pages
    @ViewBuilder func page(_ p: Page) -> some View {
        switch p {
        case .general: generalPage
        case .battery: batteryPage
        case .connectivity: connectivityPage
        case .focus: focusPage
        case .display: displayPage
        case .sound: soundPage
        case .nowPlaying: nowPlayingPage
        case .calendar: calendarPage
        case .agents: AgentsPage()
        case .lockScreen: lockPage
        case .permissions: permissionsPage
        case .about: aboutPage
        case .fileTray:
            VStack(spacing: 8) {
                Image(systemName: p.icon).font(.system(size: 30)).foregroundStyle(.secondary)
                Text("\(p.title) is coming soon").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.top, 60)
        }
    }

    @ViewBuilder var generalPage: some View {
        Section("Island style") {
            Row(nil) {
                HStack(spacing: 12) {
                    IslandStyleCard(title: "Dynamic Island", selected: prefs.islandStyle == 0, pill: true) { prefs.islandStyle = 0 }
                    IslandStyleCard(title: "Notch", selected: prefs.islandStyle == 1, pill: false) { prefs.islandStyle = 1 }
                }.padding(.vertical, 8)
            }
        }
        Card {
            ToggleRow("Launch at login", $prefs.launchAtLogin)
            ToggleRow("Hide in fullscreen", $prefs.hideInFullscreen)
            ToggleRow("Hide in Mission Control", $prefs.hideInMissionControl)
            ToggleRow("Hide while gaming", $prefs.hideWhileGaming, info: "Hides the island while a game is the active app.")
            ToggleRow("Hide from screen capture", $prefs.hideFromCapture)
            ToggleRow("Force simulated notch", $prefs.forceSimulatedNotch)
            Row("Display on") { Label(screenName, systemImage: "laptopcomputer").foregroundStyle(.secondary) }
        }
        Section("Idle Activity") {
            Row("When nothing is playing") {
                Picker("", selection: $prefs.idleActivity) {
                    Text("Most Recent").tag(0)
                    Text("None").tag(1)
                }.labelsHidden().fixedSize()
            }
        }
        Section("Behaviour") {
            ToggleRow("Contrast outline", $prefs.contrastOutline)
            ToggleRow("Progressive blur", $prefs.progressiveBlur, info: "Content fades softly into the bottom edge of the expanded island.")
            ToggleRow("Haptic feedback", $prefs.haptics)
            ToggleRow("Expand on click", $prefs.allowExpand, info: "Clicking opens the large island with the full player and calendar. Off: clicking the waveform plays/pauses and clicking the artwork opens the music app.")
            if prefs.allowExpand {
                ToggleRow("Expand on hover", $prefs.expandOnHover, info: "Open the island by resting the pointer on it instead of clicking.")
                if prefs.expandOnHover { SliderRow("Hover duration", $prefs.hoverDelay, 0...1.5, step: 0.1, unit: "s") }
            }
        }
        Section("Gestures") {
            ToggleRow("Natural movement", $prefs.naturalMovement, info: "The island leans slightly toward the pointer while you hover.")
            ToggleRow("Swipe to toggle open", $prefs.swipeToggleOpen, info: "Two-finger swipe down on the island opens it, up closes it.")
            ToggleRow("Swipe to cycle activity", $prefs.swipeCycleActivity, info: "Swipe sideways on the compact island to switch between music and your next event.")
            ToggleRow("Swipe to dismiss activity", $prefs.swipeDismissActivity, info: "Swipe up on a popup to close it early.")
            ToggleRow("Swipe to skip media", $prefs.swipeSkipMedia, info: "Swipe sideways while the island is open to change track.")
        }
        Section("Tuning") {
            SliderRow("Notch width", $prefs.notchWidthOffset, -40...40, step: 1, unit: "px", signed: true)
            SliderRow("Notch height", $prefs.notchHeightOffset, -10...10, step: 1, unit: "px", signed: true)
            if prefs.islandStyle == 0 {
                SliderRow("Island top offset", $prefs.islandGap, 0...12, step: 1, unit: "px", info: "How far the floating island sits below the top edge.")
            }
        }
    }

    @ViewBuilder var batteryPage: some View {
        Card {
            ToggleRow("Battery", $prefs.batteryOn, icon: .battery)
            SliderRow("Duration", $prefs.batteryDuration, 1...10, step: 0.5, unit: "s")
            ToggleRow("Notify on low power mode", $prefs.notifyLowPower)
            ToggleRow("Warn on low battery", $prefs.warnLowBattery)
            SliderRow("Low battery threshold", $prefs.lowBatteryThreshold, 5...50, step: 5, unit: "%")
            ToggleRow("Play sound on low battery", $prefs.lowBatterySound, preview: "Funk")
            ToggleRow("Hide label", $prefs.batteryHideLabel)
            ToggleRow("Hide percentage", $prefs.batteryHidePercent)
        }
    }

    @ViewBuilder var connectivityPage: some View {
        Card {
            ToggleRow("Connectivity", $prefs.btOn, icon: .connectivity)
            SliderRow("Duration", $prefs.btDuration, 1...10, step: 0.5, unit: "s")
            ToggleRow("Warn on low battery", $prefs.btWarnLow)
            SliderRow("Low battery threshold", $prefs.btLowThreshold, 5...50, step: 5, unit: "%")
            ToggleRow("Play sound on low battery", $prefs.btLowSound, preview: "Funk")
            ToggleRow("Notify on disconnect", $prefs.btShowDisconnect)
            ToggleRow("Show battery level", $prefs.btShowBattery, info: "Shown when the device reports it, like AirPods and Magic accessories.")
            ToggleRow("Only audio devices", $prefs.btAudioOnly, info: "Ignore keyboards, mice and controllers.")
            ToggleRow("Hide device name", $prefs.btHideLabel)
            Choices($prefs.btIconStyle, [
                Choice("Large icons") { Image(systemName: "airpodspro").font(.system(size: 20)) },
                Choice("Symbols") { Image(systemName: "airpodspro").font(.system(size: 13)) },
            ])
        }
        Note("Shows Bluetooth devices connecting and disconnecting. macOS asks once for Bluetooth access.")
    }

    @ViewBuilder var focusPage: some View {
        Card {
            ToggleRow("Focus", $prefs.focusOn, icon: .focus)
            SliderRow("Duration", $prefs.focusDuration, 1...10, step: 0.5, unit: "s")
            ToggleRow("Play sound on sleep focus", $prefs.focusSleepSound, preview: "Blow")
            ToggleRow("Replace waveform during focus", $prefs.focusReplaceWaveform, info: "The compact player shows the Focus icon instead of the waveform.")
            ToggleRow("Notify when Focus turns off", $prefs.focusShowOff)
            ToggleRow("Hide label", $prefs.focusHideLabel)
            Row("Focus details") {
                HStack(spacing: 8) {
                    Text(focus.detailed ? "Name, icon and color" : "On / off only")
                        .foregroundStyle(focus.detailed ? .green : .orange)
                    if !focus.detailed {
                        Button("Grant Full Disk Access") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                        }
                    }
                }
            }
        }
        Section("Allowed Notifications") {
            ToggleRow("Battery", $prefs.focusAllowBattery, icon: .battery)
            ToggleRow("Connectivity", $prefs.focusAllowConnectivity, icon: .connectivity)
            ToggleRow("Display", $prefs.focusAllowDisplay, icon: .display)
            ToggleRow("Sound", $prefs.focusAllowSound, icon: .sound)
        }
        Note("While a Focus is on, only the popups allowed above appear. For Focus to be detected, turn on Share Focus Status in System Settings → Focus, or give Nook Full Disk Access for names and icons.")
    }

    @ViewBuilder var displayPage: some View {
        Card {
            ToggleRow("Display", $prefs.displayOn, icon: .display)
            SliderRow("Duration", $prefs.displayDuration, 0.5...5, step: 0.5, unit: "s")
            Choices($prefs.displayStyle, [
                Choice("White") { BarPreview(fill: AnyShapeStyle(Color.white), glow: false) },
                Choice("Accent") { BarPreview(fill: AnyShapeStyle(Color.accentColor), glow: false) },
                Choice("Glow") { BarPreview(fill: AnyShapeStyle(Color.white), glow: true) },
            ])
            ToggleRow("Show percentage", $prefs.displayShowPercent)
            ToggleRow("Hide label", $prefs.displayHideLabel)
            animationChoices($prefs.displayAnim)
        }
        Note("Replaces the macOS brightness overlay. Needs Accessibility access.")
    }

    @ViewBuilder var soundPage: some View {
        Card {
            ToggleRow("Sound", $prefs.soundOn, icon: .sound)
            SliderRow("Duration", $prefs.soundDuration, 0.5...5, step: 0.5, unit: "s")
            Choices($prefs.soundStyle, [
                Choice("White") { BarPreview(fill: AnyShapeStyle(Color.white), glow: false) },
                Choice("Accent") { BarPreview(fill: AnyShapeStyle(Color.accentColor), glow: false) },
                Choice("Decibel") { BarPreview(fill: AnyShapeStyle(LinearGradient(colors: [Color(red: 0.36, green: 0.8, blue: 0.53), .yellow, .red], startPoint: .leading, endPoint: .trailing)), glow: false) },
            ])
            ToggleRow("Show percentage", $prefs.soundShowPercent)
            ToggleRow("Hide label", $prefs.soundHideLabel)
            animationChoices($prefs.soundAnim)
            Choices(Binding(get: { prefs.soundDeviceIcon ? 1 : 0 }, set: { prefs.soundDeviceIcon = $0 == 1 }), [
                Choice("Show symbol") { Image(systemName: "speaker.wave.2.fill").font(.system(size: 15)) },
                Choice("Show device") { Image(systemName: "airpodspro").font(.system(size: 15)) },
            ])
        }
        Note("Replaces the macOS volume overlay. Needs Accessibility access.")
    }

    func animationChoices(_ b: Binding<Int>) -> some View {
        Choices(b, [
            Choice("Smooth") { Image(systemName: "water.waves").font(.system(size: 14)) },
            Choice("Fast") { Image(systemName: "wind").font(.system(size: 14)) },
            Choice("Instant") { Image(systemName: "bolt.fill").font(.system(size: 14)) },
        ], height: 34)
    }

    @ViewBuilder var nowPlayingPage: some View {
        Card {
            ToggleRow("Now Playing", $prefs.mediaOn, icon: .nowPlaying)
            SliderRow("Idle duration", $prefs.mediaIdle, 0...30, step: 1, unit: "s", info: "With Idle Activity set to None, how long the player stays after you pause.")
            Choices($prefs.mediaBadge, [
                Choice("None") { Image(systemName: "circle.slash").font(.system(size: 14)) },
                Choice("Format") { Text("AAC").font(.system(size: 10, weight: .bold)).padding(.horizontal, 5).overlay(RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.5))) },
                Choice("Source") { Text("Spotify").font(.system(size: 10, weight: .bold)).padding(.horizontal, 5).overlay(RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.5))) },
            ], height: 34)
            Choices($prefs.waveStyle, [
                Choice("Monochrome") { WavePreview(fill: AnyShapeStyle(Color.white.opacity(0.85))) },
                Choice("Colored") { WavePreview(fill: AnyShapeStyle(Color(red: 0.4, green: 0.85, blue: 0.75))) },
                Choice("Gradient") { WavePreview(fill: AnyShapeStyle(LinearGradient(colors: [.pink, .orange], startPoint: .top, endPoint: .bottom))) },
            ])
            ToggleRow("Use live waveform", $prefs.liveWaveform, info: "Bars follow the music's actual sound. macOS asks once to let Nook record system audio; only the music app's audio is used.")
            if prefs.liveWaveform && live.denied {
                Row(nil) {
                    HStack {
                        Text("System audio access is off").font(.system(size: 12)).foregroundStyle(.orange)
                        Spacer()
                        Button("Open Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
                        }
                    }
                }
            }
            ToggleRow("Disable compact waveform", $prefs.hideCompactWaveform)
            ToggleRow("Disable artwork flip", $prefs.disableArtFlip)
            ToggleRow("Hide while source app is active", $prefs.hideWhileSourceActive, info: "Hides the compact player while Spotify or Music is the frontmost app.")
            ToggleRow("Hide media title extras", $prefs.cleanTitles, info: "Removes extras like (feat. …), - Remastered 2011 and (Live) from titles.")
            Choices($prefs.mediaExtraButton, [
                Choice("Favorite") { Image(systemName: "star.fill").font(.system(size: 14)) },
                Choice("Shuffle") { Image(systemName: "shuffle").font(.system(size: 14)) },
                Choice("Repeat") { Image(systemName: "repeat").font(.system(size: 14)) },
                Choice("Copy") { Image(systemName: "link").font(.system(size: 14)) },
            ], height: 34)
        }
        Section("Source") {
            Row(nil) {
                HStack(spacing: 7) {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                    Text("Automatic").font(.system(size: 13))
                    Text("· whichever is playing").font(.system(size: 12)).foregroundStyle(.tertiary)
                }
            }
            ForEach(["Spotify", "Music"], id: \.self) { app in
                HStack {
                    Text(app).font(.system(size: 13))
                    Spacer()
                    Toggle("", isOn: Binding(get: { prefs.mediaSources.contains(app) },
                                             set: { on in if on { prefs.mediaSources.append(app) } else { prefs.mediaSources.removeAll { $0 == app } } }))
                        .labelsHidden().controlSize(.small)
                }
                .padding(.horizontal, 12).frame(minHeight: 40)
            }
        }
        Section("Extension") {
            ToggleRow("Quick Peek", $prefs.mediaPeek, info: "Briefly shows the song title under the island.")
            ToggleRow("When media changes", $prefs.mediaPeekOnChange, info: "Off: the song title only shows while you hover over the island.")
            SliderRow("Peek duration", $prefs.mediaPeekDuration, 1...10, step: 1, unit: "s")
        }
    }

    @ViewBuilder var calendarPage: some View {
        Card {
            ToggleRow("Calendar", $prefs.calOn, icon: .calendar)
            Row("Calendar access") {
                HStack(spacing: 8) {
                    Text(cal.authorized ? "Granted" : cal.denied ? "Denied" : "Not requested")
                        .foregroundStyle(cal.authorized ? .green : .orange)
                    if !cal.authorized {
                        Button(cal.denied ? "Open Settings" : "Allow Access") {
                            if cal.denied {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                            } else { cal.requestAccess() }
                        }
                    }
                }
            }
            SliderRow("Time before event", $prefs.calLead, 1...30, step: 1, unit: "m")
            ToggleRow("Play sound on calendar event", $prefs.calSound, preview: "Glass")
            ToggleRow("Play hourly chime", $prefs.calHourlyChime, preview: "Purr")
            ToggleRow("Use calendar color", $prefs.calUseColor, info: "Tints the countdown with the event's calendar color.")
            ToggleRow("Disable activity during events", $prefs.calDisableDuringEvents, info: "No event alerts while you're already in another event.")
            ToggleRow("Use event indicators", $prefs.calEventIndicators, info: "Dots under days that have events in the month view.")
            ToggleRow("Always show month view", $prefs.calAlwaysMonth)
            ToggleRow("Show Up Next when expanded", $prefs.calExpanded)
            ToggleRow("Hide all-day events", $prefs.calHideAllDay)
        }
        if cal.authorized && !cal.calendars.isEmpty {
            Section("Calendars") {
                ForEach(cal.calendars) { c in
                    HStack(spacing: 9) {
                        Toggle("", isOn: Binding(
                            get: { !prefs.calDisabled.contains(c.id) },
                            set: { on in
                                if on { prefs.calDisabled.removeAll { $0 == c.id } } else { prefs.calDisabled.append(c.id) }
                                DispatchQueue.main.async { cal.reload() }
                            })).labelsHidden().toggleStyle(.checkbox)
                        Circle().fill(c.color).frame(width: 9, height: 9)
                        Text(c.title).font(.system(size: 13))
                        Text(c.source).font(.system(size: 11)).foregroundStyle(.tertiary)
                        Spacer()
                        Picker("", selection: Binding(get: { prefs.calWhere[c.id, default: 0] },
                                                      set: { prefs.calWhere[c.id] = $0; DispatchQueue.main.async { cal.reload() } })) {
                            Text("Both").tag(0)
                            Text("Island").tag(1)
                            Text("Lock Screen").tag(2)
                        }.labelsHidden().fixedSize().controlSize(.small)
                    }
                    .padding(.horizontal, 12).frame(minHeight: 40)
                }
            }
        }
        Section("Extension") {
            ToggleRow("Quick Peek", $prefs.calOn, info: "Shows upcoming events in the island.")
            ToggleRow("Before event starts", $prefs.calPeekBefore)
            ToggleRow("When event is starting", $prefs.calAlertAtStart)
            SliderRow("Peek duration", $prefs.calDuration, 2...15, step: 1, unit: "s")
            ToggleRow("Use colored calendar indicator", $prefs.calColoredIndicator)
        }
    }

    @ViewBuilder var lockPage: some View {
        Card {
            ToggleRow("Lock Screen", $prefs.lockOn, icon: .lockScreen)
            SliderRow("Keep awake", $prefs.lockKeepAwake, 0...30, step: 1, unit: "m", info: "Keep the display on at the lock screen for this long. 0 uses your normal sleep setting.")
            ToggleRow("Show on screen saver", $prefs.lockShowOnScreenSaver)
            ToggleRow("Play sound on lock", $prefs.lockSoundLock, preview: "Tink")
            ToggleRow("Play sound on unlock", $prefs.lockSoundUnlock, preview: "Pop")
        }
        Section("Widgets") {
            ToggleRow("Show widgets", $prefs.lockWidgets)
            ToggleRow("Battery", $prefs.lwBattery, icon: .battery)
            ToggleRow("Connectivity", $prefs.lwConnectivity, icon: .connectivity)
            ToggleRow("Focus", $prefs.lwFocus, icon: .focus)
            ToggleRow("Calendar", $prefs.lwCalendar, icon: .calendar)
        }
        Card {
            ToggleRow("Now Playing", $prefs.lwMedia, icon: .nowPlaying)
            Row(nil) {
                HStack(spacing: 10) {
                    LockStyleCard(title: "Glass", selected: prefs.lwStyle == 0, glass: true) { prefs.lwStyle = 0 }
                    LockStyleCard(title: "Clear", selected: prefs.lwStyle == 1, glass: false) { prefs.lwStyle = 1 }
                }.padding(.vertical, 6)
            }
            SliderRow("Idle duration", $prefs.lwMediaIdle, 0...60, step: 1, unit: "m", info: "How long the player stays on the lock screen after music pauses.")
            ToggleRow("Show volume control", $prefs.lwVolume)
            SliderRow("Offset tuning", $prefs.lwOffset, -100...100, step: 2, unit: "px", signed: true, info: "Moves the widgets up or down.")
        }
        Section("Allowed Notifications") {
            ToggleRow("Battery", $prefs.lockAllowBattery, icon: .battery)
            ToggleRow("Connectivity", $prefs.lockAllowConnectivity, icon: .connectivity)
            ToggleRow("Focus", $prefs.lockAllowFocus, icon: .focus)
            ToggleRow("Display", $prefs.lockAllowDisplay, icon: .display)
            ToggleRow("Sound", $prefs.lockAllowSound, icon: .sound)
        }
        Note("Widgets appear below the clock on the lock screen, and the island shows a lock while your Mac is locked.")
    }

    @ViewBuilder var permissionsPage: some View {
        Card {
            Row("Accessibility") {
                HStack(spacing: 8) {
                    Text(accessibility() ? "Granted" : "Not granted").foregroundStyle(accessibility() ? .green : .orange)
                    Button("Open Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
            }
            Row("Automation") {
                Button("Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
            }
            Row("System Audio Recording") {
                HStack(spacing: 8) {
                    Text(live.status == .granted ? "Granted" : live.status == .denied ? "Denied" : "Not requested")
                        .foregroundStyle(live.status == .granted ? .green : .orange)
                    if live.status != .granted {
                        Button(live.status == .denied ? "Open Settings" : "Allow Access") {
                            if live.status == .denied {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
                            } else { live.requestPermission() }
                        }
                    }
                }
            }
            Row("Full Disk Access") {
                Button("Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                }
            }
        }
        Note("Accessibility takes over the volume and brightness keys. Automation reads and controls Spotify and Music. System Audio Recording is only for the live waveform. Full Disk Access lets Focus show its name and icon.")
    }

    @ViewBuilder var aboutPage: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.black).frame(width: 96, height: 96)
                NotchShape(topRadius: 5, bottomRadius: 10).fill(Color(white: 0.22)).frame(width: 52, height: 20)
                    .offset(y: -38)
            }
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.12)))
            Text("Nook").font(.system(size: 22, weight: .bold))
            Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.top, 30)
    }
}

// MARK: - Choice cards

struct Choice {
    let title: String
    let preview: AnyView
    init<V: View>(_ title: String, @ViewBuilder preview: () -> V) { self.title = title; self.preview = AnyView(preview()) }
}

/// A row of picture cards for picking one option (bar styles, waveform colors, buttons…).
struct Choices: View {
    @Binding var selection: Int
    let items: [Choice]
    var height: CGFloat = 40
    init(_ selection: Binding<Int>, _ items: [Choice], height: CGFloat = 40) { _selection = selection; self.items = items; self.height = height }
    var body: some View {
        HStack(spacing: 8) {
            ForEach(items.indices, id: \.self) { i in
                Button { selection = i } label: {
                    VStack(spacing: 6) {
                        ZStack { Color.black; items[i].preview.foregroundStyle(.white) }
                            .frame(maxWidth: .infinity).frame(height: height)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(selection == i ? Color.white.opacity(0.85) : .white.opacity(0.1), lineWidth: selection == i ? 2 : 1))
                        Text(items[i].title).font(.system(size: 12, weight: selection == i ? .semibold : .regular))
                            .foregroundStyle(selection == i ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}

struct BarPreview: View {
    let fill: AnyShapeStyle; let glow: Bool
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.18)).frame(width: 70, height: 5)
            Capsule().fill(fill).frame(width: 48, height: 5)
                .shadow(color: glow ? .white.opacity(0.9) : .clear, radius: 4)
        }
    }
}

struct WavePreview: View {
    let fill: AnyShapeStyle
    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<5, id: \.self) { i in Capsule().fill(fill).frame(width: 3, height: [8, 15, 11, 17, 9][i]) }
        }
    }
}

// MARK: - Building blocks

struct IconTile: View {
    let page: Page; let size: CGFloat
    var body: some View {
        Image(systemName: page.icon)
            .font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(page.color.gradient))
            .opacity(page.soon ? 0.5 : 1)
    }
}

struct Card<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        _VariadicView.Tree(DividedLayout()) { content }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.07)))
    }
}

struct DividedLayout: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        VStack(spacing: 0) {
            ForEach(children) { c in
                c
                if c.id != children.last?.id { Divider().opacity(0.35).padding(.leading, 12) }
            }
        }
    }
}

struct Section<C: View>: View {
    let title: String
    @ViewBuilder var content: C
    init(_ title: String, @ViewBuilder content: () -> C) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 6)
            Card { content }
        }
    }
}

struct Row<T: View>: View {
    let title: String?
    @ViewBuilder var trailing: T
    init(_ title: String?, @ViewBuilder trailing: () -> T) { self.title = title; self.trailing = trailing() }
    var body: some View {
        HStack {
            if let title { Text(title).font(.system(size: 13)) ; Spacer() }
            trailing
            if title == nil { Spacer(minLength: 0) }
        }
        .padding(.horizontal, 12).frame(minHeight: 42)
    }
}

struct ToggleRow: View {
    let title: String; @Binding var on: Bool; var icon: Page?; var info: String?; var preview: String?
    init(_ t: String, _ b: Binding<Bool>, icon: Page? = nil, info: String? = nil, preview: String? = nil) {
        title = t; _on = b; self.icon = icon; self.info = info; self.preview = preview
    }
    var body: some View {
        HStack(spacing: 7) {
            if let icon { Image(systemName: icon.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
            Text(title).font(.system(size: 13))
            if let info { Image(systemName: "info.circle.fill").font(.system(size: 11)).foregroundStyle(.tertiary).help(info) }
            if let preview {
                Button { NSSound(named: preview)?.play() } label: {
                    Image(systemName: "play.circle.fill").font(.system(size: 12)).foregroundStyle(.tertiary)
                }.buttonStyle(.plain).help("Preview sound")
            }
            Spacer()
            Toggle("", isOn: $on).labelsHidden().controlSize(.small)
        }
        .padding(.horizontal, 12).frame(minHeight: 42)
    }
}

struct SliderRow: View {
    let title: String; @Binding var value: Double; let range: ClosedRange<Double>
    let step: Double; let unit: String; var signed = false; var info: String?
    init(_ t: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, step: Double, unit: String, signed: Bool = false, info: String? = nil) {
        title = t; _value = v; range = r; self.step = step; self.unit = unit; self.signed = signed; self.info = info
    }
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 7) {
                Text(title).font(.system(size: 13))
                if let info { Image(systemName: "info.circle.fill").font(.system(size: 11)).foregroundStyle(.tertiary).help(info) }
                Spacer()
                Text(label).font(.system(size: 11, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
            }
            Slider(value: Binding(get: { value }, set: { value = ($0 / step).rounded() * step }), in: range).controlSize(.small)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
    var label: String {
        let s = step < 1 ? String(format: "%.1f", value) : String(Int(value.rounded()))
        return (signed && value > 0 ? "+" : "") + s + " " + unit
    }
}

struct StyleCard: View {
    let title: String; let selected: Bool; let colors: [Color]; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black)
                    .frame(width: 120, height: 34)
                    .overlay(HStack(spacing: 2) {
                        ForEach(0..<5, id: \.self) { i in Capsule().fill(colors[0]).frame(width: 2.5, height: [8, 14, 10, 16, 7][i]) }
                    })
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(selected ? Color.accentColor : .white.opacity(0.1), lineWidth: selected ? 2 : 1))
                Text(title).font(.system(size: 12, weight: selected ? .semibold : .regular)).foregroundStyle(selected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
    }
}

struct Note: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 6)
    }
}

struct VisualEffect: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView(); v.material = material; v.blendingMode = .behindWindow; v.state = .active; return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

struct LockStyleCard: View {
    let title: String; let selected: Bool; let glass: Bool; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.3, green: 0.35, blue: 0.5), Color(red: 0.55, green: 0.45, blue: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Capsule().fill(glass ? Color.white.opacity(0.28) : Color.black.opacity(0.3))
                        .overlay(Capsule().stroke(.white.opacity(glass ? 0.35 : 0.12)))
                        .frame(width: 92, height: 18)
                }
                .frame(width: 120, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(selected ? Color.accentColor : .white.opacity(0.1), lineWidth: selected ? 2 : 1))
                Text(title).font(.system(size: 12, weight: selected ? .semibold : .regular)).foregroundStyle(selected ? .primary : .secondary)
            }
        }.buttonStyle(.plain)
    }
}

struct IslandStyleCard: View {
    let title: String; let selected: Bool; let pill: Bool; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.3, green: 0.35, blue: 0.5), Color(red: 0.55, green: 0.45, blue: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Rectangle().fill(.white.opacity(0.18)).frame(height: 10)
                    NotchShape(topRadius: pill ? 0 : 4, bottomRadius: pill ? 8 : 5, pill: pill)
                        .fill(Color.black)
                        .frame(width: pill ? 74 : 82, height: pill ? 16 : 18)
                        .padding(.top, pill ? 3 : 0)
                        .overlay(HStack {
                            Circle().fill(.white.opacity(0.75)).frame(width: 7, height: 7)
                            Spacer()
                            Capsule().fill(Color(red: 0.36, green: 0.8, blue: 0.53)).frame(width: 16, height: 3)
                        }.padding(.horizontal, pill ? 7 : 9))
                }
                .frame(width: 140, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(selected ? Color.accentColor : .white.opacity(0.1), lineWidth: selected ? 2 : 1))
                Text(title).font(.system(size: 12, weight: selected ? .semibold : .regular)).foregroundStyle(selected ? .primary : .secondary)
            }
        }.buttonStyle(.plain)
    }
}


// MARK: Agents
struct AgentsPage: View {
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var agents = AgentSource.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Card {
                ToggleRow("Agents", $prefs.agentsOn, icon: .agents)
                SliderRow("Duration", $prefs.agentsDuration, 1...10, step: 0.5, unit: "s")
                ToggleRow("Show running agents", $prefs.agentsShowRunning, info: "A small spinner and count while an agent is working and nothing else is showing.")
                ToggleRow("Details on hover", $prefs.agentsHoverDetails, info: "Hover the island to see how long an agent has been working, its task list, or the question it's waiting on.")
                ToggleRow("Spending on hover", $prefs.agentsUsageOnHover, info: "Hover the island to see today's AI cost and where this month is heading.")
                ToggleRow("Play sound when done", $prefs.agentsSound, preview: "Glass")
                ToggleRow("Claude Code", $prefs.agentsClaude)
                ToggleRow("Codex", $prefs.agentsCodex)
            }
            Note("Shows when Claude Code or Codex finishes a task, and how much they've used. Nook reads the logs Claude Code and Codex already keep on this Mac; nothing leaves your computer.")

            SpendingCard()

            ForEach(AgentTool.allCases) { tool in usage(tool) }

            VStack(alignment: .leading, spacing: 8) {
                Section("Token pricing") {
                    HStack {
                        Text("Per 1M tokens").foregroundStyle(.secondary)
                        Spacer()
                        Group { Text("Input"); Text("Cached"); Text("Output") }
                            .frame(width: 62, alignment: .trailing).foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 7)
                    ForEach(Price.listed, id: \.0) { name, p in
                        HStack {
                            Text(name)
                            Spacer()
                            Group { Text(AgentFormat.price(p.input)); Text(AgentFormat.price(p.cacheRead)); Text(AgentFormat.price(p.output)) }
                                .frame(width: 62, alignment: .trailing).monospacedDigit()
                        }
                        .font(.system(size: 13)).padding(.horizontal, 12).padding(.vertical, 7)
                    }
                }
                Note("Costs are what the same tokens would cost on the pay-as-you-go API, so they're estimates if you're on a Claude or ChatGPT plan. Claude cache writes count at 1.25× input (5 min) or 2× (1 hour); fast mode doubles the price.")
            }
        }
    }

    @ViewBuilder func usage(_ tool: AgentTool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !agents.installed.contains(tool) {
                Section(tool.rawValue) { Row("Not found on this Mac") { EmptyView() } }
            } else {
                Section(tool.rawValue) {
                    if tool == .codex {
                        limitRow("5-hour limit", agents.codexLimits.primary)
                        limitRow("Weekly limit", agents.codexLimits.weekly)
                    }
                    Row("Running now") {
                        Text("\(agents.running[tool] ?? 0)").monospacedDigit()
                            .foregroundStyle((agents.running[tool] ?? 0) > 0 ? .green : .secondary)
                    }
                    totals("Today", agents.total(tool, week: false))
                    totals("Last 7 days", agents.total(tool, week: true))
                    ForEach(agents.week[tool, default: [:]].sorted { $0.value.tokens > $1.value.tokens }, id: \.key) { model, t in
                        HStack {
                            Text(AgentFormat.model(model)).foregroundStyle(.secondary)
                            Spacer()
                            Text(AgentFormat.tokens(t.tokens)).monospacedDigit().foregroundStyle(.secondary)
                            Text(t.priced ? AgentFormat.cost(t.cost) : "—").monospacedDigit().frame(width: 64, alignment: .trailing)
                        }
                        .font(.system(size: 12)).padding(.horizontal, 12).padding(.vertical, 6)
                    }
                }
                if tool == .claude {
                    Note("Claude Code doesn't save plan limits locally, so only tokens and cost are shown.")
                } else if let plan = agents.codexPlan {
                    Note("ChatGPT \(plan.capitalized) plan. Limits update whenever Codex runs.")
                }
            }
        }
    }

    func totals(_ title: String, _ t: Tally) -> some View {
        Row(title) {
            HStack(spacing: 10) {
                Text("\(AgentFormat.tokens(t.tokens)) tokens").foregroundStyle(.secondary)
                Text(AgentFormat.cost(t.cost)).fontWeight(.semibold).frame(minWidth: 64, alignment: .trailing)
            }
            .monospacedDigit()
        }
    }

    func limitRow(_ title: String, _ l: UsageLimit?) -> some View {
        Row(title) {
            if let l {
                HStack(spacing: 10) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(AgentFormat.resets(l.resetsAt)).font(.system(size: 11)).foregroundStyle(.secondary)
                        if let o = l.outlook() {
                            Text(o.runsOut.map { "runs out in \(AgentFormat.when($0))" } ?? "on pace for \(Int(o.atReset.rounded()))%")
                                .font(.system(size: 10, weight: o.runsOut == nil ? .regular : .semibold))
                                .foregroundStyle(o.runsOut == nil ? Color.secondary : Color.orange)
                        }
                    }
                    Capsule().fill(Color.white.opacity(0.1)).frame(width: 90, height: 6)
                        .overlay(alignment: .leading) {
                            Capsule().fill(l.current >= 90 ? Color.red : l.current >= 70 ? .orange : .green)
                                .frame(width: max(6, 90 * min(1, l.current / 100)), height: 6)
                        }
                    Text("\(Int(l.current.rounded()))%").monospacedDigit().frame(width: 38, alignment: .trailing)
                }
            } else {
                Text("No data yet").foregroundStyle(.secondary)
            }
        }
    }
}

/// 30-day spending chart with a forecast, for one tool or both.
struct SpendingCard: View {
    @ObservedObject var agents = AgentSource.shared
    @StateObject private var pick = Box<Int>(0)          // 0 both, 1 Claude, 2 Codex
    @StateObject private var hover = Box<Date?>(nil)

    var tool: AgentTool? { pick.v == 1 ? .claude : pick.v == 2 ? .codex : nil }

    var body: some View {
        let f = agents.forecast(tool)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Spending").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 6)
                Spacer()
                Picker("", selection: $pick.v) {
                    Text("Both").tag(0); Text("Claude").tag(1); Text("Codex").tag(2)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
            }
            Card {
                chart.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8)
                Row("Today") {
                    HStack(spacing: 10) {
                        if f.pace > 0 { Text("heading for \(AgentFormat.cost(f.todayProjected))").foregroundStyle(.secondary) }
                        Text(AgentFormat.cost(f.today)).fontWeight(.semibold).frame(minWidth: 64, alignment: .trailing)
                    }.monospacedDigit()
                }
                Row("Daily average") {
                    HStack(spacing: 10) {
                        if f.trend != 0 {
                            Text("\(f.trend > 0 ? "▲" : "▼") \(Int(abs(f.trend * 100).rounded()))% vs last week")
                                .font(.system(size: 11)).foregroundStyle(f.trend > 0 ? Color.orange : Color.green)
                        }
                        Text(f.paceDays > 0 ? AgentFormat.cost(f.pace) : "—").fontWeight(.semibold).frame(minWidth: 64, alignment: .trailing)
                    }.monospacedDigit()
                }
                Row("This month") {
                    HStack(spacing: 10) {
                        Text("\(AgentFormat.cost(f.monthSoFar)) so far").foregroundStyle(.secondary)
                        Text("≈ \(AgentFormat.cost(f.monthProjected))").fontWeight(.semibold).frame(minWidth: 64, alignment: .trailing)
                    }.monospacedDigit()
                }
                Row("Last 30 days") {
                    Text(AgentFormat.cost(f.last30)).fontWeight(.semibold).monospacedDigit().frame(minWidth: 64, alignment: .trailing)
                }
            }
            Note("“≈” is a forecast: this month so far plus your average day over the last week for the days left. Costs are API-price estimates.")
        }
    }

    var chart: some View {
        let days = agents.lastDays(30)
        let values = days.map { agents.day($0, tool) }
        let top = max(values.map(\.cost).max() ?? 0, 0.01)
        let shown = hover.v.flatMap { d in days.firstIndex(of: d) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let i = shown {
                    Text(days[i], format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    Spacer()
                    Text("\(AgentFormat.tokens(values[i].tokens)) tokens · \(AgentFormat.cost(values[i].cost))").monospacedDigit()
                } else {
                    Text("Last 30 days"); Spacer(); Text("peak \(AgentFormat.cost(top))").monospacedDigit()
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                    bar(d, top: top, highlighted: shown == i, today: i == days.count - 1)
                }
            }
            .frame(height: 90)
            HStack {
                Text(days[0], format: .dateTime.month(.abbreviated).day()); Spacer(); Text("Today")
            }
            .font(.system(size: 10)).foregroundStyle(.tertiary)
        }
    }

    func bar(_ d: Date, top: Double, highlighted: Bool, today: Bool) -> some View {
        let parts: [(AgentTool, Double)] = (tool.map { [$0] } ?? AgentTool.allCases).map { ($0, agents.day(d, $0).cost) }
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            ForEach(parts.reversed(), id: \.0) { t, c in
                Rectangle().fill(t.tint.opacity(highlighted || hover.v == nil ? 1 : 0.55))
                    .frame(height: c > 0 ? max(2, 90 * c / top) : 0)
            }
            if parts.allSatisfy({ $0.1 == 0 }) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 2) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
        .overlay(alignment: .bottom) { if today { Rectangle().fill(Color.white.opacity(0.5)).frame(height: 1).offset(y: 3) } }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hover.v = d } else if hover.v == d { hover.v = nil }
        }
    }
}
