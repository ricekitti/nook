import AppKit
import Carbon.HIToolbox

/// Hides chosen menu bar icons (macOS 26+ / notch Macs).
///
/// MenuBarAgent lays icons out from the right and hides the first third-party icon that doesn't
/// fit beside the notch, plus every third-party icon left of it; those then live behind macOS's
/// own « "Show Hidden Menu Bar Items" button. Nook puts an invisible divider just left of its
/// capsule icon and makes it too wide to fit, so every icon you choose (⌘-dragged left of the
/// capsule for you) ends up behind that « button. Showing them uses macOS's own panel.
@MainActor
final class MenuBarManager: NSObject, ObservableObject {
    static let shared = MenuBarManager()
    private let prefs = Prefs.shared

    struct Entry: Identifiable, Hashable {
        var id: String { key }
        let key: String        // MenuBarAgent key, e.g. "status:com.app.id::Item-0"
        let name: String
        let bundleID: String?
    }
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var arranging = false

    /// Nook's capsule icon: everything left of it is hidden. Left-click reveals the hidden icons
    /// inline, right-click opens Nook's menu.
    var anchor: NSStatusItem? {
        didSet {
            anchor?.button?.setAccessibilityTitle("NookIcon")
            anchor?.button?.target = self
            anchor?.button?.action = #selector(anchorClicked)
            anchor?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }
    /// Nook's menu (Settings, Quit…), shown on right-click.
    var nookMenu: NSMenu?
    @Published private(set) var revealed = false
    private var rehideAt: Date?
    private var divider: NSStatusItem?
    private var hoverSince: Date?
    private var hoverFired = false
    private var monitors: [Any] = []
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    private let dividerName = "nook.mb4.divider"
    private static let bundle = Bundle.main.bundleIdentifier ?? "local.nook.island"
    private var anchorKey: String { "status:\(Self.bundle)::Item-0" }
    private var dividerKey: String { "status:\(Self.bundle)::\(dividerName)" }

    // MARK: setup
    func apply() {
        if prefs.mbOn { install() } else { uninstall() }
    }

    private func install() {
        // Nook's own icons must never be in the hidden list
        prefs.mbHiddenKeys.removeAll { $0.contains(Self.bundle) || $0.hasPrefix("status:Nook::") }
        // forget leftovers from earlier versions (old arrows, dividers, test icons)
        var pos = Self.readPositions()
        let stale = pos.keys.filter { $0.contains("\(Self.bundle)::nook.mb") && !$0.hasSuffix(dividerName) }
        if !stale.isEmpty { stale.forEach { pos.removeValue(forKey: $0) }; Self.writePositions(pos) }
        for k in UserDefaults.standard.dictionaryRepresentation().keys
            where k.hasPrefix("NSStatusItem") && k.contains("nook.mb") && !k.contains(dividerName) {
            UserDefaults.standard.removeObject(forKey: k)
        }
        if divider == nil {
            let d = NSStatusBar.system.statusItem(withLength: 200)
            d.autosaveName = dividerName
            d.button?.setAccessibilityTitle("NookDivider")
            d.isVisible = false
            divider = d
        }
        installMonitors()
        registerHotKey()
        refreshEntries()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.placeAnchor() }
    }

