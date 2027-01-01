import Core
import DesignSystem
import SwiftUI

/// A small conversation. The question rises from the field into its bubble, and the answer grows below it.
struct ChatView: View {
    let store: ChatStore
    let copies: CopyStore
    let voice: Dictation
    /// Opened by a click or the shortcut. Pointing at the notch brings a conversation back without taking the keyboard.
    let wantsKeys: Bool
    let back: () -> Void
    let send: (AppAction) -> Void
    let onKeys: (Bool) -> Void
    @FocusState private var isFocused: Bool
    @State private var copied: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let starters = [("Explain", "Explain this simply: "), ("Sum up", "Sum this up in three points: "), ("Improve", "Improve this text: ")]

    var body: some View {
        HStack(spacing: 8) {
            Rail(back: back) {
                if !store.messages.isEmpty {
                    Button { send(.tool(.chat(.restart(store.assistant)))) } label: { Image(systemName: "square.and.pencil") }
                        .buttonStyle(PillStyle(width: 24))
                        .help("New chat")
                        .accessibilityLabel("New chat")
                        .transition(.opacity)
                }
                ForEach(Assistant.allCases) { assistant in
                    let isThis = assistant == store.assistant
                    Button { if !isThis { send(.tool(.show(assistant.tool))) } } label: {
                        AssistantIcon(assistant: assistant, side: 30).frame(width: 24, height: 26).opacity(isThis ? 1 : 0.4)
                    }
                    .buttonStyle(.plain)
                    .help(assistant.name)
                    .accessibilityLabel(assistant.name)
                    .accessibilityAddTraits(isThis ? .isSelected : [])
                }
            }
            VStack(spacing: 6) {
                if store.messages.isEmpty { welcome } else { conversation }
                if voice.problem != nil || voice.isLoading { VoiceTrouble(voice: voice) { send(.tool(.openMicrophoneSettings)) } } else if let note = store.note { line("arrow.up.forward.app.fill", note, Palette.text.color, button: nil) } else if let problem = store.problem { trouble(problem) }
                field
            }
        }
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: store.messages.count)
        .animation(Motion.crossFade, value: store.problem)
        .animation(Motion.crossFade, value: store.note)
        .animation(Motion.crossFade, value: voice.problem)
        .onAppear { if wantsKeys { take() } }
    }

    private func take() {
        onKeys(true)
        Task { isFocused = true }
    }

    // MARK: Conversation

    private var welcome: some View {
        VStack(spacing: 8) {
            AssistantIcon(assistant: store.assistant, side: 72)
            Text("What would you like to know?").font(.system(size: 15, weight: .semibold))
            HStack(spacing: 5) {
                ForEach(Self.starters, id: \.0) { name, text in
                    Button(name) {
                        // One starter replaces the other.
                        let rest = Self.starters.map(\.1).first(where: store.draft.hasPrefix).map { String(store.draft.dropFirst($0.count)) } ?? store.draft
                        store.draft = text + rest
                        take()
                    }
                    .buttonStyle(PillStyle())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
    }

    private var conversation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(store.messages) { message in
                    if message.isMine { question(message) } else { answer(message, isLast: message.id == store.messages.last?.id) }
                }
            }
            .padding(.vertical, 6)
            .padding(.trailing, 8)
        }
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.automatic)
        // The text runs out at the edges instead of being cut.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func question(_ message: ChatMessage) -> some View {
        Text(message.text)
            .font(.system(size: 13))
            .lineLimit(8)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Palette.signal.color, in: .rect(cornerRadius: 14, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 60)
            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 70).combined(with: .scale(scale: 0.7, anchor: .bottomTrailing)).combined(with: .opacity), removal: .opacity))
            .accessibilityLabel("You: \(message.text)")
    }

    private func answer(_ message: ChatMessage, isLast: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if message.text.isEmpty {
                Drops(tone: store.assistant.tone).frame(width: 34, height: 18).accessibilityElement().accessibilityLabel("\(store.assistant.name) is answering").accessibilityAddTraits(.isStaticText)
            } else {
                AnswerText(text: message.text)
                if !(isLast && store.isAnswering) {
                    Button {
                        send(.tool(.chat(.copy(store.assistant, message.id))))
                        copied = message.id
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            copied = nil
                        }
                    } label: { Image(systemName: copied == message.id ? "checkmark" : "doc.on.doc").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 16, alignment: .leading).contentShape(.rect) }
                        .buttonStyle(.plain)
                        .ink(0.6)
                        .help("Copy this answer")
                        .accessibilityLabel("Copy this answer")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }

    private func trouble(_ problem: ChatProblem) -> some View {
        let name = store.assistant.name
        let (text, button): (String, String?) = switch (problem, store.assistant) {
        case (.missing, .claude), (.signedOut, .claude), (.free, .claude), (.costs, .claude):
            if !store.hasApp { ("Claude answers through its app, which is not on this Mac yet. A free account is enough.", "Get Claude") } else {
                switch problem {
                case .missing: ("Your question opens in the Claude app, also with a free account. With a paid plan, Claude Code can answer right here.", "Get Claude Code")
                case .signedOut: ("Your question opens in the Claude app. For answers right here, open Terminal, type claude and sign in with a paid plan.", "Open Terminal")
                case .costs: ("Claude Code is set up to pay for each question, so it is not used. Your question opens in the Claude app instead.", nil)
                default: ("Your question opens in the Claude app, at no cost. Claude only answers right here with a paid plan.", nil)
                }
            }
        case (.missing, .chatgpt): ("ChatGPT answers through its app, which is not on this Mac yet. A free account is enough.", "Get ChatGPT")
        case (.signedOut, .chatgpt), (.free, .chatgpt): ("Sign in once in the ChatGPT app, then ask again. A free account is enough.", "Open ChatGPT")
        case (.costs, .chatgpt): ("The ChatGPT app is set up to pay for each question, so it is not used. Sign in there with your ChatGPT account.", "Open ChatGPT")
        case (.said(let text), _): ("\(name): \(text)", nil)
        }
        return line(store.goesToApp ? "arrow.up.forward.app.fill" : "exclamationmark.circle.fill", text, store.goesToApp ? Palette.text.color : Tone.apricot.color, button: button)
    }

    private func line(_ symbol: String, _ text: String, _ tone: Color, button: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tone).accessibilityHidden(true)
            Text(text).font(.system(size: 11)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let button { Button(button) { send(.tool(.chat(.help(store.assistant)))) }.buttonStyle(PillStyle()) }
        }
        .padding(.horizontal, 4)
        .transition(.opacity)
    }

    // MARK: Writing

    private var field: some View {
        @Bindable var store = store
        return HStack(alignment: .bottom, spacing: 5) {
            TextField("Ask \(store.assistant.name)", text: $store.draft, prompt: Text("Ask \(store.assistant.name)").foregroundStyle(Palette.text.color.opacity(0.6)), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...4)
                .focused($isFocused)
                .tint(Palette.signal.color)
                .onSubmit(hand)
                // The prompt takes the place of the title, so VoiceOver would hear no name.
                .accessibilityLabel("Ask \(store.assistant.name)")
                .padding(.vertical, 4)
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            if copies.items.first?.text != nil {
                Button { store.addsCopy.toggle() } label: { Image(systemName: store.addsCopy ? "checkmark" : "document.on.clipboard") }
                    .buttonStyle(PillStyle(fill: store.addsCopy ? Palette.signal.color : nil, width: 28))
                    .help("Adds the text you copied last")
                    .accessibilityLabel("Add the text you copied last")
                    .accessibilityAddTraits(store.addsCopy ? .isSelected : [])
            }
            VoiceButton(voice: voice, tool: store.assistant.tool) {
                take()
                send(.tool(.dictate(store.assistant.tool)))
            }
            if store.isAnswering {
                Button { send(.tool(.chat(.stop(store.assistant)))) } label: { Image(systemName: "stop.fill") }
                    .buttonStyle(PillStyle(width: 34))
                    .help("Stop")
                    .accessibilityLabel("Stop")
            } else {
                Button(action: hand) { Image(systemName: store.goesToApp ? "arrow.up.forward" : "arrow.up").font(.system(size: 13, weight: .bold)) }
                    .buttonStyle(PillStyle(fill: Palette.signal.color, width: 34))
                    .disabled(!store.canSend)
                    .help(store.goesToApp ? "Open in the Claude app" : "Send")
                    .accessibilityLabel(store.goesToApp ? "Open in the Claude app" : "Send")
            }
        }
        .padding(4)
        .background(Palette.text.color.opacity(0.08), in: .rect(cornerRadius: 16, style: .continuous))
        .contentShape(.rect)
        .onTapGesture { take() }
        .simultaneousGesture(TapGesture().onEnded { if !isFocused { take() } })
    }

    private func hand() { send(.tool(.chat(.ask(store.assistant)))) }
}

