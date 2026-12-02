import SwiftUI

enum Activity: Equatable {
    case none
    case sound(Float, Bool, String)        // level, muted, symbol
    case display(Float)
    case battery(Int, Bool, Bool)          // level, charging, low
    case peek                              // song changed: show title row
    case bluetooth(BTEvent)
    case calendar(CalEvent)
    case focus(FocusState)
    case lock(Bool)
    case lowPower(Bool)
    case agent(AgentEvent)
}

@MainActor
final class IslandModel: ObservableObject {
    @Published var expanded = false
    @Published var hovering = false
    @Published var activity: Activity = .none
    @Published var track: Track?
    @Published var art: NSImage?
    @Published var mediaVisible = false
    @Published var battery = 100
    @Published var charging = false
    @Published var notch = CGSize(width: 185, height: 32)
    @Published var hidden = false
    @Published var events: [CalEvent] = []
    @Published var nudge: CGFloat = 0              // natural movement offset
    @Published var sourceActive = false            // the player app is frontmost
    @Published var agentRuns: [AgentRun] = []      // coding agents working or waiting on you
    @Published var usage: Forecast?                // AI spending today / this month, for the hover row
    /// A "today · this month" spending line under the hover view.
    var showsUsageRow: Bool {
        guard let u = usage, u.monthSoFar > 0 || u.today > 0 else { return false }
        return prefs.agentsOn && prefs.agentsUsageOnHover && hovering && !expanded && activity == .none && !showsMedia
    }
    static let usageRowHeight: CGFloat = 32
    var agentQuestion: AgentRun? { agentRuns.first { $0.question != nil } }
    /// Compact "agents working" state, shown only when nothing else wants the island.
    var showsAgents: Bool {
        prefs.agentsOn && (prefs.agentsShowRunning || agentQuestion != nil) && !agentRuns.isEmpty
            && !expanded && activity == .none && !showsMedia && !hovering
    }
    /// Hovering while agents run: how long, the task list, or the open question.
    var showsAgentDetail: Bool {
        prefs.agentsOn && prefs.agentsHoverDetails && !agentRuns.isEmpty
            && hovering && !expanded && activity == .none && !showsMedia
    }
    /// Runs listed in the hover card (most important first).
    var detailRuns: [AgentRun] {
        Array(agentRuns.sorted { ($0.question != nil ? 0 : 1) < ($1.question != nil ? 0 : 1) }.prefix(3))
    }
    static let agentLine: CGFloat = 18
    var agentDetailHeight: CGFloat {
        var h: CGFloat = 0
        for (i, r) in detailRuns.enumerated() {
            if i > 0 { h += AgentDetail.headerH }                  // that run's own header
            h += AgentDetail.bodyHeight(r)
        }
        return h + 12
    }
    @Published var focus: FocusState?              // active Focus, if any
    @Published var showEventInsteadOfMedia = false // swipe to cycle activity
    let prefs = Prefs.shared

    var media: MediaSource?
    private var hudWork: DispatchWorkItem?

    /// Lock screen media widget hides once music has been paused longer than its idle duration.
    var lastPlayed = Date()
    var mediaFreshForLock: Bool {
        guard let t = track else { return false }
        return t.playing || Date().timeIntervalSince(lastPlayed) < prefs.lwMediaIdle * 60
    }

    var showsMedia: Bool {
        prefs.mediaOn && track != nil && mediaVisible && !(prefs.hideWhileSourceActive && sourceActive)
    }

