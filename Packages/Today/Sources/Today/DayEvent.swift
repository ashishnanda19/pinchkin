import DesignSystem
import Foundation

/// One entry of the user's calendar, reduced to what the day ribbon shows.
public struct DayEvent: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let color: RGB
    /// Where the meeting takes place online.
    public let link: URL?

    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false, color: RGB, link: URL? = nil) {
        (self.id, self.title, self.start, self.end, self.isAllDay, self.color, self.link) = (id, title, start, end, isAllDay, color, link)
    }
}

/// Finds the address of an online meeting in what an invitation says.
public enum MeetingLink {
    private static let hosts = ["meet.google.com", "zoom.us", "teams.microsoft.com", "teams.live.com", "webex.com", "facetime.apple.com"]

    public static func isMeeting(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host()?.lowercased(), url.path().count > 1 else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    public static func find(in texts: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap(\.self) {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) { if let url = match.url, isMeeting(url) { return url } }
        }
        return nil
    }
}

/// Where the events of one day sit on the ribbon. Positions are hours since the day began.
struct DayPlan: Equatable {
    struct Block: Identifiable, Equatable {
        let event: DayEvent
        let from: Double
        let to: Double
        let lane: Int
        var id: String { event.id }
    }

    static let mostLanes = 3
    /// Shorter events are drawn this long, so they can still be seen and pointed at.
    static let shortest = 0.4

    let day: DateInterval
    let blocks: [Block]
    let lanes: Int
    let allDay: [DayEvent]

    /// Hours on the ribbon. A day has 23 or 25 of them when the clocks change.
    var hours: Double { day.duration / 3600 }

    init(day: DateInterval, events: [DayEvent]) {
        self.day = day
        allDay = events.filter(\.isAllDay)
        var free: [Double] = []
        var blocks: [Block] = []
        let hours = day.duration / 3600
        let timed = events.filter { !$0.isAllDay && $0.end >= day.start && $0.start < day.end }.sorted { ($0.start, $1.end) < ($1.start, $0.end) }
        for event in timed {
            var from = max(event.start.timeIntervalSince(day.start) / 3600, 0)
            let to = min(max(event.end.timeIntervalSince(day.start) / 3600, from + Self.shortest), hours)
            from = min(from, to - Self.shortest)
            // The first lane that is free again, or a new one. With all in use, the one that ends first is shared.
            let lane: Int
            if let open = free.firstIndex(where: { $0 <= from + 1e-6 }) { lane = open } else if free.count < Self.mostLanes { lane = free.count } else {
                lane = free.indices.min { free[$0] < free[$1] } ?? 0
            }
            if lane == free.count { free.append(to) } else { free[lane] = max(free[lane], to) }
            blocks.append(Block(event: event, from: from, to: to, lane: lane))
        }
        (self.blocks, lanes) = (blocks, max(free.count, 1))
    }

    func hour(of date: Date) -> Double { date.timeIntervalSince(day.start) / 3600 }

    /// The hour at the left edge when the ribbon opens: just before now, or before the first event of another day.
    func opening(now: Date, visible: Double) -> Int {
        let wanted = day.contains(now) ? hour(of: now) - 1 : (blocks.first?.from ?? 9) - 0.5
        return Int(min(max(wanted, 0), max(hours - visible, 0)).rounded(.down))
    }

    /// The event the headline is about: one that is on, else the next one.
    func current(at now: Date) -> DayEvent? {
        guard day.contains(now) else { return blocks.first?.event }
        let running = blocks.map(\.event).filter { $0.start <= now && $0.end > now }
        // Of several at once, the one that began last is the most likely one to matter.
        return running.max { $0.start < $1.start } ?? blocks.first { $0.event.start > now }?.event
    }
}

public enum DayText {
    /// Whole minutes, rounded up, so "in 1 min" lasts until the event begins.
    public static func span(_ seconds: TimeInterval) -> String {
        let minutes = max(Int((seconds / 60).rounded(.up)), 1)
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func times(_ event: DayEvent) -> String {
        "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
    }

    /// The second line of the headline.
    static func detail(_ event: DayEvent, now: Date) -> String {
        if event.isAllDay { return "All day" }
        if event.start <= now, event.end > now { return "\(span(event.end.timeIntervalSince(now))) left" }
        let wait = event.start.timeIntervalSince(now)
        return wait > 0 && wait < 12 * 3600 ? "In \(span(wait)), \(times(event))" : times(event)
    }
}
