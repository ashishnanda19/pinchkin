import DesignSystem
import Foundation
import IOKit.ps
import Testing
@testable import Today

private let start = Date(timeIntervalSince1970: 1_700_000_000)
private let day = DateInterval(start: start, duration: 86_400)

private func event(_ id: String, _ from: Double, _ to: Double, allDay: Bool = false) -> DayEvent {
    DayEvent(id: id, title: id, start: start + from * 3600, end: start + to * 3600, isAllDay: allDay, color: Palette.primary)
}

@Suite struct DayPlanTests {
    @Test func eventsAtTheSameTimeGetTheirOwnLanes() {
        let plan = DayPlan(day: day, events: [event("c", 11, 12), event("a", 9, 11), event("b", 10, 12)])
        #expect(plan.blocks.map(\.id) == ["a", "b", "c"])
        #expect(plan.blocks.map(\.lane) == [0, 1, 0] && plan.lanes == 2)
    }

    @Test func neverMoreThanThreeLanes() {
        let plan = DayPlan(day: day, events: (0..<6).map { event("\($0)", 9, 10) })
        #expect(plan.lanes == 3 && plan.blocks.count == 6 && plan.blocks.allSatisfy { $0.lane < 3 })
    }

    @Test func staysInsideTheDay() {
        let plan = DayPlan(day: day, events: [event("night", -3, 2), event("late", 23.9, 26), event("reminder", 12, 12), event("yesterday", -5, -1)])
        #expect(plan.blocks.map(\.id) == ["night", "reminder", "late"])
        #expect(plan.blocks.allSatisfy { $0.from >= 0 && $0.to <= 24 && $0.to - $0.from >= DayPlan.shortest - 1e-9 })
    }

    @Test func allDayEventsAreApart() {
        let plan = DayPlan(day: day, events: [event("holiday", 0, 24, allDay: true)])
        #expect(plan.blocks.isEmpty && plan.allDay.map(\.id) == ["holiday"])
    }

    @Test func headlineIsWhatIsOnOrComesNext() {
        let plan = DayPlan(day: day, events: [event("long", 9, 17), event("lunch", 12, 13), event("dinner", 19, 21)])
        #expect(plan.current(at: start + 8 * 3600)?.id == "long")
        #expect(plan.current(at: start + 12.5 * 3600)?.id == "lunch")
        #expect(plan.current(at: start + 14 * 3600)?.id == "long")
        #expect(plan.current(at: start + 18 * 3600)?.id == "dinner")
        #expect(plan.current(at: start + 22 * 3600) == nil)
    }

    @Test func opensJustBeforeNowAndNeverPastTheEnd() {
        let plan = DayPlan(day: day, events: [event("a", 15, 16)])
        #expect(plan.opening(now: start + 10.5 * 3600, visible: 7) == 9)
        #expect(plan.opening(now: start + 23 * 3600, visible: 7) == 17)
        #expect(plan.opening(now: start, visible: 7) == 0)
        #expect(plan.opening(now: start - 86_400, visible: 7) == 14, "another day opens at its first event")
    }

    @Test func aDayWithAClockChangeHasItsOwnLength() {
        #expect(DayPlan(day: DateInterval(start: start, duration: 25 * 3600), events: []).hours == 25)
    }

    @Test func saysHowLong() {
        #expect(DayText.span(20) == "1 min" && DayText.span(3600) == "1 h" && DayText.span(5400) == "1 h 30 min")
        #expect(DayText.detail(event("a", 1, 2), now: start + 1.5 * 3600) == "30 min left")
        #expect(DayText.detail(event("a", 1, 2), now: start).hasPrefix("In 1 h, "))
    }
}

private actor FakeCalendar: DaySource {
    nonisolated let answer: CalendarAccess
    private(set) var asked: [DateInterval] = []
    init(_ answer: CalendarAccess) { self.answer = answer }
    nonisolated func access() -> CalendarAccess { answer }
    func ask() async -> CalendarAccess { answer }
    func events(in day: DateInterval) -> [DayEvent] {
        asked.append(day)
        return [DayEvent(id: "\(day.start)", title: "x", start: day.start + 3600, end: day.start + 7200, color: Palette.warm)]
    }
}

@MainActor
@Suite struct CalendarStoreTests {
    @Test func readsOnlyWithPermission() async {
        let source = FakeCalendar(.notAsked), store = CalendarStore(source: source)
        await store.refresh().value
        #expect(await source.asked.isEmpty)
        #expect(store.plan.blocks.isEmpty && store.access == .notAsked)
    }

    @Test func goesToOtherDaysAndComesBack() async {
        let source = FakeCalendar(.allowed), store = CalendarStore(source: source)
        store.setInView(true)
        await store.refresh().value
        #expect(store.isToday && store.plan.blocks.count == 1)
        store.perform(.show(day: 1))
        await store.refresh().value
        #expect(!store.isToday && store.plan.day == CalendarStore.day(1, from: .now) && store.plan.blocks.count == 1)
        store.perform(.show(day: 99))
        #expect(store.offset == CalendarStore.farthest)
        store.perform(.show(day: -3))
        #expect(store.offset == 0)
        store.perform(.show(day: 2))
        store.setInView(false)
        #expect(store.offset == 0, "the next look is at today")
    }
}

@Suite struct BatteryTests {
    private func description(_ changes: [String: Any]) -> [String: Any] {
        [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSCurrentCapacityKey: 73, kIOPSMaxCapacityKey: 100, kIOPSIsChargingKey: false,
         kIOPSPowerSourceStateKey: "Battery Power", kIOPSTimeToEmptyKey: 165, kIOPSTimeToFullChargeKey: 0].merging(changes) { $1 }
    }

    @Test func readsWhatMacOSReports() {
        #expect(BatteryState(description: description([:])) == BatteryState(level: 73, isCharging: false, isPluggedIn: false, minutes: 165))
        #expect(BatteryState(description: description([:]))?.summary == "73%, 2 h 45 min left")
        let charging = BatteryState(description: description([kIOPSIsChargingKey: true, kIOPSPowerSourceStateKey: kIOPSACPowerValue, kIOPSTimeToFullChargeKey: 40]))
        #expect(charging?.summary == "73%, full in 40 min")
    }

    @Test func unknownTimeIsNotShown() { #expect(BatteryState(description: description([kIOPSTimeToEmptyKey: -1]))?.summary == "73%") }

    @Test func otherPowerSourcesAreIgnored() {
        #expect(BatteryState(description: description([kIOPSTypeKey: "UPS"])) == nil)
        #expect(BatteryState(description: description([kIOPSMaxCapacityKey: 0])) == nil)
    }

    /// White numbers lie on the liquid, on the empty part, or on both.
    @Test func numbersCanBeRead() {
        func over(_ color: RGB, _ opacity: Double) -> RGB { RGB(red: color.red * opacity, green: color.green * opacity, blue: color.blue * opacity) }
        let tones = [BatteryTone(isLow: true, isCharging: false), .init(isLow: false, isCharging: true), .init(isLow: false, isCharging: false)]
        for (color, opacity) in tones.map({ ($0.base, $0.opacity) }) + [(Palette.text, 0.12)] {
            #expect(Palette.text.contrast(with: over(color, opacity)) >= 4.5)
        }
    }
}
