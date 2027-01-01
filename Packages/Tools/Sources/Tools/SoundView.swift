import AppKit
import Core
import DesignSystem
import SwiftUI

/// One broad fader for every app that plays. The whole row is the handle.
struct SoundView: View {
    let store: SoundStore
    let back: () -> Void
    let send: (AppAction) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Rail(back: back) {
                if store.isChanged {
                    Button { send(.tool(.sound(.reset))) } label: { Image(systemName: "arrow.uturn.backward") }
                        .buttonStyle(PillStyle(width: 24))
                        .help("All apps back to 100%")
                        .accessibilityLabel("All apps back to 100%")
                }
            }
            if store.rows.isEmpty {
                Invitation(title: store.hasLooked ? "Nothing plays" : "Listening…", detail: "Every app that plays sound gets its own volume here. macOS asks once for the permission. Nothing is recorded.")
            } else {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(store.rows) { row in
                            SoundFader(row: row, send: send).transition(reduceMotion ? .opacity : .modifier(active: Passing(scale: 0.9, blur: 6, opacity: 0, anchor: .leading), identity: Passing(scale: 1, blur: 0, opacity: 1, anchor: .leading)))
                        }
                        if store.rows.contains(where: { $0.problem != nil }) { trouble }
                    }
                    .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: store.rows.map(\.id))
                }
                .scrollIndicators(.never)
                .padding(.trailing, 6)
            }
        }
    }

    private var trouble: some View {
        let isSilent = store.rows.contains { $0.problem == .silent }
        return HStack(spacing: 8) {
            Text(isSilent ? "No sound arrives here, so nothing was changed. If the app is not silent itself, allow \(AppInfo.name) under System Audio Recording." : "macOS did not let this app change the volume on this output. Everything sounds as before.")
                .font(.system(size: 10)).ink(0.78).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if isSilent { Button("Open Settings") { send(.tool(.sound(.openPrivacySettings))) }.buttonStyle(PillStyle(fill: Palette.signal.color)).fixedSize() }
        }
        .padding(.horizontal, 4)
    }
}

private struct SoundFader: View {
    let row: SoundStore.Row
    let send: (AppAction) -> Void
    /// Set while it is dragged, so that it follows the pointer and not the answer.
    @State private var dragged: Double?
    @State private var hovering = false
    @Environment(\.hasMoreContrast) private var hasMoreContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 25
    private var level: Double { dragged ?? row.volume }
    private var isAwake: Bool { hovering || dragged != nil }

    var body: some View {
        HStack(spacing: 7) {
            Button { send(.tool(.sound(.mute(row.id)))) } label: {
                AppIcon(bundleID: row.bundleID, side: 22).saturation(level == 0 ? 0 : 1).opacity(level == 0 ? 0.6 : 1)
                    .overlay(alignment: .bottomTrailing) { if level == 0 { Image(systemName: "speaker.slash.fill").font(.system(size: 8, weight: .bold)).transition(.scale) } }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(level == 0 ? "Sound on" : "Silence \(row.name)")
            .accessibilityLabel(level == 0 ? "Sound of \(row.name) on" : "Silence \(row.name)")
            fader
        }
        .frame(height: Self.height)
        .opacity(row.isPlaying || isAwake ? 1 : 0.6)
        .animation(Motion.crossFade, value: row.isPlaying)
    }

    private var fader: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.text.color.opacity(hasMoreContrast ? 0.24 : 0.09))
                // Brighter towards its end, as the other bars of this app.
                Capsule().fill(LinearGradient(colors: [Palette.text.color.opacity(0.16), Palette.text.color.opacity(isAwake ? 0.46 : 0.34)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(width * level, level == 0 ? 0 : Self.height))
                    .overlay(alignment: .trailing) {
                        // The handle.
                        Capsule().fill(Palette.text.color).frame(width: 3, height: isAwake ? 15 : 9).padding(.trailing, 6).opacity(level == 0 ? 0 : isAwake ? 1 : 0.7)
                    }
                HStack(spacing: 6) {
                    Text(row.name).font(.system(size: 12, weight: .semibold))
                    SoundWave(isOn: row.isPlaying && level > 0 && !reduceMotion).frame(width: 13, height: 9).opacity(row.isPlaying && level > 0 ? 0.8 : 0)
                    Spacer(minLength: 6)
                    Text(SystemText.percent(level)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                }
                .lineLimit(1)
                .shadow(color: .black.opacity(0.45), radius: 2)
                .padding(.leading, 11)
                .padding(.trailing, 16)
            }
            .clipShape(.capsule)
            .contentShape(.capsule)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let level = min(max(drag.location.x / width, 0), 1)
                    dragged = level
                    send(.tool(.sound(.set(row.id, level))))
                }
                .onEnded { _ in dragged = nil })
            .animation(reduceMotion || dragged != nil ? nil : Motion.snappy.animation, value: level)
            .animation(Motion.crossFade, value: isAwake)
        }
        .onPointer { hovering = $0 }
        .accessibilityRepresentation {
            Slider(value: Binding { level } set: { send(.tool(.sound(.set(row.id, $0)))) }, in: 0...1, step: 0.05) { Text("Volume of \(row.name)") }
        }
    }
}

