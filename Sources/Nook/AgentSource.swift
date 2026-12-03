import Foundation
import SwiftUI

/// Coding agents Nook keeps an eye on.
enum AgentTool: String, CaseIterable, Identifiable {
    case claude = "Claude Code", codex = "Codex"
    var id: String { rawValue }
    var short: String { self == .claude ? "Claude" : "Codex" }
    var symbol: String { self == .claude ? "asterisk" : "chevron.left.forwardslash.chevron.right" }
    var tint: Color { self == .claude ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color(red: 0.45, green: 0.62, blue: 1.0) }
}

/// A finished (or blocked) agent run, shown in the island.
struct AgentEvent: Equatable {
    var tool: AgentTool
    var project: String
    var needsInput = false
}

/// One step of an agent's task list.
struct AgentTask: Equatable {
    enum State: Equatable { case pending, active, done }
    var text: String
    var state: State
}

/// An agent that's working right now, or waiting on an answer from you.
struct AgentRun: Equatable, Identifiable {
    var id: String
    var tool: AgentTool
    var project: String
    var title: String?
    var since: Date?
    var tasks: [AgentTask] = []
    var question: String?
}

/// Token counts for one model. Claude's `input` excludes cache; Codex's is split out the same way.
struct Tally: Equatable {
    var input = 0, cacheWrite5m = 0, cacheWrite1h = 0, cacheRead = 0, output = 0
    var cost = 0.0, priced = true
    var tokens: Int { input + cacheWrite5m + cacheWrite1h + cacheRead + output }
    static func + (a: Tally, b: Tally) -> Tally {
        Tally(input: a.input + b.input, cacheWrite5m: a.cacheWrite5m + b.cacheWrite5m, cacheWrite1h: a.cacheWrite1h + b.cacheWrite1h,
              cacheRead: a.cacheRead + b.cacheRead, output: a.output + b.output, cost: a.cost + b.cost, priced: a.priced && b.priced)
    }
}

/// One plan limit window, as Codex reports it.
struct UsageLimit: Equatable {
    var usedPercent: Double
    var windowMinutes: Int
    var resetsAt: Date
    var current: Double { Date() >= resetsAt ? 0 : usedPercent }
}

/// API list prices in USD per million tokens. Subscriptions aren't billed this way, so
/// these turn token counts into an "if this were API usage" estimate.
struct Price {
    let input, output, cacheRead: Double
    var cacheWrite5m: Double { input * 1.25 }
    var cacheWrite1h: Double { input * 2 }

    static func of(_ model: String) -> Price? {
        let m = model.lowercased()
        // Most specific names first.
        let table: [(String, Price)] = [
            ("claude-opus-5-5", Price(input: 4, output: 20, cacheRead: 0.20)),
            ("claude-opus-5", Price(input: 5, output: 25, cacheRead: 0.50)),
            ("claude-sonnet-5-5", Price(input: 2, output: 10, cacheRead: 0.10)),
            ("claude-haiku-5-5", Price(input: 0.10, output: 0.50, cacheRead: 0.01)),
            ("claude-fable-5-2", Price(input: 8, output: 40, cacheRead: 0.20)),
            ("gpt-6.2-sol", Price(input: 2, output: 10, cacheRead: 0.10)),
            ("gpt-6.2-astra", Price(input: 8, output: 40, cacheRead: 0.40)),
        ]
        return table.first { m.hasPrefix($0.0) }?.1
    }

    /// Rows for the settings page.
    static let listed: [(String, Price)] = [
        ("Claude Opus 5.5", of("claude-opus-5-5")!), ("Claude Sonnet 5.5", of("claude-sonnet-5-5")!),
        ("Claude Haiku 5.5", of("claude-haiku-5-5")!), ("Claude Fable 5.2", of("claude-fable-5-2")!),
        ("GPT-6.2 Sol", of("gpt-6.2-sol")!), ("GPT-6.2 Astra", of("gpt-6.2-astra")!),
    ]
}

