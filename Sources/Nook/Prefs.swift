import Foundation
import Combine
import SwiftUI

/// All user settings, persisted to UserDefaults. Each setting is one declaration
/// with its default, plus an entry in the matching key-path table below.
@MainActor
final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d = UserDefaults.standard
    private var bag: AnyCancellable?

    // General
    @Published var islandStyle: Int = 0
    @Published var launchAtLogin: Bool = false
    @Published var hideInFullscreen: Bool = true
    @Published var hideInMissionControl: Bool = true
    @Published var hideWhileGaming: Bool = false
    @Published var hideFromCapture: Bool = false
    @Published var forceSimulatedNotch: Bool = false
    @Published var idleActivity: Int = 0
    @Published var contrastOutline: Bool = true
    @Published var progressiveBlur: Bool = true
    @Published var haptics: Bool = true
    @Published var allowExpand: Bool = false
    @Published var expandOnHover: Bool = false
    @Published var hoverDelay: Double = 0.3
    @Published var naturalMovement: Bool = false
    @Published var swipeToggleOpen: Bool = true
    @Published var swipeCycleActivity: Bool = true
    @Published var swipeDismissActivity: Bool = true
    @Published var swipeSkipMedia: Bool = true
    @Published var notchWidthOffset: Double = 0
    @Published var notchHeightOffset: Double = 0
    @Published var islandGap: Double = 5
    // Menu Bar
    @Published var mbOn: Bool = false
    @Published var mbShowOnHover: Bool = false
    @Published var mbHoverDelay: Double = 0.3
    @Published var mbShowOnClick: Bool = true
    @Published var mbShowOnScroll: Bool = false
    @Published var mbAutoRehide: Bool = true
    @Published var mbRehideDelay: Double = 15
    @Published var mbAlwaysHidden: Bool = false
    @Published var mbShowDividers: Bool = true
    @Published var mbHotkey: Bool = true
    @Published var mbHiddenKeys: [String] = []
    // Battery
    @Published var batteryOn: Bool = true
    @Published var batteryDuration: Double = 3
    @Published var notifyLowPower: Bool = true
    @Published var warnLowBattery: Bool = true
    @Published var lowBatteryThreshold: Double = 10
    @Published var lowBatterySound: Bool = true
    @Published var batteryHideLabel: Bool = false
    @Published var batteryHidePercent: Bool = false
    // Connectivity
    @Published var btOn: Bool = true
    @Published var btDuration: Double = 3
    @Published var btShowDisconnect: Bool = true
    @Published var btShowBattery: Bool = true
    @Published var btHideLabel: Bool = false
    @Published var btAudioOnly: Bool = false
    @Published var btWarnLow: Bool = true
    @Published var btLowThreshold: Double = 20
    @Published var btLowSound: Bool = true
    @Published var btIconStyle: Int = 0
    // Focus
    @Published var focusOn: Bool = true
    @Published var focusDuration: Double = 2.5
    @Published var focusShowOff: Bool = true
    @Published var focusHideLabel: Bool = false
    @Published var focusSleepSound: Bool = false
    @Published var focusReplaceWaveform: Bool = false
    @Published var focusAllowBattery: Bool = true
    @Published var focusAllowConnectivity: Bool = true
    @Published var focusAllowDisplay: Bool = true
    @Published var focusAllowSound: Bool = true
    // Display
    @Published var displayOn: Bool = true
    @Published var displayDuration: Double = 1.5
    @Published var displayStyle: Int = 2
    @Published var displayShowPercent: Bool = false
    @Published var displayHideLabel: Bool = false
    @Published var displayAnim: Int = 1
    // Sound
    @Published var soundOn: Bool = true
    @Published var soundDuration: Double = 1.5
    @Published var soundStyle: Int = 2
    @Published var soundShowPercent: Bool = false
    @Published var soundHideLabel: Bool = false
    @Published var soundAnim: Int = 1
    @Published var soundDeviceIcon: Bool = true
    // Now Playing
    @Published var mediaOn: Bool = true
    @Published var mediaIdle: Double = 3
    @Published var mediaBadge: Int = 1
    @Published var waveStyle: Int = 0
    @Published var liveWaveform: Bool = false
    @Published var hideCompactWaveform: Bool = false
    @Published var disableArtFlip: Bool = false
    @Published var hideWhileSourceActive: Bool = false
    @Published var cleanTitles: Bool = false
    @Published var mediaExtraButton: Int = 1
    @Published var mediaSources: [String] = ["Spotify","Music"]
    @Published var mediaPeek: Bool = true
    @Published var mediaPeekOnChange: Bool = false
    @Published var mediaPeekDuration: Double = 3
    // Calendar
    @Published var calOn: Bool = true
    @Published var calLead: Double = 5
    @Published var calPeekBefore: Bool = true
    @Published var calAlertAtStart: Bool = true
    @Published var calDuration: Double = 4
    @Published var calSound: Bool = true
    @Published var calHourlyChime: Bool = false
    @Published var calUseColor: Bool = true
    @Published var calDisableDuringEvents: Bool = false
    @Published var calEventIndicators: Bool = true
    @Published var calAlwaysMonth: Bool = false
    @Published var calExpanded: Bool = true
    @Published var calHideAllDay: Bool = false
    @Published var calColoredIndicator: Bool = true
    @Published var calDisabled: [String] = []
    @Published var calWhere: [String:Int] = [:]
    // Lock Screen
    @Published var lockOn: Bool = true
    @Published var lockKeepAwake: Double = 0
    @Published var lockShowOnScreenSaver: Bool = false
    @Published var lockSoundLock: Bool = false
    @Published var lockSoundUnlock: Bool = true
    @Published var lockWidgets: Bool = true
    @Published var lwBattery: Bool = true
    @Published var lwConnectivity: Bool = true
    @Published var lwFocus: Bool = true
    @Published var lwCalendar: Bool = false
    @Published var lwMedia: Bool = true
    @Published var lwStyle: Int = 0
    @Published var lwMediaIdle: Double = 10
    @Published var lwVolume: Bool = false
    @Published var lwOffset: Double = 0
    @Published var lockAllowBattery: Bool = true
    @Published var lockAllowConnectivity: Bool = true
    @Published var lockAllowFocus: Bool = true
    @Published var lockAllowDisplay: Bool = true
    @Published var lockAllowSound: Bool = true

    private static let bools: [(String, ReferenceWritableKeyPath<Prefs, Bool>)] = [
        ("launchAtLogin", \.launchAtLogin),
        ("hideInFullscreen", \.hideInFullscreen),
        ("hideInMissionControl", \.hideInMissionControl),
        ("hideWhileGaming", \.hideWhileGaming),
        ("hideFromCapture", \.hideFromCapture),
        ("forceSimulatedNotch", \.forceSimulatedNotch),
        ("contrastOutline", \.contrastOutline),
        ("progressiveBlur", \.progressiveBlur),
        ("haptics", \.haptics),
        ("allowExpand", \.allowExpand),
        ("mbOn", \.mbOn), ("mbShowOnHover", \.mbShowOnHover), ("mbShowOnClick", \.mbShowOnClick), ("mbShowOnScroll", \.mbShowOnScroll),
        ("mbAutoRehide", \.mbAutoRehide), ("mbAlwaysHidden", \.mbAlwaysHidden), ("mbShowDividers", \.mbShowDividers), ("mbHotkey", \.mbHotkey),
        ("expandOnHover", \.expandOnHover),
        ("naturalMovement", \.naturalMovement),
        ("swipeToggleOpen", \.swipeToggleOpen),
        ("swipeCycleActivity", \.swipeCycleActivity),
        ("swipeDismissActivity", \.swipeDismissActivity),
        ("swipeSkipMedia", \.swipeSkipMedia),
        ("batteryOn", \.batteryOn),
        ("notifyLowPower", \.notifyLowPower),
        ("warnLowBattery", \.warnLowBattery),
        ("lowBatterySound", \.lowBatterySound),
        ("batteryHideLabel", \.batteryHideLabel),
        ("batteryHidePercent", \.batteryHidePercent),
        ("btOn", \.btOn),
        ("btShowDisconnect", \.btShowDisconnect),
        ("btShowBattery", \.btShowBattery),
        ("btHideLabel", \.btHideLabel),
        ("btAudioOnly", \.btAudioOnly),
        ("btWarnLow", \.btWarnLow),
        ("btLowSound", \.btLowSound),
        ("focusOn", \.focusOn),
        ("focusShowOff", \.focusShowOff),
        ("focusHideLabel", \.focusHideLabel),
        ("focusSleepSound", \.focusSleepSound),
        ("focusReplaceWaveform", \.focusReplaceWaveform),
        ("focusAllowBattery", \.focusAllowBattery),
        ("focusAllowConnectivity", \.focusAllowConnectivity),
        ("focusAllowDisplay", \.focusAllowDisplay),
        ("focusAllowSound", \.focusAllowSound),
        ("displayOn", \.displayOn),
        ("displayShowPercent", \.displayShowPercent),
        ("displayHideLabel", \.displayHideLabel),
        ("soundOn", \.soundOn),
        ("soundShowPercent", \.soundShowPercent),
        ("soundHideLabel", \.soundHideLabel),
        ("soundDeviceIcon", \.soundDeviceIcon),
        ("mediaOn", \.mediaOn),
        ("liveWaveform", \.liveWaveform),
        ("hideCompactWaveform", \.hideCompactWaveform),
        ("disableArtFlip", \.disableArtFlip),
        ("hideWhileSourceActive", \.hideWhileSourceActive),
        ("cleanTitles", \.cleanTitles),
        ("mediaPeek", \.mediaPeek),
        ("mediaPeekOnChange", \.mediaPeekOnChange),
        ("calOn", \.calOn),
        ("calPeekBefore", \.calPeekBefore),
        ("calAlertAtStart", \.calAlertAtStart),
        ("calSound", \.calSound),
        ("calHourlyChime", \.calHourlyChime),
        ("calUseColor", \.calUseColor),
        ("calDisableDuringEvents", \.calDisableDuringEvents),
        ("calEventIndicators", \.calEventIndicators),
        ("calAlwaysMonth", \.calAlwaysMonth),
        ("calExpanded", \.calExpanded),
        ("calHideAllDay", \.calHideAllDay),
        ("calColoredIndicator", \.calColoredIndicator),
        ("lockOn", \.lockOn),
        ("lockShowOnScreenSaver", \.lockShowOnScreenSaver),
        ("lockSoundLock", \.lockSoundLock),
        ("lockSoundUnlock", \.lockSoundUnlock),
        ("lockWidgets", \.lockWidgets),
        ("lwBattery", \.lwBattery),
        ("lwConnectivity", \.lwConnectivity),
        ("lwFocus", \.lwFocus),
        ("lwCalendar", \.lwCalendar),
        ("lwMedia", \.lwMedia),
        ("lwVolume", \.lwVolume),
        ("lockAllowBattery", \.lockAllowBattery),
        ("lockAllowConnectivity", \.lockAllowConnectivity),
        ("lockAllowFocus", \.lockAllowFocus),
        ("lockAllowDisplay", \.lockAllowDisplay),
        ("lockAllowSound", \.lockAllowSound)]
    private static let doubles: [(String, ReferenceWritableKeyPath<Prefs, Double>)] = [
        ("hoverDelay", \.hoverDelay),
        ("notchWidthOffset", \.notchWidthOffset),
        ("notchHeightOffset", \.notchHeightOffset),
        ("islandGap", \.islandGap), ("mbHoverDelay", \.mbHoverDelay), ("mbRehideDelay", \.mbRehideDelay),
        ("batteryDuration", \.batteryDuration),
        ("lowBatteryThreshold", \.lowBatteryThreshold),
        ("btDuration", \.btDuration),
        ("btLowThreshold", \.btLowThreshold),
        ("focusDuration", \.focusDuration),
        ("displayDuration", \.displayDuration),
        ("soundDuration", \.soundDuration),
        ("mediaIdle", \.mediaIdle),
        ("mediaPeekDuration", \.mediaPeekDuration),
        ("calLead", \.calLead),
        ("calDuration", \.calDuration),
        ("lockKeepAwake", \.lockKeepAwake),
        ("lwMediaIdle", \.lwMediaIdle),
        ("lwOffset", \.lwOffset)]
    private static let ints: [(String, ReferenceWritableKeyPath<Prefs, Int>)] = [
        ("islandStyle", \.islandStyle),
        ("idleActivity", \.idleActivity),
        ("btIconStyle", \.btIconStyle),
        ("displayStyle", \.displayStyle),
        ("displayAnim", \.displayAnim),
        ("soundStyle", \.soundStyle),
        ("soundAnim", \.soundAnim),
        ("mediaBadge", \.mediaBadge),
        ("waveStyle", \.waveStyle),
        ("mediaExtraButton", \.mediaExtraButton),
        ("lwStyle", \.lwStyle)]
    private static let lists: [(String, ReferenceWritableKeyPath<Prefs, [String]>)] = [
        ("mediaSources", \.mediaSources),
        ("calDisabled", \.calDisabled),
        ("mbHiddenKeys", \.mbHiddenKeys)]
    private static let maps: [(String, ReferenceWritableKeyPath<Prefs, [String:Int]>)] = [
        ("calWhere", \.calWhere)]

    private init() {
        let ud = UserDefaults.standard
        for (k, kp) in Self.bools { if let v = ud.object(forKey: k) as? Bool { self[keyPath: kp] = v } }
        for (k, kp) in Self.doubles { if let v = ud.object(forKey: k) as? Double { self[keyPath: kp] = v } }
        for (k, kp) in Self.ints { if let v = ud.object(forKey: k) as? Int { self[keyPath: kp] = v } }
        for (k, kp) in Self.lists { if let v = ud.stringArray(forKey: k) { self[keyPath: kp] = v } }
        for (k, kp) in Self.maps { if let v = ud.dictionary(forKey: k) as? [String: Int] { self[keyPath: kp] = v } }
        // migrate: the old "hide when paused" switch maps to idle activity "None"
        if ud.object(forKey: "idleActivity") == nil, ud.bool(forKey: "mediaHideWhenPaused") { idleActivity = 1 }
        bag = objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.save() } }
        }
    }

    private func save() {
        for (k, kp) in Self.bools { d.set(self[keyPath: kp], forKey: k) }
        for (k, kp) in Self.doubles { d.set(self[keyPath: kp], forKey: k) }
        for (k, kp) in Self.ints { d.set(self[keyPath: kp], forKey: k) }
        for (k, kp) in Self.lists { d.set(self[keyPath: kp], forKey: k) }
        for (k, kp) in Self.maps { d.set(self[keyPath: kp], forKey: k) }
    }

    /// Animation for the Display / Sound bars: Smooth, Fast or Instant.
    static func barAnimation(_ i: Int) -> Animation? {
        switch i { case 0: return .spring(response: 0.45, dampingFraction: 0.85); case 1: return .spring(response: 0.2, dampingFraction: 0.9); default: return nil }
    }
}