    func flash(_ a: Activity, for seconds: Double) {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) { activity = a }
        hudWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { self?.activity = .none }
        }
        hudWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    // Geometry ------------------------------------------------------------
    struct Geo { var size: CGSize; var top: CGFloat; var bottom: CGFloat }

    /// Notch body after the user's width/height tuning.
    var body: CGSize {
        CGSize(width: max(40, notch.width + prefs.notchWidthOffset), height: max(20, notch.height + prefs.notchHeightOffset))
    }

    var pill: Bool { prefs.islandStyle == 0 }

    /// Final geometry: in Dynamic Island style the flared ears become part of the body
    /// and every corner is rounded — a capsule for one-line states, a card when taller.
    /// Dynamic Island style: flush with the top edge with small flared corners (like the
    /// notch style) but much rounder at the bottom — a soft hanging island.
    /// Gap above a floating island (Dynamic Island style only).
    var gap: CGFloat { pill ? CGFloat(prefs.islandGap) : 0 }
    /// Height of one compact row: the notch height, minus the gap in island style.
    var rowHeight: CGFloat { body.height - gap }

    /// Dynamic Island style: a free-floating pill a few points below the top edge, rounded
    /// on every corner — a capsule for one-line states and a rounded card when taller.
    var geo: Geo {
        let n = notchGeo
        guard pill else { return n }
        let idle = !expanded && activity == .none && !showsMedia && !hovering && !showsAgents
        let w = idle ? body.width + 12 : n.size.width + 2 * n.top
        let h = idle ? rowHeight : n.size.height - gap
        let r: CGFloat = expanded ? 32 : (h > rowHeight + 10 ? 22 : h / 2)
        return Geo(size: CGSize(width: w, height: h), top: 0, bottom: r)
    }

    var notchGeo: Geo {
        let nw = body.width, nh = body.height
        if expanded {
            let w = showsAgenda ? max(480, nw + 2 * 215) : max(340, nw + 2 * 140)
            return Geo(size: CGSize(width: w, height: nh + 108), top: 12, bottom: 26)
        }
        switch activity {
        case .sound, .display, .battery, .lowPower:
            return Geo(size: CGSize(width: nw + 2 * 92, height: nh), top: 6, bottom: 13)
        case .lock:
            return Geo(size: CGSize(width: nw + 2 * 30, height: nh), top: 6, bottom: 12)
        case .focus:
            return Geo(size: CGSize(width: nw + 2 * 44, height: nh), top: 6, bottom: 13)
        case .calendar(let e):
            let textW = min(200, (e.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold)]).width + 4)
            let ear = max(92, 12 + 8 + 9 + textW + 10)
            return Geo(size: CGSize(width: nw + 2 * ear, height: nh), top: 6, bottom: 13)
        case .bluetooth(let e):
            let textW = prefs.btHideLabel ? 0 : min(240, (e.name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold)]).width + 4)
            let ear = max(92, 12 + 20 + 10 + textW + 10)
            return Geo(size: CGSize(width: nw + 2 * ear, height: nh), top: 6, bottom: 13)
        case .agent(let e):
            let font = NSFont.systemFont(ofSize: 14, weight: .semibold)
            let leftW = 12 + 16 + 8 + ("\(e.tool.short) \(e.needsInput ? "needs you" : "finished")" as NSString).size(withAttributes: [.font: font]).width + 10
            let rightW = 10 + min(170, (e.project as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width + 4) + 12
            return Geo(size: CGSize(width: nw + 2 * max(92, leftW, rightW), height: nh), top: 6, bottom: 13)
        case .peek where showsMedia:
            return Geo(size: CGSize(width: nw + 2 * 38, height: nh + 34), top: 6, bottom: 20)
        default: break
        }
        let usageH = showsUsageRow ? Self.usageRowHeight : 0
        if showsAgentDetail { return Geo(size: CGSize(width: max(430, nw + 2 * 125), height: nh + agentDetailHeight + usageH), top: 6, bottom: 20) }
        if showsAgents { return Geo(size: CGSize(width: nw + 2 * (agentQuestion != nil ? 40 : agentRuns.count > 1 ? 74 : 58), height: nh), top: 6, bottom: 12) }
        if hovering && showsMedia { return Geo(size: CGSize(width: nw + 2 * 40, height: nh + 34), top: 6, bottom: 20) }
        if showsMedia { return Geo(size: CGSize(width: nw + 2 * 35, height: nh), top: 6, bottom: 12) }
        if hovering { return Geo(size: CGSize(width: max(nw + 2 * 84, usageH > 0 ? 340 : 0), height: nh + usageH), top: 6, bottom: usageH > 0 ? 18 : 13) }
        if pill { return Geo(size: CGSize(width: nw + 8, height: nh + 4), top: 6, bottom: 14) }
        return Geo(size: CGSize(width: nw, height: nh), top: 6, bottom: 10)
    }
    var showsAgenda: Bool { prefs.calOn && ((prefs.calExpanded && !events.isEmpty) || prefs.calAlwaysMonth) }
    var outerSize: CGSize { CGSize(width: geo.size.width + 2 * geo.top, height: geo.size.height) }

    var waveTint: Color {
        switch prefs.waveStyle {
        case 1, 2: return art?.averageColor ?? .white
        default: return Color.white.opacity(0.78)
        }
    }
    /// Fill for the waveform bars: monochrome, the artwork's color, or a gradient of its colors.
    var waveFill: AnyShapeStyle {
        if prefs.waveStyle == 2, let (a, b) = art?.twoColors {
            return AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .top, endPoint: .bottom))
        }
        return AnyShapeStyle(waveTint)
    }
}

// MARK: - Root

struct IslandView: View {
    @ObservedObject var m: IslandModel
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        let g = m.geo
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                NotchShape(topRadius: g.top, bottomRadius: g.bottom, pill: m.pill)
                    .fill(Color.black)
                    .overlay(
                        NotchShape(topRadius: g.top, bottomRadius: g.bottom, pill: m.pill)
                            .stroke(Color.white.opacity(prefs.contrastOutline && (m.expanded || m.activity != .none) ? 0.09 : 0), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(m.expanded ? 0.4 : 0), radius: 16, y: 6)

                content
                    .padding(.horizontal, g.top)
                    .frame(width: m.outerSize.width, height: g.size.height, alignment: .top)
                    .clipShape(NotchShape(topRadius: g.top, bottomRadius: g.bottom, pill: m.pill))
            }
            .frame(width: m.outerSize.width, height: g.size.height)
            .offset(x: prefs.naturalMovement ? m.nudge : 0)
            .padding(.top, m.gap)
            .opacity(m.hidden ? 0 : 1)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: m.expanded)
        .animation(.spring(response: 0.32, dampingFraction: 0.72), value: m.hovering)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: m.showsMedia)
        .animation(.easeInOut(duration: 0.2), value: m.hidden)
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: m.pill)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder var content: some View {
        if m.expanded {
            ExpandedView(m: m)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.88, anchor: .top)).animation(.spring(response: 0.4, dampingFraction: 0.8).delay(0.05)),
                    removal: .opacity.animation(.easeOut(duration: 0.1))))
        } else {
            CompactView(m: m)
                .transition(.opacity.animation(.easeInOut(duration: 0.16)))
        }
    }
}

// MARK: - Compact

struct CompactView: View {
    @ObservedObject var m: IslandModel
    @ObservedObject var prefs = Prefs.shared
    private let green = Color(red: 0.36, green: 0.80, blue: 0.53)

