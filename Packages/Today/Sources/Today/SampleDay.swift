#if DEBUG
import DesignSystem
import Foundation

/// Invented events around the current time, for the probes. They must not read or photograph the user's calendar.
public struct SampleDay: DaySource {
    private let state: CalendarAccess

    public init(access: CalendarAccess = .allowed) { state = access }

    public func access() -> CalendarAccess { state }
    public func ask() async -> CalendarAccess { state }

    public func events(in day: DateInterval) async -> [DayEvent] {
        func event(_ title: String, _ from: Double, _ length: Double, _ color: UInt32, allDay: Bool = false, link: String? = nil) -> DayEvent {
            // Late in the evening "in two hours" would be tomorrow, so the samples stay before ten.
            let base = day.contains(.now) ? min(max((Date.now.timeIntervalSince(day.start) / 3600).rounded(.down), 2), 18) : 12
            let start = day.start.addingTimeInterval((base + from) * 3600)
            return DayEvent(id: title, title: title, start: start, end: start.addingTimeInterval(length * 3600), isAllDay: allDay, color: RGB(hex: color), link: link.flatMap(URL.init(string:)))
        }
        return [
            event("Aarav's birthday", 0, 1, 0xF4B393, allDay: true),
            event("Morning swim", -1.5, 1, 0x4CC9F0),
            event("Design review", 0.5, 1.25, 0x8B83E6, link: "https://meet.google.com/abc-defg-hij"),
            event("Call with the plumber", 1.25, 0.5, 0xF4B393),
            event("Dinner at Meera's place", 2.5, 2, 0x5AD8A6),
        ]
    }
}
#endif
