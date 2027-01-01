import AppKit
import Core
import DesignSystem
import SwiftUI

extension CodingAgent {
    var tone: RGB {
        switch self {
        case .claude: Assistant.claude.tone
        case .codex: Tone.blue
        case .antigravity: Tone.mint
        }
    }
    /// The bench has no room for more.
    var shortName: String { self == .claude ? "Claude" : name }
}

extension Limit {
    /// Below this the ring turns red.
    static let low = 0.15
}

/// One ring for every agent, and beside them what the one under the pointer has left.
struct LimitsView: View {
    let store: LimitStore
    let back: () -> Void
    let send: (AppAction) -> Void
    @State private var pointed: CodingAgent?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Without the pointer the one that comes to its end first.
    private var shown: CodingAgent? {
        if let pointed, store.agents.contains(pointed) { return pointed }
        return store.agents.min { least($0) < least($1) }
    }
    private func least(_ agent: CodingAgent) -> Double { store.entries[agent]?.limits.map(\.left).min() ?? 2 }

    var body: some View {
        HStack(spacing: 10) {
            Rail(back: back) {
                Button { send(.tool(.refreshLimits)) } label: {
                    Image(systemName: "arrow.clockwise").rotationEffect(.degrees(reduceMotion ? 0 : Double(store.turns) * 360)).animation(Motion.morph.animation, value: store.turns)
                }
                .buttonStyle(PillStyle(width: 24))
                .help("Ask again")
                .accessibilityLabel("Ask again")
            }
            if store.agents.isEmpty {
                Invitation(title: "No coding agent here", detail: "With Claude Code, Codex or Antigravity on this Mac, you see here how much of your plan is left.")
            } else {
                HStack(spacing: 2) {
                    ForEach(store.agents) { agent in column(agent) }
                }
                .modifier(PointerPlace { place in
                    let index = place.map { Int($0.x / (Self.column + 2)) }
                    let agent = index.flatMap { store.agents.indices.contains($0) ? store.agents[$0] : nil }
                    // It stays with the last one, so that the pointer can rest on the numbers.
                    if let agent, agent != pointed { pointed = agent }
                })
                if let shown { details(shown).id(shown).transition(.opacity) }
            }
        }
        .animation(Motion.crossFade, value: shown)
    }

    private static let column: CGFloat = 76

    private func column(_ agent: CodingAgent) -> some View {
        let limits = store.entries[agent]?.limits ?? []
        return VStack(spacing: 2) {
            Rings(limits: limits, tone: agent.tone, width: 5, gap: 2.5)
                .overlay { AgentIcon(agent: agent, side: 27) }
                .frame(width: 58, height: 58)
                .scaleEffect(agent == shown && !reduceMotion ? 1.06 : 1)
            Text(agent.shortName).font(.system(size: 10.5, weight: .semibold))
            Text(limits.first.map(LimitText.left) ?? (store.entries[agent]?.problem == nil ? "Looking…" : "No answer")).font(.system(size: 9.5).monospacedDigit()).ink(0.75)
        }
        .lineLimit(1)
        .frame(width: Self.column)
        .opacity(agent == shown ? 1 : 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(agent.name + ": " + (limits.isEmpty ? "no answer" : limits.map { "\($0.name) \(LimitText.left($0)), \(LimitText.resets($0.resets, now: .now))" }.joined(separator: ". ")))
        .accessibilityAddTraits(.isStaticText)
    }

    private func details(_ agent: CodingAgent) -> some View {
        let entry = store.entries[agent]
        return VStack(alignment: .leading, spacing: 7) {
            if let limits = entry?.limits, !limits.isEmpty {
                ForEach(limits.prefix(2), id: \.name) { limit in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(limit.name).font(.system(size: 11, weight: .semibold))
                            Spacer(minLength: 4)
                            Text(LimitText.left(limit)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                        }
                        Capsule().fill(Palette.text.color.opacity(0.16)).frame(height: 4)
                            .overlay(alignment: .leading) { GeometryReader { Capsule().fill((limit.left < Limit.low ? Tone.red : agent.tone).color).frame(width: max($0.size.width * limit.left, 4)) } }
                        Text(LimitText.resets(limit.resets, now: .now)).font(.system(size: 9.5).monospacedDigit()).ink(0.75)
                    }
                }
            } else if let problem = entry?.problem {
                Text(problem == .signedOut ? "Sign in to \(agent.name)" : "\(agent.name) gave no answer").font(.system(size: 11.5, weight: .semibold))
                Text(problem == .signedOut ? "Open it once and sign in, then ask again." : "It may be offline or signed out. Ask again in a moment.").font(.system(size: 10.5)).ink(0.75).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Asking \(agent.name)…").font(.system(size: 11)).ink(0.75)
            }
        }
        .lineLimit(2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.leading, 4)
        .padding(.trailing, 10)
        .accessibilityHidden(true)
    }
}

