import Core
import DesignSystem
import SwiftUI

/// The calendar tab: the date on the left, and the day as a ribbon of time.
public struct DayView: View {
    let store: CalendarStore
    let send: (AppAction) -> Void

    static let hourWidth: CGFloat = 54
    static let trackHeight: CGFloat = 40

    public init(store: CalendarStore, send: @escaping (AppAction) -> Void) { (self.store, self.send) = (store, send) }

    public var body: some View {
        // Once a minute is enough for "in 5 min" and the light at the current time.
        TimelineView(.everyMinute) { context in
            let now = max(context.date, .now)
            HStack(spacing: 14) {
                DateBlock(store: store, send: send)
                    .frame(width: 92)
                    .localShade(PanelGlass.labelShade, reach: 10)
                switch store.access {
                case .allowed: DayRibbon(plan: store.plan, now: now, send: send)
                case .notAsked:
                    invitation("Your day can appear here", "Only shown on this Mac, never changed.", button: "Show My Calendar", .connect)
                case .refused:
                    invitation("Calendar access is off", "Allow \(AppInfo.name) under Privacy & Security > Calendars.", button: "Open System Settings", .openSettings)
                }
            }
        }
    }

    private func invitation(_ title: String, _ detail: String, button: String, _ command: CalendarCommand) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 11))
                .ink(0.7)
                .lineLimit(1)
            Button { send(.calendar(command)) } label: {
                Text(button)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.text.color)
                    .padding(.horizontal, 13)
                    .frame(height: 26)
                    .background(Palette.signal.color, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Weekday, day and month. The arrows go to other days, and a click on the number comes back.
private struct DateBlock: View {
    let store: CalendarStore
    let send: (AppAction) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let date = store.plan.day.start
        VStack(spacing: -1) {
            Text(date.formatted(.dateTime.weekday(.wide)))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.today.color)
                .contentTransition(.interpolate)
                // The button below says the whole date.
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                step("chevron.left", "Previous day", to: store.offset - 1)
                Button { send(.calendar(.show(day: 0))) } label: {
                    Text(date.formatted(.dateTime.day()))
                        .font(.system(size: 42, weight: .medium, design: .rounded))
                        .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(store.offset)))
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(store.offset == 0 ? "Today" : "Back to today")
                .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                .accessibilityHint(store.offset == 0 ? "" : "Goes back to today")
                step("chevron.right", "Next day", to: store.offset + 1)
            }
            .frame(height: 46)
            Text(date.formatted(.dateTime.month(.wide)))
                .font(.system(size: 12, weight: .medium))
                .ink(0.85)
                .accessibilityHidden(true)
        }
        .lineLimit(1)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: date)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Day")
    }

    private func step(_ symbol: String, _ label: LocalizedStringKey, to day: Int) -> some View {
        let isPossible = (0...CalendarStore.farthest).contains(day)
        return Button { send(.calendar(.show(day: day))) } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 18, height: 34)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .ink(0.65)
        .opacity(isPossible ? 1 : 0)
        .accessibilityHidden(!isPossible)
        .disabled(!isPossible)
        .accessibilityLabel(label)
    }
}

private struct DayRibbon: View {
    let plan: DayPlan
    let now: Date
    let send: (AppAction) -> Void