/// Watches Claude Code and Codex on this Mac by reading the logs they already write:
/// ~/.claude (sessions + project transcripts) and ~/.codex/sessions. Nothing is sent anywhere
/// and no credentials are read.
@MainActor
final class AgentSource: ObservableObject {
    static let shared = AgentSource()

    @Published private(set) var running: [AgentTool: Int] = [:]
    @Published private(set) var runs: [AgentRun] = []
    @Published private(set) var today: [AgentTool: [String: Tally]] = [:]
    @Published private(set) var week: [AgentTool: [String: Tally]] = [:]
    /// Last 30 days (plus today), per local day and tool.
    @Published private(set) var daily: [Date: [AgentTool: Tally]] = [:]
    @Published private(set) var codexLimits: (primary: UsageLimit?, weekly: UsageLimit?) = (nil, nil)
    @Published private(set) var codexPlan: String?
    @Published private(set) var installed: Set<AgentTool> = []

    var onFinish: ((AgentEvent) -> Void)?
    var runningCount: Int { running.values.reduce(0, +) }

    private let scanner = Scanner()
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    /// Scan on the calling thread and publish at once (used by --snapshot).
    func scanNow() {
        var r = scanner.scan()
        while scanner.backlog { r = scanner.scan() }
        apply(r)
    }

    private func apply(_ r: Scanner.Result) {
        if running != r.running { running = r.running }
        if runs != r.runs {
            runs = r.runs
            nookLog("agents " + r.runs.map { "\($0.tool.short)/\($0.project) tasks=\($0.tasks.count) q=\($0.question != nil)" }.joined(separator: ", "))
        }
        if today != r.today { today = r.today }
        if week != r.week { week = r.week }
        if daily != r.daily { daily = r.daily }
        if codexLimits.primary != r.limits.0 || codexLimits.weekly != r.limits.1 { codexLimits = r.limits }
        if codexPlan != r.plan { codexPlan = r.plan }
        if installed != r.installed { installed = r.installed }
        for e in r.finished { onFinish?(e) }
    }

    private var busy = false
    private func poll() {
        guard !busy else { return }
        busy = true
        let s = scanner
        DispatchQueue.global(qos: .utility).async {
            let r = s.scan()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                self.apply(r)
            }
        }
    }

    /// Cost and tokens for one local day; `tool` nil means both tools.
    func day(_ d: Date, _ tool: AgentTool?) -> Tally {
        let tools = daily[d] ?? [:]
        return tool.map { tools[$0] ?? Tally() } ?? tools.values.reduce(Tally(), +)
    }

    /// The last `n` days ending today, oldest first.
    func lastDays(_ n: Int, now: Date = Date()) -> [Date] {
        let cal = Calendar.current, today = cal.startOfDay(for: now)
        return (0..<n).reversed().map { cal.date(byAdding: .day, value: -$0, to: today)! }
    }

    func forecast(_ tool: AgentTool?, now: Date = Date()) -> Forecast {
        Forecast.make(days: lastDays(31, now: now).map { ($0, day($0, tool)) }, now: now)
    }

    func total(_ t: AgentTool, week w: Bool) -> Tally {
        (w ? week : today)[t, default: [:]].values.reduce(Tally(), +)
    }
}

/// Off-main log reader. Files are read incrementally: each poll only parses new lines.
final class Scanner: @unchecked Sendable {
    struct Result {
        var running: [AgentTool: Int] = [:]
        var runs: [AgentRun] = []
        var today: [AgentTool: [String: Tally]] = [:]
        var week: [AgentTool: [String: Tally]] = [:]
        var daily: [Date: [AgentTool: Tally]] = [:]
        var limits: (UsageLimit?, UsageLimit?) = (nil, nil)
        var plan: String?
        var installed: Set<AgentTool> = []
        var finished: [AgentEvent] = []
    }