/// On the bench: the apps that play now.
struct SoundWidget: View {
    let store: SoundStore

    var body: some View {
        let rows = Array((store.playing.isEmpty ? store.rows.filter { $0.volume < 1 } : store.playing).prefix(3))
        HStack(spacing: 0) {
            ToolIcon(tool: .sound, side: 46).frame(width: BenchLayout.cell)
            VStack(alignment: .leading, spacing: 1) {
                Text(Tool.sound.title).font(.system(size: 12, weight: .semibold))
                Text(!store.hasLooked ? "Listening…" : rows.isEmpty ? "Nothing plays" : rows.count == 1 ? "\(rows[0].name) \(SystemText.percent(rows[0].volume))" : "\(store.playing.count) apps play").font(.system(size: 10).monospacedDigit()).ink(0.75)
            }
            .padding(.leading, BenchLayout.gap)
            .layoutPriority(1)
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                ForEach(rows) { row in
                    AppIcon(bundleID: row.bundleID, side: 21)
                        .overlay(alignment: .bottom) {
                            Capsule().fill(Palette.text.color.opacity(0.25)).frame(width: 15, height: 2.5)
                                .overlay(alignment: .leading) { Capsule().fill(Palette.text.color).frame(width: 15 * row.volume) }
                                .offset(y: 5)
                        }
                        .transition(.opacity)
                }
            }
            .padding(.trailing, 4)
        }
        .lineLimit(1)
        .animation(Motion.crossFade, value: rows)
    }
}

/// Three small bars beside the name of an app that plays. A fixed pattern, it does not follow the sound.
private struct SoundWave: NSViewRepresentable {
    let isOn: Bool

    func makeNSView(context: Context) -> WaveView { WaveView() }
    func updateNSView(_ view: WaveView, context: Context) { view.show(isOn) }

    final class WaveView: NSView {
        private let bars = (0..<3).map { _ in CALayer() }
        private var isOn = false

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
        required init?(coder: NSCoder) { fatalError("WaveView is only created in code") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: 2.5, height: bounds.height)
                bar.position = CGPoint(x: 1.25 + CGFloat(index) * 4.5, y: bounds.midY)
            }
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { run() }
        }

        func show(_ isOn: Bool) {
            guard isOn != self.isOn else { return }
            self.isOn = isOn
            run()
        }

        private func run() {
            for (index, bar) in bars.enumerated() {
                bar.removeAnimation(forKey: "beat")
                bar.transform = CATransform3DMakeScale(1, [0.45, 0.9, 0.6][index], 1)
                guard isOn else { continue }
                let beat = CAKeyframeAnimation(keyPath: "transform.scale.y")
                beat.values = [[0.35, 1, 0.5, 0.8, 0.35], [0.9, 0.4, 1, 0.55, 0.9], [0.5, 0.85, 0.3, 1, 0.5]][index]
                (beat.duration, beat.repeatCount, beat.beginTime) = (1.1 + 0.17 * Double(index), .infinity, 0.001)
                bar.add(beat, forKey: "beat")
            }
        }
    }
}
