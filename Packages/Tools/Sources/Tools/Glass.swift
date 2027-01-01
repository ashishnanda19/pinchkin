import AppKit
import Core
import DesignSystem
import SwiftUI

extension Tool {
    var title: String {
        switch self {
        case .weather: "Weather"
        case .markets: "Markets"
        case .converter: "Converter"
        case .agents: "Approvals"
        case .apps: "Quick apps"
        case .system: "System"
        case .copies: "Clipboard"
        case .calls: "Calls"
        case .prompter: "Prompter"
        case .claude: "Claude"
        case .chatgpt: "ChatGPT"
        case .limits: "AI limits"
        case .sound: "App volume"
        }
    }
}

/// Plain colours of the tools. All can be read on black.
enum Tone {
    static let lilac = Palette.primary, apricot = Palette.warm, blue = Palette.signalLight, mint = RGB(hex: 0x5CC8A1), red = Palette.today
}

/// Goes into the glass, or comes out of it, at the place where the tool lies on the bench. Without edges this movement
/// is what tells where something came from.
struct Passing: ViewModifier {
    let scale: CGFloat
    let blur: CGFloat
    let opacity: Double
    let anchor: UnitPoint

    func body(content: Content) -> some View { content.scaleEffect(scale, anchor: anchor).blur(radius: blur).opacity(opacity) }

    static func transition(from scale: CGFloat, anchor: UnitPoint) -> AnyTransition {
        .modifier(active: Passing(scale: scale, blur: 10, opacity: 0, anchor: anchor), identity: Passing(scale: 1, blur: 0, opacity: 1, anchor: anchor))
    }
}

/// A light without an outline, behind what the pointer is on.
struct Glow: View {
    var strength = 0.16

    var body: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Palette.text.color.opacity(strength)).padding(4).blur(radius: 13).allowsHitTesting(false)
    }
}

/// A field to search in. The panel has the keyboard only while someone writes here.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var isBusy = false
    var takesKeys = false
    let onKeys: (Bool) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).ink(0.6).accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Palette.text.color.opacity(0.6)))
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($isFocused)
                .tint(Palette.signal.color)
                .accessibilityLabel(prompt)
            if isBusy { ProgressView().controlSize(.mini) } else if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)) }.buttonStyle(.plain).ink(0.6).accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Palette.text.color.opacity(0.1), in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { take() }
        .simultaneousGesture(TapGesture().onEnded { if !isFocused { take() } })
        .onAppear { if takesKeys { take() } }
    }

    private func take() {
        onKeys(true)
        Task { isFocused = true }
    }
}

/// Lists run out at their ends instead of being cut.
struct SoftEnds: ViewModifier {
    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 12)
            }
        }
    }
}

/// The pane leans towards the pointer, and a soft light follows it.
struct Leaning: ViewModifier {
    let radius: CGFloat
    var angle = 9.0
    @State private var pointer: CGPoint?
    @State private var size = CGSize(width: 1, height: 1)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let x = pointer.map { $0.x / size.width - 0.5 } ?? 0, y = pointer.map { $0.y / size.height - 0.5 } ?? 0, moves = !reduceMotion
        content
            .overlay {
                ZStack {
                    if let pointer {
                        Circle().fill(Palette.text.color.opacity(0.2)).frame(width: 64, height: 64).blur(radius: 20).position(pointer).transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(.rect(cornerRadius: radius, style: .continuous))
                .allowsHitTesting(false)
            }
            .onGeometryChange(for: CGSize.self, of: \.size) { size = CGSize(width: max($0.width, 1), height: max($0.height, 1)) }
            .modifier(PointerPlace { pointer = $0 })
            .rotation3DEffect(.degrees(moves ? x * 2 * angle : 0), axis: (0, 1, 0), perspective: 0.5)
            .rotation3DEffect(.degrees(moves ? -y * 2 * angle : 0), axis: (1, 0, 0), perspective: 0.5)
            .scaleEffect(pointer != nil && moves ? 1.03 : 1)
            .animation(reduceMotion ? Motion.crossFade : Motion.snappy.animation, value: pointer)
    }
}

/// What a tool says before it can work.
struct Invitation: View {
    /// A large page shows its icon, with everything in the middle.
    var tool: Tool?
    let title: String
    let detail: String
    var button: String?
    var act: () -> Void = {}

    var body: some View {
        if let tool { large(tool) } else { small }
    }

    private func large(_ tool: Tool) -> some View {
        VStack(spacing: 5) {
            ToolIcon(tool: tool, side: 76).shadow(color: .black.opacity(0.35), radius: 8, y: 5).padding(.bottom, 4)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(detail).font(.system(size: 11.5)).ink(0.78).multilineTextAlignment(.center).lineSpacing(1).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 310)
            if let button { Button(button, action: act).buttonStyle(PillStyle(fill: Palette.signal.color, height: 30)).padding(.top, 9) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The way back stands on the left. This brings the middle of the page under the camera.
        .padding(.trailing, 32)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail).font(.system(size: 11)).ink(0.75).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let button { Button(button, action: act).buttonStyle(PillStyle(fill: Palette.signal.color)).padding(.top, 4) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
