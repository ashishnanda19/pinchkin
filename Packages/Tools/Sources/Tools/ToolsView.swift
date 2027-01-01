import Core
import DesignSystem
import SwiftUI

/// The tools tab: weather and prices, all other tools, and the favourite apps, lying on the glass without any frame.
/// The one that is clicked comes forward through the glass.
public struct ToolsView: View {
    let box: ToolBox
    let send: (AppAction) -> Void
    /// True while the panel has to stay open without the pointer.
    let onHold: (Bool) -> Void
    /// Something wants to be typed into, or no longer.
    let onKeys: (Bool) -> Void

    /// The one that the pointer is on. The others step back.
    @State private var pointed: Tool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(box: ToolBox, send: @escaping (AppAction) -> Void, onHold: @escaping (Bool) -> Void, onKeys: @escaping (Bool) -> Void) {
        (self.box, self.send, self.onHold, self.onKeys) = (box, send, onHold, onKeys)
    }

    public var body: some View {
        ZStack(alignment: .top) {
            if let tool = box.open {
                page(tool)
                    .frame(height: BenchLayout.low + BenchLayout.extra(for: tool))
                    .transition(passing(tool, from: 0.4, in: BenchLayout.low + BenchLayout.extra(for: tool)))
                    .zIndex(1)
                    .id(tool)
            } else {
                bench.transition(passing(box.last, from: 1.5, in: BenchLayout.height))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: box.open)
        .onChange(of: box.open) { pointed = nil }
        .onChange(of: box.prompter.isPlaying) { onHold(box.prompter.isPlaying) }
        .onDisappear { if box.prompter.isPlaying { onHold(false) } }
    }

    private func passing(_ tool: Tool, from scale: CGFloat, in height: CGFloat) -> AnyTransition {
        reduceMotion ? .opacity : Passing.transition(from: scale, anchor: BenchLayout.anchor(of: tool, in: height))
    }

    private var bench: some View {
        VStack(spacing: BenchLayout.gap) {
            row([.weather, .markets, .converter, .agents])
            row([.system, .copies, .calls, .prompter, .claude, .chatgpt])
            row([.limits, .sound])
            Dock(store: box.apps, send: send).frame(height: BenchLayout.dock).opacity(pointed == nil ? 1 : 0.5)
        }
        .frame(width: BenchLayout.width, height: BenchLayout.height)
        .animation(Motion.crossFade, value: pointed)
        // One place for the whole bench, which does not move itself. Asking each tool lost the pointer while they grew and shrank.
        .modifier(PointerPlace { place in
            let tool = place.flatMap(BenchLayout.tool)
            if tool != pointed { pointed = tool }
            #if DEBUG
            ToolBox.probePointed = tool
            #endif
        })
    }

    private func row(_ tools: [Tool]) -> some View {
        HStack(spacing: BenchLayout.gap) {
            ForEach(tools) { tool in
                BenchTile(tool: tool, box: box, pointed: pointed) { send(.tool(.show(tool))) }
                    .frame(width: BenchLayout.rect(of: tool).width, height: BenchLayout.rect(of: tool).height)
            }
        }
    }

    private func page(_ tool: Tool) -> some View {
        Group {
            switch tool {
            case .weather: WeatherView(store: box.weather, back: back, send: send, onKeys: onKeys)
            case .markets: MarketsView(store: box.markets, back: back, send: send, onKeys: onKeys)
            case .converter: ConvertView(store: box.converter, back: back, send: send)
            case .agents: AgentsView(store: box.agents, notices: box.notices, back: back, send: send)
            case .apps: AppsView(store: box.apps, back: back, send: send, onKeys: onKeys)
            case .system: SystemView(store: box.system, back: back, send: send)
            case .copies: CopiesView(store: box.copies, back: back, send: send)
            case .calls: CallsView(store: box.calls, back: back, send: send)
            case .prompter: PrompterView(store: box.prompter, voice: box.voice, back: back, send: send, onKeys: onKeys)
            case .limits: LimitsView(store: box.limits, back: back, send: send)
            case .sound: SoundView(store: box.sound, back: back, send: send)
            case .claude, .chatgpt:
                if let chat = tool.assistant.flatMap({ box.chats[$0] }) { ChatView(store: chat, copies: box.copies, voice: box.voice, wantsKeys: box.wantsKeys, back: back, send: send, onKeys: onKeys) }
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tool.title)
    }

    private func back() {
        onKeys(false)
        send(.tool(.show(nil)))
    }
}

/// The left edge of every open tool: the way back, and what else the tool needs.
struct Rail<Extras: View>: View {
    let back: () -> Void
    @ViewBuilder let extras: Extras

    var body: some View {
        VStack(spacing: 4) {
            Button(action: back) { Image(systemName: "chevron.left") }
                .buttonStyle(PillStyle(width: 24))
                .help("All tools")
                .accessibilityLabel("All tools")
            Spacer(minLength: 0)
            extras
        }
        .frame(width: 24)
        .padding(.vertical, 2)
        .padding(.leading, 3)
    }
}

/// One tool on the bench. Each shows something real, not only an icon.
private struct BenchTile: View {
    let tool: Tool
    let box: ToolBox
    let pointed: Tool?
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hasMoreContrast) private var hasMoreContrast

    private var hovering: Bool { pointed == tool }

    var body: some View {
        Button(action: open) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { if hovering { Glow().transition(.opacity) } }
                .overlay { if hasMoreContrast { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.text.color.opacity(0.7), lineWidth: 1) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Without a frame this is what shows where one tool ends: it comes forward, and its neighbours step back.
        .scaleEffect(reduceMotion || pointed == nil ? 1 : hovering ? 1.05 : 0.97)
        .opacity(pointed == nil || hovering ? 1 : 0.5)
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: pointed)
        .accessibilityLabel(detail.isEmpty ? tool.title : "\(tool.title), \(detail)")
    }

    @ViewBuilder
    private var content: some View {
        if tool == .weather, let place = box.weather.place, let forecast = box.weather.forecast {
            WeatherWidget(place: place, forecast: forecast)
        } else if tool == .markets, let quote = box.markets.favourite {
            MarketWidget(quote: quote)
        } else if tool == .weather, box.weather.place == nil {
            invitation("For your city", "Choose")
        } else if tool == .markets, !box.markets.settings.showsMarkets {
            invitation("Live prices", "Turn on")
        } else if tool == .markets, box.markets.symbols.isEmpty {
            invitation("Live prices", "Add one")
        } else if tool == .limits {
            LimitsWidget(store: box.limits)
        } else if tool == .sound {
            SoundWidget(store: box.sound)
        } else {
            VStack(spacing: 0) {
                icon
                Text(tool.title).font(.system(size: 10.5, weight: .semibold)).padding(.top, 4)
                Text(detail).font(.system(size: 9.5).monospacedDigit()).minimumScaleFactor(0.85).ink(0.75).contentTransition(.opacity)
            }
            .lineLimit(1)
            .padding(.horizontal, 2)
        }
    }

    /// Before a wide tool is set up. Its icon stands in the same column as the ones below it.
    private func invitation(_ text: String, _ action: String) -> some View {
        HStack(spacing: BenchLayout.gap) {
            icon.frame(width: BenchLayout.cell)
            VStack(alignment: .leading, spacing: 1) {
                Text(tool.title).font(.system(size: 12, weight: .semibold))
                Text(text).font(.system(size: 10)).ink(0.75)
                Text(action).font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 9).frame(height: 21)
                    .background(hovering ? Palette.signal.color : Palette.text.color.opacity(0.15), in: .capsule)
                    .padding(.top, 5)
            }
            .lineLimit(1)
            .fixedSize()
            Spacer(minLength: 0)
        }
        // As high as the other tools with their two lines of text, so that all icons of the row stand side by side.
        .frame(height: 79, alignment: .top)
    }