    private let home = FileManager.default.homeDirectoryForCurrentUser.path
    private let fm = FileManager.default
    private var offsets: [String: UInt64] = [:]
    private var primed = false
    private(set) var backlog = false   // some file still has unread history

    // Usage buckets: local day start -> tool -> model -> tally.
    private var days: [Date: [AgentTool: [String: Tally]]] = [:]
    private var seenClaude = Set<String>()

    // Codex per-file state.
    private struct CodexFile {
        var model = "", cwd = "", busy = false, lastRaw = [0, 0, 0]
        var since: Date?, title: String?, tasks: [AgentTask] = []
    }
    private var codex: [String: CodexFile] = [:]
    private var limits: (UsageLimit?, UsageLimit?, Date) = (nil, nil, .distantPast)
    private var plan: String?

    // Claude sessions: pid file -> last status; session id -> last open question.
    private var claudeStatus: [String: String] = [:]
    private var claudeAsked: [String: String] = [:]
    // Claude transcripts, by session id: the task list and questions still waiting for an answer.
    private struct ClaudeFile {
        var tasks: [AgentTask] = [], pending: [String: String] = [:], seen = Set<String>()
        var prompt: String?, promptAt: Date?     // what you last asked, and when
    }
    private var claudeFiles: [String: ClaudeFile] = [:]

    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    func scan() -> Result { autoreleasepool { scanInner() } }

    private func scanInner() -> Result {
        var r = Result()
        backlog = false
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        // Keep 30 days of history: enough for the chart and the whole current month.
        let cutoff = cal.date(byAdding: .day, value: -30, to: todayStart)!
        let weekStart = cal.date(byAdding: .day, value: -6, to: todayStart)!
        scanClaudeUsage(since: cutoff)
        scanCodex(since: cutoff, into: &r)
        scanClaudeSessions(into: &r)
        if fm.fileExists(atPath: home + "/.claude") { r.installed.insert(.claude) }
        if fm.fileExists(atPath: home + "/.codex") { r.installed.insert(.codex) }

        days = days.filter { $0.key >= cutoff }
        for (day, tools) in days {
            for (tool, models) in tools {
                for (model, t) in models {
                    r.daily[day, default: [:]][tool, default: Tally()] = r.daily[day, default: [:]][tool, default: Tally()] + t
                    guard day >= weekStart else { continue }
                    r.week[tool, default: [:]][model, default: Tally()] = r.week[tool, default: [:]][model, default: Tally()] + t
                    if day == todayStart {
                        r.today[tool, default: [:]][model, default: Tally()] = r.today[tool, default: [:]][model, default: Tally()] + t
                    }
                }
            }
        }
        r.limits = (limits.0, limits.1)
        r.plan = plan
        // History is still being caught up on: don't alert for runs that ended long ago.
        if !primed {
            r.finished = []
            r.runs = r.runs.map { var x = $0; x.tasks = []; x.question = nil; return x }   // may be stale until caught up
        }
        if !backlog { primed = true }
        return r
    }

    // MARK: shared helpers

    private func add(_ t: Tally, tool: AgentTool, model: String, at date: Date) {
        let day = Calendar.current.startOfDay(for: date)
        days[day, default: [:]][tool, default: [:]][model, default: Tally()] = days[day, default: [:]][tool, default: [:]][model, default: Tally()] + t
    }

