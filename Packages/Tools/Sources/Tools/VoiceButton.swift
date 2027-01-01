import Core
import DesignSystem
import SwiftUI

/// Opens and closes the microphone. While it is open, its bars move with the voice.
struct VoiceButton: View {
    let voice: Dictation
    let tool: Tool
    var width: CGFloat = 28
    let act: () -> Void

    var body: some View {
        let isOn = voice.target == tool, isListening = isOn && voice.isListening
        Button(action: act) {
            ZStack {
                Image(systemName: "mic.fill").opacity(isListening ? 0 : isOn ? 0.5 : 1)
                if isListening { VoiceBars(voice: voice).frame(width: 15, height: 12) }
            }
        }
        .buttonStyle(PillStyle(fill: isOn ? Palette.signal.color : nil, width: width))
        .help(isOn ? "Stop dictating" : "Dictate. Your voice stays on this Mac")
        .accessibilityLabel(isOn ? "Stop dictating" : "Dictate")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Why nothing is written.
struct VoiceTrouble: View {
    let voice: Dictation
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: voice.isLoading ? "arrow.down.circle.fill" : "mic.slash.fill").foregroundStyle(voice.isLoading ? Palette.text.color : Tone.apricot.color).accessibilityHidden(true)
            Text(text).font(.system(size: 11)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if voice.problem == .notAllowed { Button("Open Settings", action: openSettings).buttonStyle(PillStyle()) }
        }
        .padding(.horizontal, 4)
    }

    private var text: String {
        switch voice.problem {
        case .notAllowed: "macOS does not let \(AppInfo.name) listen yet."
        case .noMicrophone: "No microphone could be opened."
        case .noLanguage: "macOS cannot write down your language yet."
        case .silent: "No sound comes from the microphone. It may be muted."
        case nil: "macOS is loading its speech recognition. This happens once."
        }
    }
}

private struct VoiceBars: NSViewRepresentable {
    let voice: Dictation

    func makeNSView(context: Context) -> BarsView {
        let view = BarsView()
        voice.onLevel = { [weak view] in view?.show($0) }
        return view
    }

    func updateNSView(_ view: BarsView, context: Context) {}

    final class BarsView: NSView {
        private static let shares: [Float] = [0.55, 1, 0.75, 0.45]
        private let bars = shares.map { _ in CALayer() }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for bar in bars {
                bar.backgroundColor = CGColor(gray: 1, alpha: 1)
                bar.cornerRadius = 1.25
                layer?.addSublayer(bar)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("BarsView is only created in code") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            show(0)
        }

        func show(_ level: Float) {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.1)
            for (index, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: 2.5, height: max(2.5, bounds.height * CGFloat(min(level * Self.shares[index] * 1.2, 1))))
                bar.position = CGPoint(x: 1.25 + CGFloat(index) * 4.1, y: bounds.midY)
            }
            CATransaction.commit()
        }
    }
}