    /// After swiping to cycle activities, the compact island shows the next event instead of music.
    var liveEvent: CalEvent? {
        guard m.activity == .none, m.showEventInsteadOfMedia, prefs.calOn else { return nil }
        return m.events.first { !$0.allDay }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                left.frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: m.body.width - 8)
                right.frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: m.rowHeight)
            if m.showsAgentDetail {
                AgentDetail(runs: m.detailRuns).padding(.horizontal, 14).transition(.blurFade)
            }
            if m.showsUsageRow, let u = m.usage {
                UsageRow(f: u).padding(.horizontal, 14).frame(height: IslandModel.usageRowHeight, alignment: .top).transition(.blurFade)
            } else if !m.showsAgentDetail, liveEvent == nil, (m.activity == .peek || (m.hovering && m.activity == .none)), m.showsMedia, let t = m.track {
                PeekRow(t: t).transition(.blurFade)
            }
        }
    }

    // MARK: left ear
    @ViewBuilder var left: some View {
        switch m.activity {
        case .sound(_, _, let sym):
            HUDLabel(icon: prefs.soundDeviceIcon ? sym : Self.speaker(sym), text: prefs.soundHideLabel ? nil : "Sound")
        case .display(let v):
            HUDLabel(icon: v < 0.3 ? "sun.min.fill" : "sun.max.fill", text: prefs.displayHideLabel ? nil : "Display")
        case .battery(let lvl, let charging, let low):
            HUDLabel(icon: charging ? "bolt.fill" : low ? "battery.25percent" : "powerplug.fill",
                     text: prefs.batteryHideLabel ? nil : charging ? "Charging" : low ? "Low Battery" : "On Battery",
                     tint: charging ? .green : low ? .red : .white)
                .id(lvl)
        case .lowPower(let on):
            HUDLabel(icon: "battery.50percent", text: prefs.batteryHideLabel ? nil : "Low Power", tint: on ? .yellow : .white.opacity(0.6))
                .id(on)
        case .lock(let locked):
            Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .padding(.leading, 11).transition(.blurFade)
        case .focus(let f):
            Image(systemName: f.symbol)
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(f.active ? f.color : .white.opacity(0.5))
                .padding(.leading, 12).transition(.blurFade)
                .id(f.symbol + String(f.active))
        case .calendar(let e):
            eventLeft(e)
        case .bluetooth(let e):
            HUDLabel(icon: e.symbol, text: prefs.btHideLabel ? nil : e.name, tint: e.connected ? .white : .white.opacity(0.45),
                     textTint: e.connected ? .white : .white.opacity(0.55), maxText: 240, iconSize: prefs.btIconStyle == 1 ? 19 : 15)
                .id(e.name + String(e.connected))
        case .agent(let e):
            HStack(spacing: 8) {
                Image(systemName: e.tool.symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(e.tool.tint)
                    .frame(width: 16)
                Text("\(e.tool.short) \(e.needsInput ? "needs you" : "finished")")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
            }
            .padding(.leading, 12).transition(.blurFade).id(e.project + e.tool.rawValue)
        default:
            if m.showsAgentDetail, let r = m.detailRuns.first {
                AgentHeader(run: r).padding(.leading, 10).transition(.blurFade)
            } else if m.showsAgents {
                Group {
                    if let q = m.agentQuestion {
                        AgentBadge(tool: q.tool, size: 20)
                    } else {
                        AgentCompactLeft(runs: m.agentRuns)
                    }
                }
                .padding(.leading, 9).transition(.blurFade)
            } else if let e = liveEvent {
                eventLeft(e)
            } else {
                if !m.showsMedia && m.hovering {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(ctx.date, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                            .font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                            .fixedSize()
                    }
                    .padding(.leading, 16).transition(.blurFade)
                }
                if m.showsMedia {
                    Artwork(image: m.art, size: 18, radius: 5, flip: !prefs.disableArtFlip)
                        .padding(.leading, 9).transition(.blurFade)
                }
            }
        }
    }

    func eventLeft(_ e: CalEvent) -> some View {
        HStack(spacing: 9) {
            Circle().fill(prefs.calColoredIndicator ? e.color : .white).frame(width: 8, height: 8)
            Text(e.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .lineLimit(1).truncationMode(.tail).frame(maxWidth: 200, alignment: .leading)
        }
        .padding(.leading, 12).transition(.blurFade).id(e.id)
    }

    func eventRight(_ e: CalEvent) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let txt = CalFormat.countdown(e, now: ctx.date)
            Text(txt).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(prefs.calUseColor ? e.color : (txt == "Now" ? .white : .white.opacity(0.6)))
                .contentTransition(.numericText())
        }
        .padding(.trailing, 12).transition(.blurFade)
    }

    // MARK: right ear
    @ViewBuilder var right: some View {
        switch m.activity {
        case .sound(let v, let muted, _):
            levelHUD(value: muted ? 0 : Double(v), style: prefs.soundStyle, decibel: true,
                     percent: prefs.soundShowPercent, anim: prefs.soundAnim)
        case .display(let v):
            levelHUD(value: Double(v), style: prefs.displayStyle, decibel: false,
                     percent: prefs.displayShowPercent, anim: prefs.displayAnim)
        case .battery(let lvl, let charging, let low):
            HStack(spacing: 6) {
                if !prefs.batteryHidePercent {
                    Text("\(lvl)%").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(charging ? .green : low ? .red : .white)
                }
                BatteryGlyph(level: lvl, charging: charging)
            }
            .padding(.trailing, 12).transition(.blurFade)
        case .lowPower(let on):
            Text(on ? "On" : "Off").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? .yellow : .white.opacity(0.45))
                .padding(.trailing, 12).transition(.blurFade)
        case .lock:
            EmptyView()
        case .focus(let f):
            Text(f.active ? "On" : "Off").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(f.active ? f.color : .white.opacity(0.45))
                .padding(.trailing, 12).transition(.blurFade)
        case .calendar(let e):
            eventRight(e)
        case .bluetooth(let e):
            Group {
                if e.connected, prefs.btShowBattery, let b = e.battery {
                    HStack(spacing: 5) {
                        Text("\(b)%").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(b <= Int(prefs.btLowThreshold) ? .red : .white.opacity(0.85))
                        BatteryGlyph(level: b, charging: false)
                    }
                    .fixedSize()
                } else if e.connected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(green)
                } else {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.35))
                }
            }
            .padding(.trailing, 12).transition(.blurFade)
        case .agent(let e):
            Text(e.project).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 170, alignment: .trailing)
                .padding(.trailing, 12).transition(.blurFade)
        default:
            if m.showsAgentDetail, let r = m.detailRuns.first {
                AgentClock(run: r).padding(.trailing, 14).transition(.blurFade)
            } else if m.showsAgents, m.agentQuestion != nil {
                Image(systemName: "questionmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.black)
                    .frame(width: 20, height: 20).background(Circle().fill(Color.orange))
                    .shadow(color: .orange.opacity(0.6), radius: 4)
                    .padding(.trailing, 9).transition(.blurFade)
            } else if m.showsAgents {
                AgentCompactRight(runs: m.agentRuns).padding(.trailing, 12).transition(.blurFade)
            } else if let e = liveEvent {
                eventRight(e)
            } else {
                if !m.showsMedia && m.hovering {
                    HStack(spacing: 5) {
                        Text("\(m.battery)%").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.8))
                            .fixedSize()
                        BatteryGlyph(level: m.battery, charging: m.charging)
                    }
                    .fixedSize()
                    .padding(.trailing, 15).transition(.blurFade)
                }
                if m.showsMedia, let t = m.track {
                    if prefs.focusReplaceWaveform, let f = m.focus {
                        Image(systemName: f.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(f.color)
                            .padding(.trailing, 11).transition(.blurFade)
                    } else if !prefs.hideCompactWaveform {
                        Waveform(playing: t.playing, fill: m.waveFill).frame(width: 16, height: 13).padding(.trailing, 10).transition(.blurFade)
                    }
                }
            }
        }
    }

    /// Display / Sound bar with the chosen style, optional percentage and animation speed.
    func levelHUD(value: Double, style: Int, decibel: Bool, percent: Bool, anim: Int) -> some View {
        HStack(spacing: 7) {
            Group {
                switch style {
                case 0: LevelBar(value: value, fill: .white, track: .white.opacity(0.2), glow: false)
                case 1: LevelBar(value: value, fill: .accentColor, track: Color.accentColor.opacity(0.25), glow: false)
                default:
                    if decibel { DecibelBar(value: value) }
                    else { LevelBar(value: value, fill: .white, track: .white.opacity(0.2), glow: true) }
                }
            }
            .frame(width: percent ? 50 : 68, height: 5)
            if percent {
                Text("\(Int((value * 100).rounded()))%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.8)).fixedSize()
                    .contentTransition(.numericText())
            }
        }
        .animation(Prefs.barAnimation(anim), value: value)
        .padding(.trailing, 12).transition(.blurFade)
    }

    static func speaker(_ sym: String) -> String {
        sym.hasPrefix("speaker") ? sym : "speaker.wave.2.fill"
    }
}

