import AppKit
import Core
import Observation
import Today

/// The microphone, the app that listens to it, and the next meeting of the calendar.
@MainActor
@Observable
public final class CallStore {
    private(set) var state = CallState()
    /// A meeting with a link that is on or comes next today.
    private(set) var meeting: DayEvent?
    private(set) var calendarAccess: CalendarAccess
    /// A short answer, for example when a browser may not be controlled.
    private(set) var notice: String?

    @ObservationIgnored private let source: any CallSource
    @ObservationIgnored private let day: any DaySource
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var noticing: Task<Void, Never>?

    public init(source: any CallSource, day: any DaySource, now: @escaping () -> Date = { .now }) {
        (self.source, self.day, self.now) = (source, day, now)
        calendarAccess = day.access()
    }

    var canLeave: Bool { state.app.map { CallTab.isBrowser($0.bundleID) } ?? false }

    func setInView(_ inView: Bool) {
        guard inView != (watching != nil) else { return }
        watching?.cancel()
        watching = nil
        guard inView else { return }
        watching = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                // The calendar changes rarely.
                if round.isMultiple(of: 30) { await self?.lookAtCalendar() }
                await self?.look()
                round += 1
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func look() async {
        let new = await source.state()
        if new != state { state = new }
    }

    func lookAtCalendar() async {
        calendarAccess = day.access()
        guard calendarAccess == .allowed else { return }
        let time = now(), events = await day.events(in: CalendarStore.day(0, from: time))
        let next = Self.next(of: events, at: time)
        if next != meeting { meeting = next }
    }

    /// A running meeting counts until the next one is about to begin.
    nonisolated static func next(of events: [DayEvent], at now: Date) -> DayEvent? {
        let open = events.filter { $0.link != nil && !$0.isAllDay && $0.end > now }.sorted { $0.start < $1.start }
        return open.last { $0.start <= now.addingTimeInterval(5 * 60) } ?? open.first
    }

    func perform(_ command: CallCommand) {
        switch command {
        case .mute(let isMuted):
            Task {
                guard await source.mute(isMuted) else { return show("This microphone has no switch") }
                await look()
            }
        case .join: if let link = meeting?.link { NSWorkspace.shared.open(link) }
        case .show:
            guard let app = state.app else { return }
            if CallTab.isBrowser(app.bundleID) { control(.show, app) } else { bringToFront(app) }
        case .leave: if let app = state.app, canLeave { control(.close, app) }
        case .connectCalendar:
            Task {
                _ = await day.ask()
                await lookAtCalendar()
            }
        }
    }

    private func control(_ act: CallTab.Act, _ app: CallApp) {
        Task {
            switch await CallTab.run(act, in: app.bundleID) {
            case .done: await look()
            case .none:
                show("No tab with a known call")
                if act == .show { bringToFront(app) }
            case .many:
                // Closing the wrong one could not be taken back.
                show("Several calls are open. Close one yourself")
                _ = await CallTab.run(.show, in: app.bundleID)
            case .refused: show("Allow \(app.name) under Privacy & Security > Automation")
            }
        }
    }

    private func bringToFront(_ app: CallApp) {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.activate()
    }

    private func show(_ text: String) {
        notice = text
        noticing?.cancel()
        noticing = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self?.notice = nil
        }
    }

    public func stop() {
        setInView(false)
        MacCalls.unmuteNow()
    }
}
