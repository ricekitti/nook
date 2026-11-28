import Foundation
import Intents
import SwiftUI
import AppKit
import ApplicationServices

struct FocusState: Equatable {
    var active: Bool
    var name: String
    var symbol: String
    var color: Color
}

/// Detects Focus changes. With Full Disk Access it reads the Focus name, icon and color
/// from macOS's Focus database; without it, it uses the public Focus status API (on/off only).
@MainActor
final class FocusSource: ObservableObject {
    static let shared = FocusSource()
    @Published private(set) var state = FocusState(active: false, name: "Focus", symbol: "moon.fill", color: .indigo)
    @Published private(set) var detailed = false      // true when the Focus database is readable
    @Published private(set) var authorized = false
    var onChange: ((FocusState) -> Void)?
    private var timer: Timer?
    private var started = false
    private let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/DoNotDisturb/DB")

    func start() {
        let c = INFocusStatusCenter.default
        authorized = c.authorizationStatus == .authorized
        if c.authorizationStatus == .notDetermined {
            c.requestAuthorization { st in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    self.authorized = st == .authorized
                    nookLog("focus auth=\(st.rawValue)")
                } }
            }
        }
        poll()
        started = true
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.donotdisturb.state.changed"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    private var lastPublic: Bool??
    private var dumped = false

    /// While a Focus is on, Control Center shows a Focus item in the menu bar. Nook has
    /// Accessibility access, so it can read that item (and its name) directly.
    private func readMenuBar() -> FocusState? {
        var bar: CFTypeRef?
        var err = AXError.noValue
        var app = AXUIElementCreateSystemWide()
        for id in ["com.apple.controlcenter", "com.apple.systemuiserver"] {
            guard let p = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { continue }
            app = AXUIElementCreateApplication(p.processIdentifier)
            err = AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &bar)
            if !dumped { nookLog("extras \(id) err=\(err.rawValue)") }
            if err == .success, bar != nil { break }
        }
        if err != .success || bar == nil {
            if !dumped {
                dumped = true
                var names: CFArray?
                AXUIElementCopyAttributeNames(app, &names)
                nookLog("cc extras err=\(err.rawValue) attrs=\((names as? [String]) ?? [])")
                var kids: CFTypeRef?
                AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &kids)
                for k in (kids as? [AXUIElement]) ?? [] {
                    var role: CFTypeRef?; AXUIElementCopyAttributeValue(k, kAXRoleAttribute as CFString, &role)
                    nookLog("cc child role=\(role as? String ?? "?")")
                }
            }
            return nil
        }
        var kids: CFTypeRef?
        AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
        let items = (kids as? [AXUIElement]) ?? []
        func str(_ e: AXUIElement, _ a: String) -> String {
            var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, a as CFString, &v); return v as? String ?? ""
        }
        if !dumped {
            dumped = true
            for it in items { nookLog("cc item id=\(str(it, "AXIdentifier")) desc=\(str(it, kAXDescriptionAttribute)) title=\(str(it, kAXTitleAttribute))") }
        }
        for it in items {
            let id = str(it, "AXIdentifier")
            guard id.lowercased().contains("focus") else { continue }
            var name = str(it, kAXDescriptionAttribute)
            if name.isEmpty || name.lowercased() == "focus" { name = str(it, kAXTitleAttribute) }
            if name.isEmpty { name = "Focus" }
            return FocusState(active: true, name: name, symbol: Self.symbol(for: name), color: Self.tint(for: name))
        }
        return FocusState(active: false, name: state.name, symbol: state.symbol, color: state.color)
    }

    static func symbol(for name: String) -> String {
        let n = name.lowercased()
        if n.contains("sleep") { return "bed.double.fill" }
        if n.contains("work") { return "person.lanyardcard.fill" }
        if n.contains("personal") { return "person.fill" }
        if n.contains("driv") { return "car.fill" }
        if n.contains("fitness") || n.contains("workout") { return "figure.run" }
        if n.contains("gaming") { return "gamecontroller.fill" }
        if n.contains("reading") { return "book.fill" }
        if n.contains("mindful") { return "brain.head.profile" }
        return "moon.fill"
    }
    static func tint(for name: String) -> Color {
        let n = name.lowercased()
        if n.contains("sleep") { return .mint }
        if n.contains("work") { return .teal }
        if n.contains("personal") { return .purple }
        if n.contains("driv") || n.contains("reading") { return .orange }
        if n.contains("fitness") { return .green }
        if n.contains("gaming") { return .blue }
        return .indigo
    }

    func poll() {
        let pub = INFocusStatusCenter.default.focusStatus.isFocused
        if lastPublic == nil || lastPublic! != pub { lastPublic = pub; nookLog("focus public isFocused=\(String(describing: pub))") }
        let new = readDatabase() ?? (AXIsProcessTrusted() ? readMenuBar() : nil) ?? readPublic()
        guard let new, new != state else { return }
        let wasActive = state.active
        state = new
        if started, new.active != wasActive || new.active { onChange?(new) }
    }

    private func readPublic() -> FocusState? {
        guard let f = INFocusStatusCenter.default.focusStatus.isFocused else { return nil }
        return FocusState(active: f, name: f ? "Focus" : state.name, symbol: f ? "moon.fill" : state.symbol, color: .indigo)
    }

    private func readDatabase() -> FocusState? {
        guard let a = try? Data(contentsOf: dir.appendingPathComponent("Assertions.json")),
              let aj = try? JSONSerialization.jsonObject(with: a) as? [String: Any] else { detailed = false; return nil }
        detailed = true
        let records = ((aj["data"] as? [[String: Any]])?.first?["storeAssertionRecords"] as? [[String: Any]]) ?? []
        guard let rec = records.last,
              let details = rec["assertionDetails"] as? [String: Any],
              let modeID = details["assertionDetailsModeIdentifier"] as? String else {
            return FocusState(active: false, name: state.name, symbol: state.symbol, color: state.color)
        }
        var name = "Focus", symbol = "moon.fill", color = Color.indigo
        if let m = try? Data(contentsOf: dir.appendingPathComponent("ModeConfigurations.json")),
           let mj = try? JSONSerialization.jsonObject(with: m) as? [String: Any],
           let confs = (mj["data"] as? [[String: Any]])?.first?["modeConfigurations"] as? [String: Any],
           let conf = confs[modeID] as? [String: Any], let mode = conf["mode"] as? [String: Any] {
            name = mode["name"] as? String ?? name
            symbol = mode["symbolImageName"] as? String ?? symbol
            color = Self.color(mode["tintColorName"] as? String)
        }
        return FocusState(active: true, name: name, symbol: symbol, color: color)
    }

    static func color(_ n: String?) -> Color {
        switch n ?? "" {
        case "systemPurpleColor": return .purple
        case "systemBlueColor": return .blue
        case "systemTealColor": return .teal
        case "systemCyanColor": return .cyan
        case "systemMintColor": return .mint
        case "systemGreenColor": return .green
        case "systemYellowColor": return .yellow
        case "systemOrangeColor": return .orange
        case "systemRedColor": return .red
        case "systemPinkColor": return .pink
        case "systemBrownColor": return .brown
        case "systemGrayColor": return .gray
        default: return .indigo
        }
    }
}