/// Sound bar in Decibel style: green, yellow, then red as it gets louder.
struct DecibelBar: View {
    var value: Double
    private let green = Color(red: 0.36, green: 0.80, blue: 0.53)
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let fill = max(h, CGFloat(max(0, min(1, value))) * w)
            ZStack(alignment: .leading) {
                Capsule().fill(green.opacity(0.22))
                // the full green→yellow→red band, cropped to the current level, so the
                // color at the tip shows how loud it is
                LinearGradient(colors: [green, .yellow, .red], startPoint: .leading, endPoint: .trailing)
                    .frame(width: w, height: h)
                    .frame(width: fill, height: h, alignment: .leading)
                    .clipShape(Capsule())
            }
        }
    }
}

struct HUDLabel: View {
    let icon: String; let text: String?; var tint: Color = .white; var textTint: Color = .white
    var maxText: CGFloat? = nil; var iconSize: CGFloat = 15
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .semibold)).foregroundStyle(tint)
                .frame(width: max(20, iconSize + 5))
                .contentTransition(.symbolEffect(.replace))
            if let text {
                if let maxText {
                    Text(text).font(.system(size: 14, weight: .semibold)).foregroundStyle(textTint).lineLimit(1)
                        .truncationMode(.tail).frame(maxWidth: maxText, alignment: .leading)
                } else {
                    Text(text).font(.system(size: 14, weight: .semibold)).foregroundStyle(textTint).lineLimit(1).fixedSize()
                }
            }
        }
        .padding(.leading, 12)
        .transition(.blurFade)
    }
}

struct PeekRow: View {
    let t: Track
    var body: some View {
        Marquee {
            HStack(spacing: 6) {
                Image(systemName: "music.note").font(.system(size: 12, weight: .semibold))
                Text(t.shownTitle)
                Text("•").foregroundStyle(.white.opacity(0.35))
                Text(t.shownArtist)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white.opacity(0.5))
        }
        .id(t.title + t.artist)
        .padding(.horizontal, 14)
        .frame(height: 30, alignment: .top)
    }
}

/// Scrolls its content slowly when it is wider than the space it has:
/// rests at the start, glides left, wraps around and repeats.
struct Marquee<C: View>: View {
    @ViewBuilder var content: C
    var speed: Double = 24      // points per second
    var pause: Double = 1.6     // seconds resting at the start of each loop
    var gap: CGFloat = 36
    @StateObject private var width = Box<CGFloat>(0)
    @StateObject private var start = Box(Date())