    private var icon: some View {
        ToolIcon(tool: tool, side: 54)
            .shadow(color: .black.opacity(hovering ? 0.5 : 0.25), radius: hovering ? 7 : 3, y: hovering ? 5 : 2)
            .overlay(alignment: .bottomTrailing) { badge.padding(3) }
            .offset(y: hovering && !reduceMotion ? -3 : 0)
            .frame(height: 50)
    }

    private var detail: String {
        switch tool {
        case .weather:
            guard let place = box.weather.place else { return "Choose a place" }
            return box.weather.forecast.map { "\(place.name), \(WeatherText.temperature($0.now.temperature)), \($0.now.sky.title)" } ?? (box.weather.isStale ? "No connection" : place.name)
        case .markets:
            guard box.markets.settings.showsMarkets else { return "Turn on prices" }
            guard !box.markets.symbols.isEmpty else { return "Add one" }
            return box.markets.favourite.map { "\($0.short), \(MarketRules.price($0.price)), \(MarketRules.change($0.change))" } ?? (box.markets.isStale ? "No connection" : "Looking…")
        case .converter:
            if let progress = box.converter.progress { return SystemText.percent(progress) }
            let count = box.converter.files.count
            return count == 0 ? "Add files" : count == 1 ? "1 file" : "\(count) files"
        case .agents:
            let waiting = box.agents.waiting, connected = CodingAgent.allCases.count { box.agents.isConnected($0) }
            return waiting == 1 ? "1 question" : waiting > 1 ? "\(waiting) questions" : connected == 0 ? "Connect" : "\(connected) connected"
        case .apps: return ""
        case .limits: return box.limits.agents.isEmpty ? "No coding agent found" : box.limits.agents.compactMap { agent in box.limits.entries[agent]?.limits.first.map { "\(agent.name) \(LimitText.left($0))" } }.joined(separator: ", ")
        case .sound: return box.sound.playing.isEmpty ? "Nothing plays" : box.sound.playing.map { "\($0.name) \(SystemText.percent($0.volume))" }.joined(separator: ", ")
        case .system: return box.system.hasLooked ? "CPU \(SystemText.percent(box.system.reading.cpu))" : "Looking…"
        case .copies: return box.copies.access == .off ? "Turn on" : box.copies.items.isEmpty ? "Nothing yet" : box.copies.items.count == 1 ? "1 item" : "\(box.copies.items.count) items"
        case .calls: return box.calls.state.isMuted ? "Muted" : box.calls.state.app?.name ?? box.calls.meeting.map { CallText.when($0, now: .now) } ?? "No call"
        case .prompter: return box.prompter.script.wordCount == 0 ? "Add a text" : "\(box.prompter.script.wordCount) words"
        case .claude, .chatgpt:
            guard let chat = tool.assistant.flatMap({ box.chats[$0] }) else { return "" }
            return chat.isAnswering ? "Answering…" : chat.hasNews ? "New answer" : !chat.draft.isEmpty ? "Draft" : chat.messages.isEmpty ? "Ask anything" : "Chat open"
        }
    }

    @ViewBuilder
    private var badge: some View {
        switch tool {
        case .agents where box.agents.waiting > 0: dot(Tone.red, "questionmark")
        case .converter where box.converter.progress != nil: dot(Tone.blue, "arrow.trianglehead.2.clockwise")
        case .calls where box.calls.state.isMuted: dot(Tone.red, "mic.slash.fill")
        case .calls where box.calls.state.app != nil: dot(Tone.mint, "mic.fill")
        case .claude, .chatgpt: if let chat = tool.assistant.flatMap({ box.chats[$0] }), chat.hasNews || chat.isAnswering { dot(chat.hasNews ? Tone.red : Tone.blue, chat.hasNews ? "text.bubble.fill" : "ellipsis") }
        default: EmptyView()
        }
    }

    private func dot(_ tone: RGB, _ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 8, weight: .bold)).foregroundStyle(Palette.notch.color)
            .frame(width: 17, height: 17)
            .background(tone.color, in: .circle)
            .transition(.scale)
    }
}