/// On the bench: a small ring and a number for each.
struct LimitsWidget: View {
    let store: LimitStore

    var body: some View {
        HStack(spacing: 0) {
            if store.agents.isEmpty || store.agents.allSatisfy({ store.entries[$0]?.limits.isEmpty ?? true }) {
                ToolIcon(tool: .limits, side: 46).frame(width: BenchLayout.cell)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Tool.limits.title).font(.system(size: 12, weight: .semibold))
                    Text(store.agents.isEmpty ? "No coding agent found" : store.isAsking ? "Looking…" : "No answer").font(.system(size: 10)).ink(0.75)
                }
                Spacer(minLength: 0)
            } else {
                ForEach(store.agents) { agent in
                    HStack(spacing: 5) {
                        Rings(limits: store.entries[agent]?.limits ?? [], tone: agent.tone, width: 3.2, gap: 1.6).overlay { AgentIcon(agent: agent, side: 18) }.frame(width: 38, height: 38)
                        if let limit = store.entries[agent]?.limits.first {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(SystemText.percent(limit.left)).font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                Text("left").font(.system(size: 9.5)).ink(0.75)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .lineLimit(1)
    }
}

/// The first limit outside, the second inside. Layers, so that the glass around them is not painted again while they grow.
struct Rings: NSViewRepresentable {
    let limits: [Limit]
    let tone: RGB
    let width: CGFloat
    let gap: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> RingsView { RingsView() }
    func updateNSView(_ view: RingsView, context: Context) {
        view.show(limits.prefix(2).map { .init(left: $0.left, color: NSColor(($0.left < Limit.low ? Tone.red : tone).color).cgColor) }, width: width, gap: gap, moves: !reduceMotion)
    }
}

final class RingsView: NSView {
    struct Ring: Equatable { let left: Double, color: CGColor }
    private let grooves = [CAShapeLayer(), CAShapeLayer()], fills = [CAShapeLayer(), CAShapeLayer()]
    private var rings: [Ring] = [], width: CGFloat = 0, gap: CGFloat = 0, moves = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for part in grooves + fills {
            part.fillColor = nil
            part.lineCap = .round
            layer?.addSublayer(part)
        }
        fills.forEach { $0.strokeEnd = 0 }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("RingsView is only created in code") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ rings: [Ring], width: CGFloat, gap: CGFloat, moves: Bool) {
        self.moves = moves
        let isNew = rings != self.rings
        (self.rings, self.width, self.gap) = (rings, width, gap)
        if isNew { fill(from: nil) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in 0..<2 {
            let inset = width / 2 + CGFloat(index) * (width + gap), radius = min(bounds.width, bounds.height) / 2 - inset
            let path = CGMutablePath()
            // From the top, clockwise.
            if radius > 0 { path.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: radius, startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true) }
            for part in [grooves[index], fills[index]] { (part.path, part.lineWidth) = (path, width) }
        }
        CATransaction.commit()
    }

    /// They grow when they are seen, each time the panel opens.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { fill(from: 0) }
    }

    private func fill(from start: Double?) {
        for index in 0..<2 {
            let ring = rings.indices.contains(index) ? rings[index] : nil, fill = fills[index], end = ring?.left ?? 0
            let from = start ?? fill.presentation()?.strokeEnd ?? fill.strokeEnd
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill.strokeEnd = end
            fill.strokeColor = ring?.color
            // A round end would leave a dot where nothing is left.
            fill.isHidden = end == 0
            // With only one limit there is only one ring, and before the first answer one empty groove.
            grooves[index].isHidden = ring == nil && index > 0
            grooves[index].strokeColor = (ring?.color ?? CGColor(gray: 1, alpha: 1)).copy(alpha: 0.2)
            CATransaction.commit()
            guard moves, window != nil, abs(from - end) > 0.001 else { continue }
            let grow = CABasicAnimation(keyPath: "strokeEnd")
            (grow.fromValue, grow.toValue, grow.duration) = (from, end, 0.9 + 0.2 * Double(index))
            grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            fill.add(grow, forKey: "grow")
        }
    }
}