    var body: some View {
        GeometryReader { geo in
            let avail = geo.size.width
            let cw = width.v
            ZStack(alignment: .leading) {
                // measure the natural width
                content.fixedSize().hidden()
                    .background(GeometryReader { g in Color.clear.preference(key: MarqueeWidth.self, value: g.size.width) })
                if cw > avail + 1 {
                    TimelineView(.animation) { ctx in
                        let travel = Double(cw + gap)
                        let cycle = travel / speed + pause
                        let phase = ctx.date.timeIntervalSince(start.v).truncatingRemainder(dividingBy: cycle)
                        let x = phase < pause ? 0 : -CGFloat((phase - pause) * speed)
                        // fade the left edge only while moving, so the start reads cleanly at rest
                        let lead = min(1, Double(-x) / 12)
                        HStack(spacing: gap) { content.fixedSize(); content.fixedSize() }
                            .offset(x: x)
                            .frame(width: avail, alignment: .leading)
                            .mask(LinearGradient(stops: [.init(color: .black.opacity(1 - lead), location: 0), .init(color: .black, location: 0.07),
                                                         .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                                 startPoint: .leading, endPoint: .trailing))
                    }
                } else {
                    content.fixedSize()
                }
            }
            .frame(width: avail, alignment: .leading)
            .clipped()
            .onPreferenceChange(MarqueeWidth.self) { w in
                if abs(w - width.v) > 0.5 { width.v = w; start.v = Date() }
            }
        }
    }
}

struct MarqueeWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: - Expanded

struct ExpandedView: View {
    @ObservedObject var m: IslandModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(Date.now, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                Spacer()
                Color.clear.frame(width: m.body.width)
                Spacer()
                HStack(spacing: 4) {
                    Text("\(m.battery)%").font(.system(size: 11, weight: .medium)).monospacedDigit()
                    BatteryGlyph(level: m.battery, charging: m.charging)
                }.foregroundStyle(.white.opacity(0.65))
            }
            .padding(.horizontal, 18)
            .frame(height: m.rowHeight)

            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 0) {
                    if let t = m.track, m.prefs.mediaOn { NowPlaying(m: m, t: t) } else { IdlePanel(compact: m.showsAgenda) }
                }
                if m.prefs.calOn && m.prefs.calAlwaysMonth {
                    Rectangle().fill(.white.opacity(0.08)).frame(width: 1, height: 92)
                    MonthGrid().frame(width: 150)
                } else if m.showsAgenda {
                    Rectangle().fill(.white.opacity(0.08)).frame(width: 1, height: 92)
                    Agenda(events: Array(m.events.prefix(2)), more: max(0, m.events.count - 2)).frame(width: 150)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            Spacer(minLength: 0)
        }
    }
}

struct NowPlaying: View {
    @ObservedObject var m: IslandModel
    let t: Track
    @StateObject private var st = Box<Double?>(nil)
    private var scrub: Double? { get { st.v } nonmutating set { st.v = newValue } }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Artwork(image: m.art, size: 62, radius: 13, flip: !m.prefs.disableArtFlip)
                .scaleEffect(t.playing ? 1 : 0.92)
                .animation(.spring(response: 0.4, dampingFraction: 0.6), value: t.playing)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Marquee { Text(t.shownTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white) }
                            .id("title" + t.shownTitle).frame(height: 17)
                        HStack(spacing: 6) {
                            Marquee { Text(t.shownArtist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)) }
                                .id("artist" + t.shownArtist).frame(height: 15)
                            if let b = t.badge {
                                Text(b).font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                                    .padding(.horizontal, 5).padding(.vertical, 1.5)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.3), lineWidth: 1))
                                    .fixedSize()
                            }
                        }
                    }
                    Spacer()
                    Waveform(playing: t.playing, fill: m.waveFill).frame(width: 16, height: 13).padding(.top, 2)
                }
                Spacer(minLength: 6)
                let pos = scrub ?? t.position
                HStack(spacing: 7) {
                    Text(fmt(pos)).font(.system(size: 9, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                    Scrubber(value: t.duration > 0 ? pos / t.duration : 0) { frac, done in
                        scrub = frac * t.duration
                        if done { m.media?.seek(to: frac * t.duration, app: t.app); scrub = nil }
                    }.frame(height: 12)
                    Text("-" + fmt(max(0, t.duration - pos))).font(.system(size: 9, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(height: 62)
        }
        HStack(spacing: 0) {
            extraButton.frame(width: 40)
            Spacer(minLength: 0)
            HStack(spacing: 26) {
                ControlButton(icon: "backward.fill", size: 14) { m.media?.command("previous track", app: t.app) }
                ControlButton(icon: t.playing ? "pause.fill" : "play.fill", size: 20) { m.media?.command("playpause", app: t.app) }
                ControlButton(icon: "forward.fill", size: 14) { m.media?.command("next track", app: t.app) }
            }
            Spacer(minLength: 0)
            Color.clear.frame(width: 40)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
    }

    func fmt(_ s: Double) -> String {
        let s = Int(s.isFinite ? s : 0); return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// The one extra control chosen in settings: Favorite, Shuffle, Repeat or Copy.
    @ViewBuilder var extraButton: some View {
        switch m.prefs.mediaExtraButton {
        case 0:
            if t.app == "Music" {
                ExtraControl(icon: t.favorited ? "star.fill" : "star", on: t.favorited) { m.media?.toggleFavorite(t) }
            }
        case 1:
            ExtraControl(icon: "shuffle", on: t.shuffle) { m.media?.toggleShuffle(t) }
        case 2:
            ExtraControl(icon: t.repeatMode == "one" ? "repeat.1" : "repeat", on: t.repeatMode != "off") { m.media?.cycleRepeat(t) }
        default:
            ExtraControl(icon: "link", on: false) {
                let text = t.url.isEmpty ? "\(t.title) — \(t.artist)" : t.url
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
    }
}

struct ExtraControl: View {
    let icon: String; let on: Bool; let action: () -> Void
    @StateObject private var flash = Box(false)
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(on ? Color.white : Color.white.opacity(0.45))
            .frame(width: 30, height: 28)
            .background(Circle().fill(.white.opacity(flash.v ? 0.18 : 0)))
            .contentShape(Circle())
            .contentTransition(.symbolEffect(.replace))
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.1)) { flash.v = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { withAnimation { flash.v = false } }
                action()
            }
    }
}

struct Agenda: View {
    let events: [CalEvent]
    var more = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Up next").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
                .textCase(.uppercase)
            ForEach(events) { e in
                HStack(alignment: .top, spacing: 7) {
                    RoundedRectangle(cornerRadius: 1.5).fill(e.color).frame(width: 3, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(e.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        TimelineView(.periodic(from: .now, by: 30)) { ctx in
                            Text(e.allDay ? "All day" : (e.start <= ctx.date ? "Now · until " + CalFormat.range(e).components(separatedBy: " – ").last! : CalFormat.range(e)))
                                .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                        }
                    }
                }
            }
            if more > 0 {
                Text("+\(more) more").font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.35)).padding(.leading, 10)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: 96, alignment: .topLeading)
    }
}

/// Small month calendar for the expanded island, with dots on days that have events.
struct MonthGrid: View {
    @ObservedObject var cal = CalendarSource.shared
    @ObservedObject var prefs = Prefs.shared
    var body: some View {
        let c = Calendar.current, now = Date()
        let first = c.date(from: c.dateComponents([.year, .month], from: now))!
        let days = c.range(of: .day, in: .month, for: now)!.count
        let offset = (c.component(.weekday, from: first) - c.firstWeekday + 7) % 7
        let today = c.component(.day, from: now)
        let symbols = c.veryShortWeekdaySymbols
        let ordered = Array(symbols[(c.firstWeekday - 1)...] + symbols[..<(c.firstWeekday - 1)])
        VStack(alignment: .leading, spacing: 3) {
            Text(now, format: .dateTime.month(.wide)).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                .textCase(.uppercase)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(18), spacing: 2), count: 7), spacing: 1) {
                ForEach(0..<7, id: \.self) { i in
                    Text(ordered[i]).font(.system(size: 8, weight: .semibold)).foregroundStyle(.white.opacity(0.35))
                }
                ForEach(0..<(offset + days), id: \.self) { i in
                    if i < offset { Color.clear.frame(height: 11) } else {
                        let d = i - offset + 1
                        VStack(spacing: 0) {
                            Text("\(d)").font(.system(size: 8.5, weight: d == today ? .bold : .medium)).monospacedDigit()
                                .foregroundStyle(d == today ? Color.black : .white.opacity(0.8))
                                .frame(width: 14, height: 11)
                                .background(Circle().fill(d == today ? Color.white : .clear).frame(width: 13, height: 13))
                        }
                        .overlay(alignment: .bottom) {
                            if prefs.calEventIndicators, cal.busyDays.contains(d), d != today {
                                Circle().fill(.white.opacity(0.6)).frame(width: 2.5, height: 2.5).offset(y: 2)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: 96, alignment: .topLeading)
    }
}

struct IdlePanel: View {
    var compact = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(ctx.date, format: .dateTime.hour().minute())
                        .font(.system(size: 38, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    Text(ctx.date, format: .dateTime.weekday(.wide).day().month(.wide))
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                if !compact {
                VStack(spacing: 5) {
                    Image(systemName: "music.note").font(.system(size: 18)).foregroundStyle(.white.opacity(0.3))
                    Text("Nothing playing").font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.35))
                }
                .frame(width: 96, height: 72)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))
                }
            }
            .frame(height: 96)
        }
    }
}