    /// New complete lines appended to `path` since the last read.
    private func newLines(_ path: String) -> [Substring] {
        guard let h = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? h.close() }
        let start = offsets[path] ?? 0
        guard let end = try? h.seekToEnd(), end > start else {
            if let end = try? h.seekToEnd(), end < start { offsets[path] = 0 }   // truncated / replaced
            return []
        }
        try? h.seek(toOffset: start)
        // Big backlogs are read 4 MB at a time; the next poll picks up the rest.
        let want = Int(min(end - start, 4 << 20))
        if want < Int(end - start) { backlog = true }
        guard let data = try? h.read(upToCount: want) else { return [] }
        guard let nl = data.lastIndex(of: 0x0A) else {
            if data.count == 4 << 20 { offsets[path] = start + UInt64(data.count) }   // one absurdly long line: skip it
            return []
        }
        let used = data[data.startIndex...nl]
        offsets[path] = start + UInt64(used.count)
        return String(decoding: used, as: UTF8.self).split(separator: "\n")
    }

    private func json(_ s: Substring) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
    }

    private func modified(_ path: String) -> Date {
        ((try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date) ?? .distantPast
    }

    // MARK: Claude Code

    private func scanClaudeUsage(since cutoff: Date) {
        let root = home + "/.claude/projects"
        guard let walk = fm.enumerator(atPath: root) else { return }
        // Transcripts sit in each project folder; subagent runs one or two levels deeper.
        while let rel = walk.nextObject() as? String {
            if walk.level > 5 { walk.skipDescendants(); continue }
            guard rel.hasSuffix(".jsonl") else { continue }
            do {
                let path = root + "/" + rel
                if offsets[path] == nil && modified(path) < cutoff { continue }
                let sid = ((rel as NSString).lastPathComponent as NSString).deletingPathExtension
                var cf = claudeFiles[sid] ?? ClaudeFile()
                defer { claudeFiles[sid] = cf }
                for line in newLines(path) {
                    let assistant = line.contains("\"assistant\"")
                    let tooly = assistant && (line.contains("update_plan") || line.contains("TodoWrite") || line.contains("AskUserQuestion"))
                    let answer = !cf.pending.isEmpty && line.contains("\"tool_use_id\"")
                    let prompt = !assistant && line.contains("\"type\":\"user\"") && !line.contains("\"tool_use_id\"")
                    guard tooly || answer || prompt || (assistant && line.contains("\"usage\"")), let o = json(line) else { continue }
                    if tooly || answer { track(o, &cf) }
                    if prompt { trackPrompt(o, &cf); continue }
                    guard (o["type"] as? String) == "assistant",
                          let msg = o["message"] as? [String: Any], let u = msg["usage"] as? [String: Any],
                          let model = msg["model"] as? String, model.hasPrefix("claude") else { continue }
                    let key = "\(msg["id"] as? String ?? "")|\(o["requestId"] as? String ?? "")"
                    guard seenClaude.insert(key).inserted else { continue }
                    let date = (o["timestamp"] as? String).flatMap(iso.date(from:)) ?? Date()
                    guard date >= cutoff else { continue }
                    var t = Tally()
                    t.input = u["input_tokens"] as? Int ?? 0
                    t.cacheRead = u["cache_read_input_tokens"] as? Int ?? 0
                    t.output = u["output_tokens"] as? Int ?? 0
                    if let cc = u["cache_creation"] as? [String: Any] {
                        t.cacheWrite5m = cc["ephemeral_5m_input_tokens"] as? Int ?? 0
                        t.cacheWrite1h = cc["ephemeral_1h_input_tokens"] as? Int ?? 0
                    } else {
                        t.cacheWrite5m = u["cache_creation_input_tokens"] as? Int ?? 0
                    }
                    let fast = (u["speed"] as? String) == "fast"
                    if let p = Price.of(model) {
                        let base = Double(t.input) * p.input + Double(t.cacheWrite5m) * p.cacheWrite5m
                            + Double(t.cacheWrite1h) * p.cacheWrite1h + Double(t.cacheRead) * p.cacheRead + Double(t.output) * p.output
                        t.cost = base / 1_000_000 * (fast ? 2 : 1)
                    } else { t.priced = false }
                    add(t, tool: .claude, model: model, at: date)
                }
            }
        }
        if seenClaude.count > 200_000 { seenClaude.removeAll() }
    }

    /// Remembers the latest thing you typed (not tool results, commands or reminders).
    private func trackPrompt(_ o: [String: Any], _ cf: inout ClaudeFile) {
        guard o["type"] as? String == "user", o["isMeta"] as? Bool != true, o["isSidechain"] as? Bool != true,
              let msg = o["message"] as? [String: Any] else { return }
        let text: String? = (msg["content"] as? String)
            ?? (msg["content"] as? [[String: Any]])?.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                .first { !$0.hasPrefix("<") }
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, !t.hasPrefix("<") else { return }
        cf.prompt = t.split(separator: "\n").first.map(String.init)
        cf.promptAt = (o["timestamp"] as? String).flatMap(iso.date(from:))
        cf.tasks = []          // a new request starts a new list; the old one doesn't carry over
    }

    /// Follows task-list updates and open questions in a Claude transcript entry.
    private func track(_ o: [String: Any], _ cf: inout ClaudeFile) {
        guard let msg = o["message"] as? [String: Any], let content = msg["content"] as? [[String: Any]] else { return }
        let type = o["type"] as? String
        for c in content {
            if type == "user", c["type"] as? String == "tool_result", let id = c["tool_use_id"] as? String {
                cf.pending[id] = nil
            }
            guard type == "assistant", c["type"] as? String == "tool_use", let id = c["id"] as? String,
                  let name = c["name"] as? String, let input = c["input"] as? [String: Any],
                  cf.seen.insert(id).inserted else { continue }
            if name == "AskUserQuestion" {
                let qs = input["questions"] as? [[String: Any]]
                cf.pending[id] = qs?.first?["question"] as? String ?? "Claude has a question"
            } else if name.hasSuffix("update_plan") || name == "TodoWrite" {
                Self.applyPlan(input, to: &cf.tasks)
            }
        }
    }

    /// Plan updates come as a whole list (`items` / `todos` / `plan`) or as moves
    /// (`advance`, or 1-based `done` + `start`).
    static func applyPlan(_ input: [String: Any], to tasks: inout [AgentTask]) {
        func state(_ s: String?) -> AgentTask.State { s == "completed" ? .done : s == "in_progress" ? .active : .pending }
        if let list = (input["items"] ?? input["todos"] ?? input["plan"]) as? [[String: Any]] {
            tasks = list.compactMap { i in
                guard let t = (i["content"] ?? i["step"]) as? String else { return nil }
                return AgentTask(text: t, state: state(i["status"] as? String))
            }
        }
        if input["advance"] as? Bool == true {
            if let a = tasks.firstIndex(where: { $0.state == .active }) { tasks[a].state = .done }
            if let n = tasks.firstIndex(where: { $0.state == .pending }) { tasks[n].state = .active }
        }
        for n in input["done"] as? [Int] ?? [] where tasks.indices.contains(n - 1) { tasks[n - 1].state = .done }
        if let n = input["start"] as? Int, tasks.indices.contains(n - 1) {
            for i in tasks.indices where tasks[i].state == .active { tasks[i].state = .done }
            tasks[n - 1].state = .active
        }
    }

    /// ~/.claude/sessions/<pid>.json says whether each open Claude Code session is busy.
    private func scanClaudeSessions(into r: inout Result) {
        let dir = home + "/.claude/sessions"
        var now: [String: String] = [:]
        var asked: [String: String] = [:]
        var count = 0
        for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".json") {
            guard let data = fm.contents(atPath: dir + "/" + f),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            if let pid = o["pid"] as? Int32 ?? (o["pid"] as? Int).map(Int32.init), kill(pid, 0) != 0 { continue }
            let status = o["status"] as? String ?? ""
            now[f] = status
            let sid = o["sessionId"] as? String ?? f
            let cwd = o["cwd"] as? String ?? ""
            let project = cwd.isEmpty ? (o["name"] as? String ?? "Claude Code") : (cwd as NSString).lastPathComponent
            let cf = claudeFiles[sid]
            let question = cf?.pending.sorted { $0.key < $1.key }.first?.value
                ?? (status.contains("wait") || status.contains("input") ? "Waiting for you" : nil)
            asked[sid] = question
            if status == "busy" && question == nil { count += 1 }
            if primed, let q = question, claudeAsked[sid] != q {
                r.finished.append(AgentEvent(tool: .claude, project: project, needsInput: true))
            } else if primed, question == nil, claudeStatus[f] == "busy", status != "busy" {
                r.finished.append(AgentEvent(tool: .claude, project: project))
            }
            if status != "busy", claudeStatus[f] == "busy", var c = claudeFiles[sid] {
                for i in c.tasks.indices { c.tasks[i].state = .done }
                claudeFiles[sid] = c
            }
            if status == "busy" || question != nil {
                let ms = (o["statusUpdatedAt"] as? NSNumber)?.doubleValue
                let tasks = cf?.tasks ?? []
                r.runs.append(AgentRun(id: sid, tool: .claude, project: project, title: cf?.prompt ?? o["name"] as? String,
                                       since: cf?.promptAt ?? ms.map { Date(timeIntervalSince1970: $0 / 1000) },
                                       tasks: tasks.contains { $0.state != .done } ? tasks : [], question: question))
            }
        }
        claudeStatus = now
        claudeAsked = asked
        if count > 0 { r.running[.claude] = count }
    }

    // MARK: Codex

    private func scanCodex(since cutoff: Date, into r: inout Result) {
        let root = home + "/.codex/sessions"
        var files: [String] = []
        var day = cutoff
        let cal = Calendar.current
        while day <= Date() {
            let c = cal.dateComponents([.year, .month, .day], from: day)
            let dir = String(format: "%@/%04d/%02d/%02d", root, c.year!, c.month!, c.day!)
            for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".jsonl") { files.append(dir + "/" + f) }
            day = cal.date(byAdding: .day, value: 1, to: day)!
        }
        var busy = 0
        for path in files {
            var st = codex[path] ?? CodexFile()
            for line in newLines(path) {
                guard line.contains("\"token_count\"") || line.contains("\"turn_context\"") || line.contains("\"task_")
                        || line.contains("\"turn_aborted\"") || line.contains("thread_settings")
                        || line.contains("\"role\":\"user\"") || line.contains("update_plan") else { continue }
                guard let o = json(line), let p = o["payload"] as? [String: Any] else { continue }
                let type = o["type"] as? String
                let ptype = p["type"] as? String
                let date = (o["timestamp"] as? String).flatMap(iso.date(from:)) ?? Date()
                if type == "response_item" {
                    if ptype == "message", p["role"] as? String == "user", let parts = p["content"] as? [[String: Any]],
                       let text = parts.compactMap({ $0["text"] as? String }).first(where: { !$0.hasPrefix("<") }) {
                        st.title = text.split(separator: "\n").first.map(String.init)
                        st.tasks = []
                    } else if ptype == "function_call", p["name"] as? String == "update_plan",
                              let args = (p["arguments"] as? String).flatMap({ $0.data(using: .utf8) }),
                              let input = (try? JSONSerialization.jsonObject(with: args)) as? [String: Any] {
                        Self.applyPlan(input, to: &st.tasks)
                    }
                    continue
                }
                if type == "turn_context" {
                    if let c = p["cwd"] as? String { st.cwd = c }
                    if let m = p["model"] as? String { st.model = m }
                    continue
                }
                switch ptype {
                case "thread_settings_applied":
                    if let s = p["thread_settings"] as? [String: Any], let m = s["model"] as? String { st.model = m }
                case "task_started":
                    st.busy = true
                    st.since = date
                case "task_complete", "turn_aborted":
                    if primed && st.busy && ptype == "task_complete" && !st.model.contains("review") {
                        let project = st.cwd.isEmpty ? "Codex" : (st.cwd as NSString).lastPathComponent
                        r.finished.append(AgentEvent(tool: .codex, project: project))
                    }
                    st.busy = false
                case "token_count":
                    if let rl = p["rate_limits"] as? [String: Any], date >= limits.2 {
                        limits = (limit(rl["primary"]), limit(rl["secondary"]), date)
                        if let pt = rl["plan_type"] as? String { plan = pt }
                    }
                    guard let info = p["info"] as? [String: Any], let tot = info["total_token_usage"] as? [String: Any] else { break }
                    // Totals are cumulative per session: count only what's new since the last event.
                    let raw = [tot["input_tokens"] as? Int ?? 0, tot["cached_input_tokens"] as? Int ?? 0, tot["output_tokens"] as? Int ?? 0]
                    let dIn = max(0, raw[0] - st.lastRaw[0]), dCached = max(0, raw[1] - st.lastRaw[1]), dOut = max(0, raw[2] - st.lastRaw[2])
                    st.lastRaw = raw
                    guard dIn + dOut > 0, date >= cutoff else { break }
                    var t = Tally()
                    t.cacheRead = min(dCached, dIn)
                    t.input = dIn - t.cacheRead
                    t.output = dOut
                    let model = st.model.isEmpty ? "codex" : st.model
                    if let pr = Price.of(model) {
                        t.cost = (Double(t.input) * pr.input + Double(t.cacheRead) * pr.cacheRead + Double(t.output) * pr.output) / 1_000_000
                    } else { t.priced = false }
                    add(t, tool: .codex, model: model, at: date)
                default: break
                }
            }
            // A run that stopped writing for 15 minutes is treated as gone (crashed or closed).
            if st.busy && Date().timeIntervalSince(modified(path)) > 900 { st.busy = false }
            // Auto-review threads run beside your task: don't count them as runs of their own.
            if st.busy && !st.model.contains("review") {
                busy += 1
                r.runs.append(AgentRun(id: path, tool: .codex, project: st.cwd.isEmpty ? "Codex" : (st.cwd as NSString).lastPathComponent,
                                       title: st.title, since: st.since,
                                       tasks: st.tasks.contains { $0.state != .done } ? st.tasks : []))
            }
            codex[path] = st
        }
        if busy > 0 { r.running[.codex] = busy }
    }

    private func limit(_ any: Any?) -> UsageLimit? {
        guard let d = any as? [String: Any], let used = (d["used_percent"] as? NSNumber)?.doubleValue,
              let reset = (d["resets_at"] as? NSNumber)?.doubleValue else { return nil }
        return UsageLimit(usedPercent: used, windowMinutes: (d["window_minutes"] as? NSNumber)?.intValue ?? 0,
                          resetsAt: Date(timeIntervalSince1970: reset))
    }
}

