import AppKit
import Core
import DesignSystem
import EventKit
import Observation

public enum CalendarAccess: Sendable { case notAsked, allowed, refused }

/// Where events come from. The probes and tests use their own.
public protocol DaySource: Sendable {
    func access() -> CalendarAccess
    /// Shows the question of macOS if it has not been answered yet.
    func ask() async -> CalendarAccess
    func events(in day: DateInterval) async -> [DayEvent]
}

/// Reads the calendars that the user has in the Calendar app. Never writes.
public actor SystemCalendar: DaySource {
    private let store = EKEventStore()

    public init() {}

    public nonisolated func access() -> CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .allowed
        case .notDetermined: .notAsked
        // Write-only access cannot read events.
        default: .refused
        }
    }

    public func ask() async -> CalendarAccess {
        do { _ = try await store.requestFullAccessToEvents() } catch { Log.today.error("calendar access: \((error as NSError).code)") }
        // Forgets the empty answers from before.
        store.reset()
        return access()
    }

    public func events(in day: DateInterval) -> [DayEvent] {
        store.events(matching: store.predicateForEvents(withStart: day.start, end: day.end, calendars: nil))
            .filter { event in
                event.status != .canceled && !(event.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
            }
            .map { event in
                let color = NSColor(cgColor: event.calendar.cgColor)?.usingColorSpace(.sRGB)
                return DayEvent(id: "\(event.eventIdentifier ?? event.calendarItemIdentifier) \(event.startDate.timeIntervalSince1970)", title: event.title ?? "Untitled",
                                start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                                color: color.map { RGB(red: $0.redComponent, green: $0.greenComponent, blue: $0.blueComponent) } ?? Palette.primary,
                                link: MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes]))
            }
    }
}

/// The day that the calendar tab shows. It reads the calendar only while the tab is in view.
@MainActor
@Observable
public final class CalendarStore {
    public private(set) var access: CalendarAccess
    /// Days from today.
    public private(set) var offset = 0
    private(set) var plan: DayPlan

    public static let farthest = 14

    @ObservationIgnored private let source: any DaySource
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var observer: (any NSObjectProtocol)?
    @ObservationIgnored private var isInView = false

    public init(source: any DaySource, now: @escaping () -> Date = { .now }) {
        (self.source, self.now) = (source, now)
        access = source.access()
        plan = DayPlan(day: Self.day(0, from: now()), events: [])
    }

    public static func day(_ offset: Int, from now: Date) -> DateInterval {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) ?? now
        return calendar.dateInterval(of: .day, for: start) ?? DateInterval(start: start, duration: 86_400)
    }

    /// The day after midnight is a new "today".
    var isToday: Bool { plan.day.contains(now()) }

    public func setInView(_ inView: Bool) {
        guard inView != isInView else { return }
        isInView = inView
        if inView {
            observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.refresh() }
            }
            refresh()
        } else {
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
            // The next look is at today again.
            offset = 0
        }
    }

    public func perform(_ command: CalendarCommand) {
        switch command {
        case .connect:
            Task {
                access = await source.ask()
                refresh()
            }
        case .show(let day):
            offset = min(max(day, 0), Self.farthest)
            refresh()
        case .open: open("com.apple.iCal")
        case .openSettings: open("com.apple.systempreferences")
        }
    }

    private func open(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    @discardableResult
    func refresh() -> Task<Void, Never> {
        access = source.access()
        let day = Self.day(offset, from: now())
        if plan.day != day { plan = DayPlan(day: day, events: []) }
        loading?.cancel()
        let task = Task { [source, access] in
            guard access == .allowed else { return }
            let events = await source.events(in: day)
            guard !Task.isCancelled else { return }
            let new = DayPlan(day: day, events: events)
            if new != plan { plan = new }
        }
        loading = task
        return task
    }
}