// MARK: - Pieces

struct Artwork: View {
    let image: NSImage?; let size: CGFloat; let radius: CGFloat
    var flip = false
    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .id(ObjectIdentifier(image))
                    .transition(flip ? .artFlip : .opacity)
            } else {
                LinearGradient(colors: [Color(white: 0.28), Color(white: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: size * 0.4, weight: .medium)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .animation(.spring(response: 0.55, dampingFraction: 0.8), value: image.map(ObjectIdentifier.init))
    }
}

struct FlipModifier: ViewModifier {
    var angle: Double
    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .opacity(abs(angle) < 90 ? 1 : 0)
    }
}
extension AnyTransition {
    /// New artwork flips in like a card turning over.
    static var artFlip: AnyTransition {
        .asymmetric(insertion: .modifier(active: FlipModifier(angle: -180), identity: FlipModifier(angle: 0)),
                    removal: .modifier(active: FlipModifier(angle: 180), identity: FlipModifier(angle: 0)))
    }
}

struct Waveform: View {
    var playing: Bool
    var fill: AnyShapeStyle
    @ObservedObject var live = LiveAudio.shared
    @ObservedObject var prefs = Prefs.shared
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let useLive = prefs.liveWaveform && live.running
            HStack(alignment: .center, spacing: 1.8) {
                ForEach(0..<5, id: \.self) { i in
                    let h: Double = !playing ? 0.22
                        : useLive ? 0.2 + 0.8 * Double(live.levels[i])
                        : 0.3 + 0.7 * abs(sin(t * (3.1 + Double(i) * 1.3) + Double(i) * 1.7))
                    Capsule().fill(fill).frame(width: 2.2).frame(maxHeight: .infinity).scaleEffect(y: h, anchor: .center)
                }
            }
        }
        .animation(.spring(response: 0.3), value: playing)
    }
}

struct LevelBar: View {
    var value: Double
    var fill: Color = .white
    var track: Color = .white.opacity(0.2)
    var glow = false
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(fill).frame(width: max(g.size.height, max(0, min(1, value)) * g.size.width))
                    .shadow(color: glow ? fill.opacity(0.8) : .clear, radius: 4)
                    .shadow(color: glow ? fill.opacity(0.4) : .clear, radius: 8)
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.9), value: value)
    }
}

struct Scrubber: View {
    var value: Double
    var onChange: (Double, Bool) -> Void
    @StateObject private var st = Box(false)
    private var dragging: Bool { get { st.v } nonmutating set { st.v = newValue } }
    var body: some View {
        GeometryReader { g in
            let h: CGFloat = dragging ? 7 : 4
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18)).frame(height: h)
                Capsule().fill(.white).frame(width: max(0, min(1, value)) * g.size.width, height: h)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in dragging = true; onChange(max(0, min(1, v.location.x / g.size.width)), false) }
                .onEnded { v in dragging = false; onChange(max(0, min(1, v.location.x / g.size.width)), true) })
            .animation(.spring(response: 0.25), value: dragging)
        }
    }
}