    /// Puts Nook's capsule just left of the icons you keep visible (and the divider right next to
    /// it). Nook's own icons can be placed through MenuBarAgent's saved positions plus a restart.
    func placeAnchor() {
        refreshEntries()
        var pos = Self.readPositions()
        let hidden = Set(prefs.mbHiddenKeys)
        let visibleKeys = entries.map(\.key).filter { !hidden.contains($0) } + pos.keys.filter { $0.hasPrefix("module:") }
        let hiddenKeys = entries.map(\.key).filter { hidden.contains($0) }
        let maxVisible = visibleKeys.compactMap { pos[$0] }.max() ?? 0
        let minHidden = hiddenKeys.compactMap { pos[$0] }.min() ?? .greatestFiniteMagnitude
        let cur = pos[anchorKey] ?? -1
        let visibleNow = anchorFrame().map { $0.minX > 0 && $0.width < 100 } ?? false
        if cur > maxVisible && cur < minHidden && visibleNow {
            sync(); return
        }
        let want = maxVisible + 0.5
        pos[anchorKey] = want
        pos[dividerKey] = want + 0.01
        Self.writePositions(pos)
        nookLog("menubar: placing Nook's icon at \(want) (was \(cur), visible=\(visibleNow)); restarting menu bar")
        arranging = true
        let k = Process(); k.executableURL = URL(fileURLWithPath: "/usr/bin/killall"); k.arguments = ["MenuBarAgent"]
        try? k.run(); k.waitUntilExit()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in self?.sync() }
    }

    /// Makes the menu bar match the Hide switches: hidden icons left of Nook's icon, others right.
    /// Only icons on the wrong side are moved.
    func sync() {
        arranging = true
        unhide()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self else { return }
            self.refreshEntries()
            var moves: [(CGPoint, CGPoint)] = []
            if let a = self.anchorFrame() {
                for e in self.entries {
                    guard let f = self.frame(of: e) else { continue }
                    let hidden = self.isHidden(e)
                    if hidden && f.minX > a.minX { moves.append((CGPoint(x: f.midX, y: f.midY), CGPoint(x: a.minX - 3, y: a.midY))) }
                    if !hidden && f.maxX < a.maxX { moves.append((CGPoint(x: f.midX, y: f.midY), CGPoint(x: a.maxX + 3, y: a.midY))) }
                }
            } else { nookLog("menubar: Nook's icon not found for sync") }
            nookLog("menubar sync: \(moves.count) icon(s) to move")
            // one at a time, re-reading positions after each move
            @MainActor func step(_ i: Int) {
                guard i < moves.count else {
                    self.arranging = false
                    self.revealed = false
                    self.hide()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self.dumpMenuBar("synced") }
                    return
                }
                Self.commandDrag(from: moves[i].0, to: moves[i].1)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if i + 1 < moves.count { self.sync() } else { step(i + 1) }
                }
            }
            step(0)
        }
    }

    private func uninstall() {
        if let d = divider { NSStatusBar.system.removeStatusItem(d) }
        divider = nil
        monitors.forEach { NSEvent.removeMonitor($0) }; monitors = []
        unregisterHotKey()
    }

    // MARK: hide / reveal
    /// Tuck the chosen icons behind macOS's « button.
    func hide() {
        guard let divider else { return }
        // icons are renumbered whenever one moves, so keep the divider a hair left of Nook's icon
        var pp = Self.readPositions()
        if let a = pp[anchorKey], abs((pp[dividerKey] ?? 0) - (a + 0.01)) > 0.001 {
            pp[dividerKey] = a + 0.01
            Self.writePositions(pp)
        }
        divider.length = hideWidth()
        divider.isVisible = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { divider.isVisible = true }
    }

    /// Let the hidden icons back into the menu bar (they fill the space up to the island;
    /// any that still don't fit go behind macOS's « button).
    private func unhide() { divider?.isVisible = false }

    @objc private func anchorClicked() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true || !prefs.mbOn {
            if let m = nookMenu, let b = anchor?.button { m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 5), in: b) }
            return
        }
        toggleReveal()
    }

    func toggleReveal() { revealed ? conceal() : reveal() }

    func reveal() {
        guard divider != nil, !arranging else { return }
        revealed = true
        unhide()
        rehideAt = prefs.mbAutoRehide ? Date().addingTimeInterval(prefs.mbRehideDelay) : nil
    }

    func conceal() {
        revealed = false
        rehideAt = nil
        hide()
    }

    /// A menu from a menu bar icon (or any pop-up menu) is open right now.
    private var menuOpen: Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowLayer as String] as? Int ?? 0) == Int(CGWindowLevelForKey(.popUpMenuWindow)) }
    }

    /// The divider has to be too wide for the gap between the notch and Nook's icon, but narrower
    /// than the whole icon area — macOS parks anything wider out of the way and hides nothing.
    private func hideWidth() -> CGFloat {
        let s = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        let notchRight = s.auxiliaryTopRightArea?.minX ?? s.frame.midX
        let area = s.frame.maxX - notchRight
        let gap = (anchorFrame()?.minX ?? notchRight + 100) - notchRight
        return min(area - 80, max(160, gap + 120))
    }

    /// Opens macOS's own panel of hidden menu bar icons (the « button). Not used by default.
    func showSystemPanel() {
        guard let b = Self.overflowButton() else { nookLog("menubar: no hidden icons button"); return }
        AXUIElementPerformAction(b, kAXPressAction as CFString)
    }

    static func overflowButton() -> AXUIElement? {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == "MenuBarAgent" }) else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, "AXExtrasMenuBar" as CFString, &bar) == .success, let bar else { return nil }
        var kids: CFTypeRef?
        AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
        return ((kids as? [AXUIElement]) ?? []).first { k in
            var v: CFTypeRef?
            AXUIElementCopyAttributeValue(k, "AXIdentifier" as CFString, &v)
            return (v as? String) == "menu-bar-overflow-indicator"
        }
    }

    // MARK: the icon list
    /// Other apps' icons, matched to MenuBarAgent's saved keys (Nook itself is left out).
    func refreshEntries() {
        let pos = Self.readPositions()
        var out: [Entry] = []
        var seen = Set<String>()
        for app in NSWorkspace.shared.runningApplications where app.processIdentifier != getpid() {
            let live = Self.extrasFrames(pid: app.processIdentifier).count
            guard live > 0 else { continue }
            let prefixes = [app.bundleIdentifier, app.localizedName, app.executableURL?.lastPathComponent].compactMap { $0 }.map { "status:\($0)::" }
            let keys = Array(pos.keys.filter { k in prefixes.contains { k.hasPrefix($0) } }
                .sorted { (pos[$0] ?? 0) > (pos[$1] ?? 0) }.prefix(live))
            for (i, k) in keys.enumerated() where !seen.contains(k) && !k.contains(Self.bundle) && !k.hasPrefix("status:Nook::") {
                seen.insert(k)
                let base = app.localizedName ?? k
                out.append(Entry(key: k, name: keys.count > 1 ? "\(base) \(i + 1)" : base, bundleID: app.bundleIdentifier))
            }
        }
        entries = out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func isHidden(_ e: Entry) -> Bool { prefs.mbHiddenKeys.contains(e.key) }

    /// Hide or show one icon by ⌘-dragging it to the other side of Nook's icon, as you would by hand.
    func setHidden(_ e: Entry, _ hide: Bool) {
        if hide { if !prefs.mbHiddenKeys.contains(e.key) { prefs.mbHiddenKeys.append(e.key) } }
        else { prefs.mbHiddenKeys.removeAll { $0 == e.key } }
        arranging = true
        unhide()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            defer {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    self.arranging = false
                    self.hide()
                    self.refreshEntries()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.dumpMenuBar("after \(hide ? "hide" : "show") \(e.name)") }
                }
            }
            guard let item = self.frame(of: e), let anchor = self.anchorFrame() else {
                nookLog("menubar: couldn't find \(e.name) or Nook's icon"); return
            }
            let from = CGPoint(x: item.midX, y: item.midY)
            if hide, item.minX > anchor.minX {
                Self.commandDrag(from: from, to: CGPoint(x: anchor.minX - 3, y: anchor.midY))
            } else if !hide, item.maxX < anchor.maxX {
                Self.commandDrag(from: from, to: CGPoint(x: anchor.maxX + 3, y: anchor.midY))
            }
        }
    }

    /// Accessibility frame of a listed icon (top-left screen coordinates, like mouse events).
    private func frame(of e: Entry) -> CGRect? {
        guard let app = NSWorkspace.shared.runningApplications.first(where: { a in
            let prefixes = [a.bundleIdentifier, a.localizedName, a.executableURL?.lastPathComponent].compactMap { $0 }.map { "status:\($0)::" }
            return a.processIdentifier != getpid() && prefixes.contains { e.key.hasPrefix($0) }
        }) else { return nil }
        let frames = Self.extrasFrames(pid: app.processIdentifier).sorted { $0.minX < $1.minX }
        guard !frames.isEmpty else { return nil }
        let same = entries.filter { $0.bundleID == e.bundleID }
        let idx = same.firstIndex(of: e) ?? 0
        return frames[min(idx, frames.count - 1)]
    }

    /// Real on-screen frame of Nook's capsule icon.
    private func anchorFrame() -> CGRect? {
        let ax = AXUIElementCreateApplication(getpid())
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, "AXExtrasMenuBar" as CFString, &bar) == .success, let bar else { return nil }
        var kids: CFTypeRef?
        AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
        for k in (kids as? [AXUIElement]) ?? [] {
            var tv: CFTypeRef?, dv: CFTypeRef?
            AXUIElementCopyAttributeValue(k, kAXTitleAttribute as CFString, &tv)
            AXUIElementCopyAttributeValue(k, kAXDescriptionAttribute as CFString, &dv)
            guard (tv as? String) == "NookIcon" || (dv as? String) == "Nook" else { continue }
            var pv: CFTypeRef?, sv: CFTypeRef?
            AXUIElementCopyAttributeValue(k, kAXPositionAttribute as CFString, &pv)
            AXUIElementCopyAttributeValue(k, kAXSizeAttribute as CFString, &sv)
            var pt = CGPoint.zero, sz = CGSize.zero
            if let pv { AXValueGetValue(pv as! AXValue, .cgPoint, &pt) }
            if let sv { AXValueGetValue(sv as! AXValue, .cgSize, &sz) }
            if sz.width < 100 { return CGRect(origin: pt, size: sz) }
        }
        return nil
    }

    static func extrasFrames(pid: pid_t) -> [CGRect] {
        let ax = AXUIElementCreateApplication(pid)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, "AXExtrasMenuBar" as CFString, &bar) == .success, let bar else { return [] }
        var kids: CFTypeRef?
        AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
        return ((kids as? [AXUIElement]) ?? []).map { k in
            var pv: CFTypeRef?, sv: CFTypeRef?
            AXUIElementCopyAttributeValue(k, kAXPositionAttribute as CFString, &pv)
            AXUIElementCopyAttributeValue(k, kAXSizeAttribute as CFString, &sv)
            var pt = CGPoint.zero, sz = CGSize.zero
            if let pv { AXValueGetValue(pv as! AXValue, .cgPoint, &pt) }
            if let sv { AXValueGetValue(sv as! AXValue, .cgSize, &sz) }
            return CGRect(origin: pt, size: sz)
        }
    }

    /// A quick ⌘-drag, the system's own way to move a menu bar icon. The pointer is put back afterwards.
    static func commandDrag(from: CGPoint, to: CGPoint) {
        let src = CGEventSource(stateID: .hidSystemState)
        let saved = CGEvent(source: nil)?.location
        func post(_ t: CGEventType, _ p: CGPoint) {
            guard let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left) else { return }
            e.flags = .maskCommand
            e.post(tap: .cghidEventTap)
        }
        post(.mouseMoved, from); usleep(60_000)
        post(.leftMouseDown, from); usleep(120_000)
        for i in 1...12 {
            let t = CGFloat(i) / 12
            post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            usleep(18_000)
        }
        post(.leftMouseUp, to); usleep(80_000)
        if let saved { CGWarpMouseCursorPosition(saved) }
        nookLog("menubar: ⌘-dragged from \(Int(from.x)) to \(Int(to.x))")
    }


    // MARK: MenuBarAgent preferences (read and written the way MenuBarAgent sees them)
    private typealias CopyFn = @convention(c) (CFString, CFString, CFString, CFString, CFString) -> Unmanaged<CFPropertyList>?
    private typealias SetFn = @convention(c) (CFString, CFPropertyList?, CFString, CFString, CFString, CFString) -> Void
    private typealias SyncFn = @convention(c) (CFString, CFString, CFString, CFString) -> Bool
    private static let container = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/com.apple.MenuBar").path as CFString
    private static let domain = "com.apple.MenuBar" as CFString
    private static let key = "TrailingItemPreferredPositions" as CFString
    private static func sym(_ n: String) -> UnsafeMutableRawPointer? { dlsym(UnsafeMutableRawPointer(bitPattern: -2), n) }

    static func readPositions() -> [String: Double] {
        guard let f = sym("_CFPreferencesCopyValueWithContainer") else { return [:] }
        let v = unsafeBitCast(f, to: CopyFn.self)(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost, container)?.takeRetainedValue()
        return ((v as? [String: Any]) ?? [:]).compactMapValues { ($0 as? NSNumber)?.doubleValue }
    }

    static func writePositions(_ p: [String: Double]) {
        guard let f = sym("_CFPreferencesSetValueWithContainer"), let s = sym("_CFPreferencesSynchronizeWithContainer") else { return }
        unsafeBitCast(f, to: SetFn.self)(key, p as CFDictionary, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost, container)
        _ = unsafeBitCast(s, to: SyncFn.self)(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost, container)
    }

    /// Positions of every app's menu bar icons, read through Accessibility (for diagnosing).
    func dumpMenuBar(_ why: String) {
        var rows: [(CGFloat, String)] = []
        for app in NSWorkspace.shared.runningApplications {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            var bar: CFTypeRef?
            guard AXUIElementCopyAttributeValue(ax, "AXExtrasMenuBar" as CFString, &bar) == .success, let bar else { continue }
            var kids: CFTypeRef?
            AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
            for k in (kids as? [AXUIElement]) ?? [] {
                var pv: CFTypeRef?, sv: CFTypeRef?, tv: CFTypeRef?
                AXUIElementCopyAttributeValue(k, kAXPositionAttribute as CFString, &pv)
                AXUIElementCopyAttributeValue(k, kAXSizeAttribute as CFString, &sv)
                AXUIElementCopyAttributeValue(k, kAXTitleAttribute as CFString, &tv)
                var pt = CGPoint.zero, sz = CGSize.zero
                if let pv { AXValueGetValue(pv as! AXValue, .cgPoint, &pt) }
                if let sv { AXValueGetValue(sv as! AXValue, .cgSize, &sz) }
                var dv: CFTypeRef?, iv: CFTypeRef?
                AXUIElementCopyAttributeValue(k, kAXDescriptionAttribute as CFString, &dv)
                AXUIElementCopyAttributeValue(k, "AXIdentifier" as CFString, &iv)
                let extra = sz.width == 18 ? "[\((dv as? String) ?? "")|\((iv as? String) ?? "")]" : ""
                let name = (app.processIdentifier == getpid() ? ((tv as? String) ?? "Nook") : (app.localizedName ?? "?")) + extra
                rows.append((pt.x, "\(name)@\(Int(pt.x))+\(Int(sz.width))"))
            }
        }
        nookLog("menubar[\(why)] " + rows.sorted { $0.0 < $1.0 }.map { $0.1 }.joined(separator: "  "))
    }

    // MARK: triggers
    var menuBarHeight: CGFloat {
        let s = NSScreen.main ?? NSScreen.screens[0]
        return max(24, s.frame.maxY - s.visibleFrame.maxY)
    }

    /// True when the pointer is on the menu bar between the notch and Nook's icon, and not on an icon.
    private func inEmptyMenuBar(_ p: NSPoint) -> Bool {
        guard let s = NSScreen.screens.first(where: { $0.frame.contains(p) }), p.y >= s.frame.maxY - menuBarHeight,
              let a = anchorFrame() else { return false }
        let notchRight = s.auxiliaryTopRightArea?.minX ?? s.frame.midX
        guard p.x > notchRight + 4 && p.x < a.minX - 2 else { return false }
        // never count a click on an icon (or on macOS's « button) as an empty-area click
        let top = CGPoint(x: p.x, y: s.frame.maxY - p.y)   // Accessibility uses top-left coordinates
        for app in NSWorkspace.shared.runningApplications {
            if Self.extrasFrames(pid: app.processIdentifier).contains(where: { $0.insetBy(dx: -2, dy: -2).contains(top) }) { return false }
        }
        return true
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.prefs.mbShowOnClick, !self.arranging else { return }
                if self.inEmptyMenuBar(NSEvent.mouseLocation) { self.reveal() }
            }
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            MainActor.assumeIsolated {
                guard let self, self.prefs.mbShowOnScroll, !self.arranging else { return }
                let p = NSEvent.mouseLocation
                guard let s = NSScreen.screens.first(where: { $0.frame.contains(p) }), p.y >= s.frame.maxY - self.menuBarHeight else { return }
                let dy = e.isDirectionInvertedFromDevice ? -e.scrollingDeltaY : e.scrollingDeltaY
                if dy < -4 { self.reveal() }
            }
        } as Any)
    }

    /// Called from the app's tick: open the hidden icons when hovering the empty menu bar.
    func tick() {
        guard divider != nil, !arranging else { return }
        // tuck revealed icons away once the pointer has left the menu bar for a while,
        // but never while one of their menus is open or the pointer is still up there
        if revealed, let r = rehideAt {
            let p = NSEvent.mouseLocation
            let s = NSScreen.screens.first(where: { $0.frame.contains(p) }) ?? NSScreen.main!
            if p.y >= s.frame.maxY - menuBarHeight || menuOpen { rehideAt = max(r, Date().addingTimeInterval(2)) }
            else if Date() >= r { conceal() }
        }
        guard prefs.mbShowOnHover, !revealed else { return }
        if inEmptyMenuBar(NSEvent.mouseLocation) {
            if hoverSince == nil { hoverSince = Date() }
            if !hoverFired, let h = hoverSince, Date().timeIntervalSince(h) >= prefs.mbHoverDelay { reveal(); hoverFired = true }
        } else { hoverSince = nil; hoverFired = false }
    }

    // MARK: hotkey (⌥⌘B)
    private func registerHotKey() {
        guard prefs.mbHotkey, hotKey == nil else { if !prefs.mbHotkey { unregisterHotKey() }; return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { MenuBarManager.shared.toggleReveal() } }
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x4E4F4F4B), id: 1)   // 'NOOK'
        RegisterEventHotKey(UInt32(kVK_ANSI_B), UInt32(cmdKey | optionKey), id, GetApplicationEventTarget(), 0, &hotKey)
    }
    private func unregisterHotKey() {
        if let hotKey { UnregisterEventHotKey(hotKey) }; hotKey = nil
        if let handler { RemoveEventHandler(handler) }; handler = nil
    }
}