/// Three drops that rise one after the other while the assistant thinks.
struct Drops: NSViewRepresentable {
    let tone: RGB
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> DropsView { DropsView() }
    func updateNSView(_ view: DropsView, context: Context) { view.show(tone: tone, isCalm: reduceMotion) }

    final class DropsView: NSView {
        private let drops = (0..<3).map { _ in CALayer() }
        private var isCalm = false

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for (index, drop) in drops.enumerated() {
                drop.frame = CGRect(x: 2 + Double(index) * 11, y: 4, width: 7, height: 7)
                drop.cornerRadius = 3.5
                layer?.addSublayer(drop)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("DropsView is only created in code") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(tone: RGB, isCalm: Bool) {
            self.isCalm = isCalm
            drops.forEach { $0.backgroundColor = NSColor(tone.color).cgColor }
            run()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { run() }
        }

        private func run() {
            for (index, drop) in drops.enumerated() where drop.animation(forKey: "wait") == nil {
                let rise = CAKeyframeAnimation(keyPath: "transform.translation.y"), glow = CAKeyframeAnimation(keyPath: "opacity"), both = CAAnimationGroup()
                (rise.values, rise.keyTimes) = (isCalm ? [0, 0, 0, 0] : [0, 5, 0, 0], [0, 0.25, 0.5, 1])
                (glow.values, glow.keyTimes) = ([0.35, 1, 0.35, 0.35], [0, 0.25, 0.5, 1])
                (both.animations, both.duration, both.repeatCount, both.beginTime) = ([rise, glow], 1.2, .infinity, CACurrentMediaTime() + Double(index) * 0.16 - 1.2)
                drop.add(both, forKey: "wait")
            }
        }
    }
}