struct BatteryGlyph: View {
    var level: Int; var charging: Bool
    var body: some View {
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3.5).stroke(.white.opacity(0.45), lineWidth: 1).frame(width: 22, height: 11)
                RoundedRectangle(cornerRadius: 2)
                    .fill(charging ? Color.green : level <= 20 ? Color.red : Color.white)
                    .frame(width: max(2, 18 * CGFloat(level) / 100), height: 7).padding(.leading, 2)
                if charging {
                    Image(systemName: "bolt.fill").font(.system(size: 7, weight: .black)).foregroundStyle(.black)
                        .frame(width: 22)
                }
            }
            RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.45)).frame(width: 1.5, height: 4)
        }
    }
}

struct ControlButton: View {
    let icon: String; let size: CGFloat; let action: () -> Void
    @StateObject private var hv = Box(false)
    @StateObject private var pr = Box(false)
    private var hover: Bool { get { hv.v } nonmutating set { hv.v = newValue } }
    private var pressed: Bool { get { pr.v } nonmutating set { pr.v = newValue } }
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: size + 18, height: size + 14)
            .background(Circle().fill(.white.opacity(hover ? 0.1 : 0)))
            .scaleEffect(pressed ? 0.82 : 1)
            .contentShape(Circle())
            .onHover { hover = $0 }
            .onTapGesture {
                withAnimation(.spring(response: 0.2, dampingFraction: 0.5)) { pressed = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { pressed = false }
                }
                action()
            }
            .animation(.easeOut(duration: 0.15), value: hover)
    }
}

extension AnyTransition {
    static var blurFade: AnyTransition {
        .modifier(active: BlurFade(r: 6, o: 0, s: 0.6), identity: BlurFade(r: 0, o: 1, s: 1))
    }
}
struct BlurFade: ViewModifier {
    var r: CGFloat; var o: Double; var s: CGFloat
    func body(content: Content) -> some View { content.blur(radius: r).opacity(o).scaleEffect(s) }
}

extension NSImage {
    /// Average colors of the top and bottom halves, brightened — for the gradient waveform.
    var twoColors: (Color, Color)? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var px = [UInt8](repeating: 0, count: 8)
        guard let ctx = CGContext(data: &px, width: 1, height: 2, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 2))
        func c(_ o: Int) -> Color {
            var r = Double(px[o]) / 255, g = Double(px[o + 1]) / 255, b = Double(px[o + 2]) / 255
            let mx = max(r, g, b, 0.01), k = max(1, 0.9 / mx)
            r = min(1, r * k); g = min(1, g * k); b = min(1, b * k)
            return Color(red: r, green: g, blue: b)
        }
        return (c(4), c(0))
    }

    var averageColor: Color? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        // brighten so it reads on black
        var r = Double(px[0]) / 255, g = Double(px[1]) / 255, b = Double(px[2]) / 255
        let mx = max(r, g, b, 0.01), k = max(1, 0.85 / mx)
        r = min(1, r * k); g = min(1, g * k); b = min(1, b * k)
        return Color(red: r, green: g, blue: b)
    }
}

final class Box<T>: ObservableObject {
    @Published var v: T
    init(_ v: T) { self.v = v }
}

@MainActor
extension Track {
    /// Title with "(feat. …)", "- Remastered 2011", "(Live)" and similar extras removed when the user asks.
    var shownTitle: String {
        guard Prefs.shared.cleanTitles else { return title }
        var t = title
        let patterns = [
            #"\s*[\(\[](feat\.?|ft\.?|featuring|with)\s[^\)\]]*[\)\]]"#,
            #"\s*[\(\[][^\)\]]*(remaster|remastered|live|mono|stereo|deluxe|bonus|edit|version|explicit|clean|anniversary|demo)[^\)\]]*[\)\]]"#,
            #"\s+-\s+[^-]*(remaster|remastered|live|mono|stereo|single|radio edit|edit|version|demo|anniversary)[^-]*$"#,
        ]
        for p in patterns {
            t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return t.trimmingCharacters(in: .whitespaces).isEmpty ? title : t.trimmingCharacters(in: .whitespaces)
    }
    var shownArtist: String {
        guard Prefs.shared.cleanTitles else { return artist }
        let t = artist.replacingOccurrences(of: #"\s*(,|&|feat\.?|ft\.?).*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return t.isEmpty ? artist : t
    }
    var badge: String? {
        switch Prefs.shared.mediaBadge {
        case 1: return format.isEmpty ? nil : format
        case 2: return app
        default: return nil
        }
    }
}

/// Small pulsing mark for running agents, tinted by whichever tool is busy.
struct AgentSpinner: View {
    let tools: [AgentTool]
    var body: some View {
        let tint = tools.allSatisfy { $0 == .claude } ? AgentTool.claude.tint
            : tools.allSatisfy { $0 == .codex } ? AgentTool.codex.tint : Color.white
        Image(systemName: "asterisk").font(.system(size: 12, weight: .heavy)).foregroundStyle(tint)
            .shadow(color: tint.opacity(0.7), radius: 4)
            .symbolEffect(.pulse, options: .repeating)
            .frame(width: 16, height: 16)
    }
}

/// The tool's mark on a soft tinted tile.
struct AgentBadge: View {
    let tool: AgentTool
    var size: CGFloat = 20
    var busy = false
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(tool.tint.opacity(0.18))
            .overlay {
                Image(systemName: tool.symbol).font(.system(size: size * 0.5, weight: .heavy)).foregroundStyle(tool.tint)
                    .symbolEffect(.pulse, options: .repeating, isActive: busy)
            }
            .frame(width: size, height: size)
    }
}

/// Compact pill while agents work: their marks on the left, the longest run's time on the right.
struct AgentCompactLeft: View {
    let runs: [AgentRun]
    var body: some View {
        let tools = AgentTool.allCases.filter { t in runs.contains { $0.tool == t } }
        HStack(spacing: -4) {
            ForEach(tools) { t in AgentBadge(tool: t, size: 20, busy: true) }
        }
    }
}

struct AgentCompactRight: View {
    let runs: [AgentRun]
    var body: some View {
        HStack(spacing: 5) {
            if let since = runs.compactMap(\.since).min() {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(AgentFormat.elapsed(since: since, now: ctx.date))
                        .font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.8))
                }
            }
            if runs.count > 1 {
                Text("\(runs.count)").font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 5).frame(height: 15).background(Capsule().fill(Color.white.opacity(0.16)))
            }
        }
        .fixedSize()
    }
}