enum AgentFormat {
    static func tokens(_ n: Int) -> String {
        switch n {
        case 1_000_000_000...: return String(format: "%.1fB", Double(n) / 1e9)
        case 1_000_000...: return String(format: "%.1fM", Double(n) / 1e6)
        case 1_000...: return String(format: "%.0fK", Double(n) / 1e3)
        default: return "\(n)"
        }
    }
    static func cost(_ c: Double) -> String { c >= 100 ? String(format: "$%.0f", c) : String(format: "$%.2f", c) }
    static func price(_ p: Double) -> String { p < 1 ? String(format: "$%.2f", p) : String(format: "$%g", p) }
    static func elapsed(since d: Date, now: Date = Date()) -> String {
        let s = max(0, Int(now.timeIntervalSince(d)))
        return s >= 3600 ? String(format: "%dh %02dm", s / 3600, (s % 3600) / 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    static func when(_ d: Date, now: Date = Date()) -> String {
        let s = max(0, d.timeIntervalSince(now))
        let h = Int(s) / 3600, m = (Int(s) % 3600) / 60
        if h >= 24 { return "\(h / 24)d \(h % 24)h" }
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
    static func resets(_ d: Date) -> String {
        let s = d.timeIntervalSinceNow
        if s <= 0 { return "" }
        let h = Int(s) / 3600, m = (Int(s) % 3600) / 60
        if h >= 24 { return "resets in \(h / 24)d \(h % 24)h" }
        return h > 0 ? "resets in \(h)h \(m)m" : "resets in \(m)m"
    }
    static func model(_ m: String) -> String {
        let known: [String: String] = [
            "claude-opus-5-5": "Opus 5.5", "claude-opus-5": "Opus 5", "claude-sonnet-5-5": "Sonnet 5.5",
            "claude-haiku-5-5": "Haiku 5.5", "claude-fable-5-2": "Fable 5.2",
            "gpt-6.2-sol": "GPT-6.2 Sol", "gpt-6.2-astra": "GPT-6.2 Astra", "codex-auto-review": "Auto review",
        ]
        if let v = known[m] { return v }
        return known.filter { m.hasPrefix($0.key) }.max { $0.key.count < $1.key.count }?.value ?? m
    }
}

/// Where spending is heading, from the recent daily pace.
struct Forecast: Equatable {
    var today = 0.0            // so far today
    var pace = 0.0             // average per day, last 7 full days (or as many as there are)
    var paceDays = 0
    var todayProjected = 0.0   // today if the rest of the day goes at the usual pace
    var monthSoFar = 0.0
    var monthProjected = 0.0
    var last30 = 0.0
    var trend = 0.0            // last 7 days vs the 7 before, as a fraction (+0.2 = 20% more)

    static func make(days: [(Date, Tally)], now: Date) -> Forecast {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var f = Forecast()
        let byDay = Dictionary(days, uniquingKeysWith: +)
        func cost(_ back: Int) -> Double { byDay[cal.date(byAdding: .day, value: -back, to: today)!]?.cost ?? 0 }
        f.today = cost(0)
        // Pace: the last 7 full days, but don't count days from before you first used anything.
        let firstUse = (1...30).last { cost($0) > 0 } ?? 0
        f.paceDays = min(7, firstUse)
        let recent = (1...7).map(cost).reduce(0, +)
        f.pace = f.paceDays > 0 ? (1...f.paceDays).map(cost).reduce(0, +) / Double(f.paceDays) : f.today
        let previous = (8...14).map(cost).reduce(0, +)
        f.trend = previous > 0 && firstUse >= 14 ? recent / previous - 1 : 0
        let dayFraction = now.timeIntervalSince(today) / 86400
        f.todayProjected = f.today + f.pace * max(0, 1 - dayFraction)
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: now))!
        f.monthSoFar = byDay.filter { $0.key >= monthStart }.values.reduce(0) { $0 + $1.cost }
        let daysInMonth = Double(cal.range(of: .day, in: .month, for: now)!.count)
        let dayOfMonth = Double(cal.component(.day, from: now))
        f.monthProjected = f.monthSoFar + f.pace * (daysInMonth - dayOfMonth + max(0, 1 - dayFraction))
        f.last30 = (0...29).map(cost).reduce(0, +)
        return f
    }
}

extension UsageLimit {
    /// Where this window ends up at reset if usage keeps its current pace, and when it would hit 100%.
    func outlook(now: Date = Date()) -> (atReset: Double, runsOut: Date?)? {
        let window = Double(windowMinutes) * 60
        guard window > 0, now < resetsAt else { return nil }
        let elapsed = window - resetsAt.timeIntervalSince(now)
        guard elapsed > window * 0.05, usedPercent > 0 else { return nil }   // too early to tell
        let rate = usedPercent / elapsed
        let atReset = usedPercent + rate * resetsAt.timeIntervalSince(now)
        let out = usedPercent >= 100 ? now : now.addingTimeInterval((100 - usedPercent) / rate)
        return (atReset, out < resetsAt ? out : nil)
    }
}
