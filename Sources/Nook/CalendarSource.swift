import Foundation
import EventKit
import AppKit
import SwiftUI

struct CalEvent: Equatable, Identifiable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var color: Color
    var location: String?
    var calID: String = ""
}

struct CalInfo: Identifiable, Equatable {
    var id: String
    var title: String
    var color: Color
    var source: String
}

/// Reads upcoming events with EventKit and fires alerts shortly before they start.
@MainActor
final class CalendarSource: ObservableObject {
    static let shared = CalendarSource()
    @Published private(set) var authorized = false
    @Published private(set) var denied = false
    @Published private(set) var calendars: [CalInfo] = []
    @Published private(set) var upcoming: [CalEvent] = []
    @Published private(set) var lockUpcoming: [CalEvent] = []
    @Published private(set) var busyDays: Set<Int> = []     // days this month that have events

    var onAlert: ((CalEvent) -> Void)?
    private let store = EKEventStore()
    private let prefs = Prefs.shared
    private var timer: Timer?
    private var alerted: Set<String> = []
    private var lastCalCount = -1

    func start() {
        refreshAuth()
        if authorized { begin() }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func requestAccess() {
        store.requestFullAccessToEvents { _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.refreshAuth()
                if self.authorized { self.begin() }
            } }
        }
    }

    private func refreshAuth() {
        let s = EKEventStore.authorizationStatus(for: .event)
        authorized = s == .fullAccess
        denied = s == .denied || s == .restricted
        nookLog("calendar auth status=\(s.rawValue)")
    }

    private func begin() {
        reload()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        guard authorized else { return }
        calendars = store.calendars(for: .event).map {
            CalInfo(id: $0.calendarIdentifier, title: $0.title, color: Color(nsColor: $0.color ?? .systemBlue), source: $0.source?.title ?? "")
        }.sorted { ($0.source, $0.title) < ($1.source, $1.title) }

        if calendars.count != lastCalCount { lastCalCount = calendars.count; nookLog("calendar calendars=\(calendars.count)") }
        let disabled = Set(prefs.calDisabled)
        let cals = store.calendars(for: .event).filter { !disabled.contains($0.calendarIdentifier) }
        guard !cals.isEmpty else { upcoming = []; return }
        let now = Date()
        let endOfDay = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now.addingTimeInterval(86400)
        let pred = store.predicateForEvents(withStart: now.addingTimeInterval(-60), end: max(endOfDay, now.addingTimeInterval(6 * 3600)), calendars: cals)
        let events = store.events(matching: pred)
            .filter { $0.endDate > now && !(prefs.calHideAllDay && $0.isAllDay) && $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .map { CalEvent(id: ($0.eventIdentifier ?? UUID().uuidString) + "\($0.startDate.timeIntervalSince1970)",
                            title: $0.title ?? "Event", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay,
                            color: Color(nsColor: $0.calendar.color ?? .systemBlue), location: $0.location,
                            calID: $0.calendar.calendarIdentifier) }
        // where each calendar shows: 0 both, 1 island only, 2 lock screen only
        let notch = events.filter { prefs.calWhere[$0.calID, default: 0] != 2 }
        let lock = events.filter { prefs.calWhere[$0.calID, default: 0] != 1 }
        if notch != upcoming { upcoming = notch; nookLog("calendar upcoming=\(notch.count)") }
        if lock != lockUpcoming { lockUpcoming = lock }
        loadMonth(cals)
        checkAlerts(now)
    }

    private func loadMonth(_ cals: [EKCalendar]) {
        let cal = Calendar.current
        guard let range = cal.dateInterval(of: .month, for: Date()) else { return }
        let ev = store.events(matching: store.predicateForEvents(withStart: range.start, end: range.end, calendars: cals))
        let days = Set(ev.filter { !(prefs.calHideAllDay && $0.isAllDay) }.map { cal.component(.day, from: $0.startDate) })
        if days != busyDays { busyDays = days }
    }

    /// Called often so the alert lands on time.
    func checkAlerts(_ now: Date = Date()) {
        guard prefs.calOn else { return }
        let lead = prefs.calPeekBefore ? prefs.calLead * 60 : 0
        // "Disable activity during events": stay quiet while another event is in progress
        let busy = prefs.calDisableDuringEvents && upcoming.contains { !$0.allDay && $0.start <= now && $0.end > now.addingTimeInterval(60) }
        for e in upcoming where !e.allDay {
            let until = e.start.timeIntervalSince(now)
            let soonKey = e.id + "-soon", nowKey = e.id + "-now"
            if busy && until > 0 { continue }
            if lead > 0, until <= lead, until > 0, !alerted.contains(soonKey) {
                alerted.insert(soonKey); onAlert?(e)
            } else if prefs.calAlertAtStart, until <= 0, until > -60, !alerted.contains(nowKey) {
                alerted.insert(nowKey); alerted.insert(soonKey); onAlert?(e)
            }
        }
    }
}

enum CalFormat {
    static func countdown(_ e: CalEvent, now: Date = Date()) -> String {
        let s = e.start.timeIntervalSince(now)
        if s <= 0 { return e.end > now ? "Now" : "Ended" }
        let m = Int((s / 60).rounded(.up))
        if m < 60 { return "in \(m)m" }
        let h = m / 60, r = m % 60
        return r == 0 ? "in \(h)h" : "in \(h)h \(r)m"
    }
    static func range(_ e: CalEvent) -> String {
        if e.allDay { return "All day" }
        let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none
        return "\(f.string(from: e.start)) – \(f.string(from: e.end))"
    }
}