/// "▣ Claude  Nook" — who's running and where.
struct AgentHeader: View {
    let run: AgentRun
    var body: some View {
        HStack(spacing: 8) {
            AgentBadge(tool: run.tool, size: 20, busy: run.question == nil)
            Text(run.tool.short).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            Text(run.project).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 150, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Time since you asked, in a small chip — or an orange "?" while it waits on you.
struct AgentClock: View {
    let run: AgentRun
    var body: some View {
        if run.question != nil {
            HStack(spacing: 4) {
                Image(systemName: "questionmark").font(.system(size: 10, weight: .heavy))
                Text("Needs you").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.black).padding(.horizontal, 8).frame(height: 20)
            .background(Capsule().fill(Color.orange))
        } else if let since = run.since {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(AgentFormat.elapsed(since: since, now: ctx.date))
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 8).frame(height: 20)
                    .background(Capsule().fill(Color.white.opacity(0.1)))
            }
        }
    }
}

/// Hover card under the header: what you asked, then the open question or the task list.
struct AgentDetail: View {
    let runs: [AgentRun]
    static let maxTasks = 4
    static let indent: CGFloat = 28
    static let headerH: CGFloat = 30, titleH: CGFloat = 20, progressH: CGFloat = 14, questionH: CGFloat = 40

    static func bodyHeight(_ r: AgentRun) -> CGFloat {
        let line = IslandModel.agentLine
        var h: CGFloat = r.title != nil ? titleH : 0
        if r.question != nil { h += questionH }
        else if !r.tasks.isEmpty { h += progressH + CGFloat(min(r.tasks.count, maxTasks)) * line }
        else if r.title == nil { h += line }
        return h
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(runs.enumerated()), id: \.element.id) { i, r in
                if i > 0 {
                    HStack { AgentHeader(run: r); Spacer(); AgentClock(run: r) }
                        .frame(height: Self.headerH, alignment: .bottom)
                }
                content(r)
            }
        }
        .padding(.top, 2).padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder func content(_ r: AgentRun) -> some View {
        let line = IslandModel.agentLine
        if let t = r.title {
            Text("“\(t)”").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                .lineLimit(1).truncationMode(.tail).padding(.leading, Self.indent).frame(height: Self.titleH, alignment: .center)
        }
        if let q = r.question {
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.orange).frame(width: 3)
                Text(q).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, Self.indent).padding(.top, 4).frame(height: Self.questionH, alignment: .topLeading)
        } else if !r.tasks.isEmpty {
            let done = r.tasks.filter { $0.state == .done }.count
            HStack(spacing: 8) {
                GeometryReader { g in
                    Capsule().fill(Color.white.opacity(0.1))
                        .overlay(alignment: .leading) {
                            Capsule().fill(r.tool.tint).frame(width: max(4, g.size.width * CGFloat(done) / CGFloat(r.tasks.count)))
                        }
                }
                .frame(height: 3)
                Text("\(done)/\(r.tasks.count)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.leading, Self.indent).frame(height: Self.progressH)
            ForEach(Array(Self.window(r.tasks).enumerated()), id: \.offset) { _, t in
                HStack(spacing: 8) {
                    Group {
                        switch t.state {
                        case .done: Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.black)
                                .frame(width: 13, height: 13).background(Circle().fill(Color.green.opacity(0.85)))
                        case .active: Circle().fill(r.tool.tint).frame(width: 7, height: 7)
                                .shadow(color: r.tool.tint, radius: 3)
                                .frame(width: 13, height: 13).background(Circle().stroke(r.tool.tint.opacity(0.5), lineWidth: 1.5))
                        case .pending: Circle().stroke(Color.white.opacity(0.25), lineWidth: 1.5).frame(width: 12, height: 12)
                        }
                    }
                    .frame(width: 20)
                    Text(t.text).font(.system(size: 12, weight: t.state == .active ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(t.state == .done ? 0.4 : t.state == .active ? 1 : 0.6))
                        .lineLimit(1).truncationMode(.tail)
                }
                .padding(.leading, 4).frame(height: line)
            }
        } else if r.title == nil {
            Text("Working…").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                .padding(.leading, Self.indent).frame(height: line)
        }
    }

    /// Up to `maxTasks` steps, centred on the one in progress.
    static func window(_ tasks: [AgentTask]) -> ArraySlice<AgentTask> {
        guard tasks.count > maxTasks else { return tasks[...] }
        let focus = tasks.firstIndex { $0.state != .done } ?? tasks.count - 1
        let start = min(max(0, focus - 1), tasks.count - maxTasks)
        return tasks[start..<start + maxTasks]
    }
}

/// "$6.46 today · ≈ $418 this month" — AI spending at a glance.
struct UsageRow: View {
    let f: Forecast
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
                    .frame(width: 20)
                Text(AgentFormat.cost(f.today)).foregroundStyle(.white.opacity(0.9))
                Text("today").foregroundStyle(.white.opacity(0.4))
                Spacer(minLength: 8)
                Text("≈ \(AgentFormat.cost(f.monthProjected))").foregroundStyle(.white.opacity(0.9))
                Text("this month").foregroundStyle(.white.opacity(0.4))
            }
            .font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1)
            .frame(maxHeight: .infinity)
        }
    }
}
