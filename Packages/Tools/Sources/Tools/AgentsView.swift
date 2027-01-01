import Core
import DesignSystem
import SwiftUI

/// What a coding agent wants to do, with the answers. Without a question it shows which agents are connected.
struct AgentsView: View {
    let store: AgentStore
    let notices: NoticeStore
    let back: () -> Void
    let send: (AppAction) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Rail(back: back) {}
            if let request = store.requests.first {
                RequestCard(request: request, others: store.requests.count - 1, send: send)
                    .id(request.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: -40).combined(with: .scale(scale: 0.9)).combined(with: .opacity), removal: .offset(y: 30).combined(with: .opacity)))
            } else { connections.transition(.opacity) }
        }
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: store.requests.first?.id)
        .animation(Motion.crossFade, value: store.states)
        .animation(Motion.crossFade, value: store.trust)
        .animation(Motion.crossFade, value: notices.isAllowed)
    }

    private var connections: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The notch opens when something needs you").font(.system(size: 14, weight: .semibold)).padding(.top, 2)
            Text("A question of a coding agent stays open until you answer. After two minutes the agent asks in its own window.")
                .font(.system(size: 11)).ink(0.75).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 4) {
                ForEach(CodingAgent.allCases) { row($0) }
                everyApp
            }
            .padding(.top, 2)
            Spacer(minLength: 0)
            if store.allowed + store.denied > 0 { Text("\(store.allowed) allowed and \(store.denied) denied since \(AppInfo.name) was opened").font(.system(size: 10)).ink(0.65) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.trailing, 6)
    }

    private var everyApp: some View {
        let isOn = notices.settings.showsNotices
        return HStack(spacing: 10) {
            BellIcon(side: 40).opacity(isOn ? 1 : 0.75)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text("Notifications of every app").font(.system(size: 12.5, weight: .semibold))
                    if isOn { Circle().fill((notices.isAllowed ? Tone.mint : Tone.apricot).color).frame(width: 6, height: 6).accessibilityHidden(true) }
                }
                Text(!isOn ? "Calls, reminders and messages show here too" : notices.isAllowed ? "On. Nothing is kept" : "Waiting: allow \(AppInfo.name) under Accessibility").font(.system(size: 10)).ink(0.75).lineLimit(2)
            }
            Spacer(minLength: 0)
            if isOn, !notices.isAllowed { Button("Open Settings") { send(.tool(.notice(.openPrivacySettings))) }.buttonStyle(PillStyle(fill: Palette.signal.color)) }
            Button(isOn ? "Turn Off" : "Turn On") { send(.tool(.notice(.turnOn(!isOn)))) }
                .buttonStyle(PillStyle(fill: isOn ? nil : Palette.signal.color))
                .accessibilityLabel("\(isOn ? "Turn off" : "Turn on") notifications of every app")
        }
        .frame(height: 44)
    }

    private func row(_ agent: CodingAgent) -> some View {
        let state = store.states[agent] ?? .missing, needsTrust = agent == .codex && state == .on && store.trust != .given && !store.isAskingCodex
        return HStack(spacing: 10) {
            AgentIcon(agent: agent, side: 40).opacity(state == .missing ? 0.45 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(agent.name).font(.system(size: 12.5, weight: .semibold))
                    if state == .on { Circle().fill((store.isConnected(agent) ? Tone.mint : Tone.apricot).color).frame(width: 6, height: 6).accessibilityHidden(true) }
                }
                Text(text(agent, state)).font(.system(size: 10)).ink(0.75).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if needsTrust {
                Button("Open Codex") { send(.tool(.agent(.openCodex))) }
                    .buttonStyle(PillStyle(fill: Palette.signal.color))
                    .help("Opens Codex in Terminal, where you can trust \(AppInfo.name)")
            }
            if state != .missing {
                Button(state == .on ? "Disconnect" : "Connect") { send(.tool(.agent(state == .on ? .disconnect(agent) : .connect(agent)))) }
                    .buttonStyle(PillStyle(fill: state == .on ? nil : Palette.signal.color))
                    .accessibilityLabel("\(state == .on ? "Disconnect" : "Connect") \(agent.name)")
            }
        }
        .frame(height: 44)
    }

    private func text(_ agent: CodingAgent, _ state: AgentLink.State) -> String {
        if let problem = store.problem, problem.agent == agent { return problem.text }
        return switch (state, agent) {
        case (.missing, _): "Not used on this Mac yet"
        case (.off, _): "Connecting adds one line to its settings"
        case (.on, .claude): "Connected. Sessions that are already open may need a restart"
        case (.on, .codex):
            if store.isAskingCodex { "Checking with Codex…" } else {
                switch store.trust {
                case .given: "Connected, and trusted in Codex"
                case .needed: "Waiting for your trust: open Codex and type /hooks"
                case .unknown: "Codex gave no answer. Check with /hooks there"
                }
            }
        case (.on, .antigravity): "Connected. It asks before every command, also allowed ones"
        }
    }
}

private struct RequestCard: View {
    let request: AgentRequest
    let others: Int
    let send: (AppAction) -> Void
    /// The card can appear under a pointer that is about to click something else.
    @State private var isReady = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AgentIcon(agent: request.agent, side: 42)
                VStack(alignment: .leading, spacing: 1) {
                    Text(request.title).font(.system(size: 14, weight: .semibold))
                    Text(request.folder.isEmpty ? request.agent.name : "\(request.agent.name) in \(request.folder)").font(.system(size: 11)).ink(0.75)
                }
                Spacer(minLength: 0)
                if others > 0 { Text("\(others) more").font(.system(size: 10.5, weight: .semibold)).padding(.horizontal, 8).frame(height: 20).background(Tone.red.color.opacity(0.9), in: .capsule).foregroundStyle(Palette.notch.color) }
            }
            .lineLimit(1)
            if let reason = request.reason { Text(reason).font(.system(size: 11.5)).ink(0.85).lineLimit(2) }
            ScrollView {
                Text(request.detail)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .scrollIndicators(.automatic)
            .background(Palette.text.color.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
            .frame(maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("What it wants to do")
            HStack(spacing: 6) {
                Button("Ask There") { send(.tool(.agent(.answer(request.id, .askThere)))) }
                    .buttonStyle(PillStyle(height: 30))
                    .help("\(request.agent.name) asks in its own window")
                Spacer(minLength: 0)
                Button { send(.tool(.agent(.answer(request.id, .deny)))) } label: { Text("Deny").frame(width: 74) }
                    .buttonStyle(PillStyle(fill: RGB(hex: 0xC42B34).color, height: 30))
                Button { send(.tool(.agent(.answer(request.id, .allow)))) } label: { Text("Allow Once").frame(width: 88) }
                    .buttonStyle(PillStyle(fill: Palette.signal.color, height: 30))
            }
            .disabled(!isReady)
            .animation(Motion.crossFade, value: isReady)
        }
        .padding(.trailing, 4)
        .task {
            try? await Task.sleep(for: AgentStore.caution)
            isReady = true
        }
    }
}
