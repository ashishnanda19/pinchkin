import Core
import DesignSystem
import SwiftUI

/// Everything copied lately, as cards that fold away at both edges. A click copies one again.
struct CopiesView: View {
    let store: CopyStore
    let back: () -> Void
    let send: (AppAction) -> Void
    /// nil shows all.
    @State private var filter: Copy.Kind?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Rail(back: back) {
                if store.access == .allowed, !store.items.isEmpty {
                    Button(action: nextFilter) { Image(systemName: filter?.symbol ?? "square.grid.2x2").contentTransition(.symbolEffect(.replace)) }
                        .buttonStyle(PillStyle(fill: filter == nil ? nil : Palette.signal.color, width: 24))
                        .help(filter.map { "Only \($0.plural). Click for the next kind" } ?? "Everything. Click to show one kind")
                        .accessibilityLabel("Show")
                        .accessibilityValue(filter?.plural ?? "everything")
                    Button { send(.tool(.copies(.clear))) } label: { Image(systemName: "trash") }
                        .buttonStyle(PillStyle(width: 24))
                        .help("Forget all copies")
                        .accessibilityLabel("Forget all copies")
                }
            }
            content
        }
        // The last one of its kind was removed.
        .onChange(of: store.items.count) { if let filter, !store.items.contains(where: { $0.kind == filter }) { self.filter = nil } }
    }

    private func nextFilter() {
        let there = Copy.Kind.allCases.filter { kind in store.items.contains { $0.kind == kind } }
        filter = filter.flatMap(there.firstIndex).map { $0 + 1 < there.count ? there[$0 + 1] : nil } ?? (filter == nil ? there.first : nil)
    }

    @ViewBuilder
    private var content: some View {
        switch store.access {
        case .off:
            Invitation(title: "Keep what you copy", detail: "The last \(CopyRules.limit) copies, in memory only. Passwords from password managers are left out, and all is forgotten when \(AppInfo.name) quits.",
                       button: "Keep My Copies") { send(.tool(.copies(.keep(true)))) }
        case .asks, .refused:
            Invitation(title: "macOS has to allow this", detail: "Under Privacy & Security, Paste from Other Apps, choose Allow for \(AppInfo.name). Otherwise macOS would ask at every copy.",
                       button: "Open System Settings") { send(.tool(.copies(.openPrivacySettings))) }
        case .allowed:
            if store.items.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Copy something").font(.system(size: 13, weight: .semibold))
                    Text("It falls in here, and a click copies it again.").font(.system(size: 11)).ink(0.75)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else { cards }
        }
    }

    private var cards: some View {
        let items = store.items.filter { filter == nil || $0.kind == filter }
        // Once a minute is enough for the ages.
        return TimelineView(.everyMinute) { context in
            ScrollView(.horizontal) {
                HStack(spacing: 7) {
                    ForEach(items) { item in
                        CopyCard(copy: item, age: CopyRules.age(max(context.date, .now).timeIntervalSince(item.copiedAt)), isUsed: store.used == item.id, send: send)
                            .scrollTransition(.interactive, axis: .horizontal) { [reduceMotion] content, phase in
                                content
                                    .rotation3DEffect(.degrees(reduceMotion ? 0 : phase.value * -46), axis: (0, 1, 0), anchor: phase.value < 0 ? .trailing : .leading, perspective: 0.6)
                                    .opacity(1 - abs(phase.value) * 0.5)
                            }
                            // A new one drops out of the notch.
                            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: -90).combined(with: .scale(scale: 0.6)).combined(with: .opacity), removal: .scale(scale: 0.7).combined(with: .opacity)))
                    }
                }
                .padding(.horizontal, 2)
                .frame(maxHeight: .infinity)
                .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: items.map(\.id))
            }
            .scrollIndicators(.never)
        }
        .clipShape(.rect(cornerRadius: 13, style: .continuous))
    }
}

extension Copy.Kind {
    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .colour: "drop.fill"
        case .code: "curlybraces"
        case .image: "photo"
        case .files: "doc.fill"
        }
    }

    var plural: String {
        switch self {
        case .text: "texts"
        case .link: "links"
        case .colour: "colors"
        case .code: "code"
        case .image: "images"
        case .files: "files"
        }
    }
}

/// What is on a card: the colour itself, the picture itself, or the first words. Small ones show no words.
struct CopyFace: View {
    let copy: Copy?
    let isSmall: Bool
    @Environment(\.hasMoreContrast) private var hasMoreContrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isSmall ? 6 : 12, style: .continuous)
        ZStack {
            if let colour = copy?.colour {
                shape.fill(colour.color)
            } else {
                shape.fill(RGB(hex: 0x26232E).color)
                if let picture = copy?.picture {
                    Color.clear.overlay { Image(decorative: picture, scale: 2).resizable().scaledToFill() }.clipShape(shape)
                } else if isSmall {
                    if let copy { Image(systemName: copy.kind.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(Tone.blue.color) }
                }
            }
            if hasMoreContrast { shape.strokeBorder(Palette.text.color.opacity(0.7), lineWidth: 1) }
        }
    }
}

private struct CopyCard: View {
    let copy: Copy
    let age: String
    let isUsed: Bool
    let send: (AppAction) -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Dark letters on light colours.
        let isDark = copy.colour.map { Palette.surface.contrast(with: $0) > Palette.text.contrast(with: $0) } ?? false
        let ink = (isDark ? Palette.surface : Palette.text).color
        Button { send(.tool(.copies(.use(copy.id)))) } label: {
            CopyFace(copy: copy, isSmall: false)
                .overlay(alignment: .topLeading) {
                    if copy.kind != .image {
                        Text(copy.title)
                            .font(.system(size: copy.kind == .colour ? 12 : 10, weight: copy.kind == .colour ? .bold : .medium, design: [.code, .colour].contains(copy.kind) ? .monospaced : .default))
                            .multilineTextAlignment(.leading)
                            .lineLimit(4)
                            .foregroundStyle(ink)
                            .padding(8)
                    }
                }
                .overlay(alignment: .bottom) {
                    HStack(spacing: 4) {
                        if let app = copy.app { AppIcon(bundleID: app, side: 13) }
                        Spacer(minLength: 0)
                        Text(age).font(.system(size: 9.5, weight: .semibold).monospacedDigit()).foregroundStyle(copy.kind == .image ? Palette.text.color : ink)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(copy.kind == .image ? Palette.notch.color.opacity(0.6) : .clear)
                }
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .overlay {
                    if isUsed {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.signal.color)
                            .overlay { Label("Copied", systemImage: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.text.color) }
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
                    }
                }
                .frame(width: 92, height: 80)
                .modifier(Leaning(radius: 12, angle: 7))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if hovering, !isUsed {
                Button { send(.tool(.copies(.remove(copy.id)))) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).symbolRenderingMode(.palette).foregroundStyle(Palette.notch.color, Palette.text.color)
                }
                .buttonStyle(.plain)
                .padding(4)
                .transition(.opacity)
                .accessibilityHidden(true)
            }
        }
        .onPointer { hovering = $0 }
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: isUsed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(copy.title), \(age == "now" ? "just now" : "\(age) ago")")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Copies it again")
        .accessibilityAction { send(.tool(.copies(.use(copy.id)))) }
        .accessibilityAction(named: "Forget") { send(.tool(.copies(.remove(copy.id)))) }
    }
}