    @State private var pointed: String?
    /// The blocks grow out of the ribbon when it appears.
    @State private var isGrown = false
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var nowHour: Double? { plan.day.contains(now) ? plan.hour(of: now) : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            headline
            ScrollViewReader { reader in
                ScrollView(.horizontal) { track }
                    .scrollIndicators(.never)
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) {
                        width = $0
                        open(reader)
                    }
                    .onChange(of: plan.day) {
                        isGrown = false
                        open(reader)
                        grow()
                    }
                    // Events of another day arrive a moment after the day itself.
                    .onChange(of: plan.blocks.first?.id) { if nowHour == nil { open(reader) } }
            }
            .mask {
                // The hours run out into the dark instead of being cut.
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 28)
                }
            }
        }
        .localShade(PanelGlass.labelShade, reach: 10)
        .onAppear(perform: grow)
    }

    private func open(_ reader: ScrollViewProxy) {
        guard width > 0 else { return }
        reader.scrollTo(plan.opening(now: now, visible: width / DayView.hourWidth), anchor: .leading)
    }

    private func grow() {
        guard !reduceMotion else { return isGrown = true }
        Task { isGrown = true }
    }

    // MARK: Headline

    @ViewBuilder
    private var headline: some View {
        let event = plan.blocks.first { $0.id == pointed }?.event ?? plan.current(at: now) ?? plan.allDay.first
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let event {
                Circle().fill(event.color.color).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(event.title).font(.system(size: 13, weight: .semibold)).layoutPriority(1)
                    .accessibilityLabel("\(event.title), \(DayText.detail(event, now: now))")
                Text(DayText.detail(event, now: now))
                    .font(.system(size: 11).monospacedDigit())
                    .ink(0.72)
                    .accessibilityHidden(true)
            } else {
                Text(plan.blocks.isEmpty ? "Nothing planned" : "Nothing more today").font(.system(size: 13, weight: .semibold))
            }
            Spacer(minLength: 0)
            let others = plan.allDay.filter { $0 != event }
            if let first = others.first {
                Text("\(others.count) all day")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 8)
                    .frame(height: 18)
                    .fixedSize()
                    .background(first.color.color.opacity(0.35), in: .capsule)
                    .help(others.map(\.title).joined(separator: ", "))
                    .accessibilityLabel("All day: \(others.map(\.title).joined(separator: ", "))")
            }
        }
        .lineLimit(1)
        .frame(height: 18)
        .contentTransition(.opacity)
        .animation(Motion.snappy.animation, value: event?.id)
    }

    // MARK: Track

    private var track: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(0..<Int(plan.hours.rounded()), id: \.self) { hour in
                    VStack(alignment: .leading, spacing: 5) {
                        // A thin line for the hour and a dot for the half.
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.text.color.opacity(0.2)).frame(width: 1)
                            Circle().fill(Palette.text.color.opacity(0.22)).frame(width: 2).offset(x: DayView.hourWidth / 2)
                        }
                        .frame(height: DayView.trackHeight, alignment: .leading)
                        Text(plan.day.start.addingTimeInterval(Double(hour) * 3600).formatted(.dateTime.hour()))
                            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                            .ink(nowHour.map { Double(hour) < $0 - 1 } == true ? 0.7 : 0.95)
                            .fixedSize()
                    }
                    .frame(width: DayView.hourWidth, alignment: .leading)
                    .id(hour)
                }
            }
            .accessibilityHidden(true)
            ForEach(Array(plan.blocks.enumerated()), id: \.element.id) { index, block in tile(block, index: index) }
            if let nowHour { NowLight().offset(x: nowHour * DayView.hourWidth - NowLight.width / 2) }
        }
        .frame(width: plan.hours * DayView.hourWidth, alignment: .leading)
        .contentShape(.rect)
    }

    private func tile(_ block: DayPlan.Block, index: Int) -> some View {
        let gap: CGFloat = 2, height = (DayView.trackHeight - gap * CGFloat(plan.lanes - 1)) / CGFloat(plan.lanes)
        let width = (block.to - block.from) * DayView.hourWidth - 2, isPast = block.event.end <= now, isPointed = pointed == block.id
        let shape = RoundedRectangle(cornerRadius: min(height / 2, 9), style: .continuous)
        // Dark or light letters, whichever can be read on the calendar's colour.
        // Past events are dim, so on them the letters are light.
        let isDim = isPast && !isPointed
        let ink = isDim ? Palette.text : Palette.surface.contrast(with: block.event.color) > Palette.text.contrast(with: block.event.color) ? Palette.surface : Palette.text
        return Button { send(.calendar(.open)) } label: {
            shape
                .fill(block.event.color.color)
                .opacity(isDim ? 0.32 : 1)
                // Hides the hour lines behind it.
                .background(Palette.surface.color, in: shape)
                .overlay(alignment: .leading) {
                    if width > 46 {
                        Text(block.event.title)
                            .font(.system(size: height > 16 ? 10.5 : 9, weight: .semibold))
                            .foregroundStyle(ink.color.opacity(isDim ? 0.75 : 1))
                            .lineLimit(height > 30 ? 2 : 1)
                            .padding(.horizontal, 7)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .frame(width: max(width, 8), height: height)
        .scaleEffect(x: isGrown ? 1 : 0.02, y: isGrown ? 1 : 0.5, anchor: .leading)
        .scaleEffect(isPointed && !reduceMotion ? 1.05 : 1)
        .opacity(isGrown ? 1 : 0)
        .shadow(color: .black.opacity(isPointed ? 0.5 : 0), radius: 6, y: 3)
        .offset(x: block.from * DayView.hourWidth + 1, y: CGFloat(block.lane) * (height + gap))
        .animation(isGrown && !reduceMotion ? Motion.lyric.animation.delay(Double(min(index, 8)) * 0.05) : nil, value: isGrown)
        .animation(Motion.snappy.animation, value: isPointed)
        .onPointer { if $0 { pointed = block.id } else if pointed == block.id { pointed = nil } }
        .accessibilityLabel(block.event.title)
        .accessibilityValue(DayText.times(block.event))
        .accessibilityHint("Opens Calendar")
    }
}

/// The current time: a thin line with a dot, as in the Calendar app.
private struct NowLight: View {
    static let width: CGFloat = 16

    var body: some View {
        ZStack(alignment: .top) {
            Capsule().fill(Palette.today.color).frame(width: 2)
            Circle().fill(Palette.today.color).frame(width: 7).offset(y: -3)
        }
        .frame(width: Self.width, height: DayView.trackHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
