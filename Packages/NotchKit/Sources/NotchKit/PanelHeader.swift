import Core
import DesignSystem
import Observation
import SwiftUI
import Today

/// The tab that open panels show. It is kept when the panel closes.
@MainActor
@Observable
final class PanelTabs {
    var selected = NotchTab.music
    #if DEBUG
    /// Only for the pictures of the probe.
    var forcesContrast = false
    #endif
}

/// The strip beside the hardware notch: tabs on the left, the Music Stage and the battery on the right.
struct PanelHeader: View {
    let tab: NotchTab
    let battery: BatteryState?
    let stageMode: StageMode
    let isPlaying: Bool
    /// How many coding agents wait for an answer.
    let questions: Int
    let send: (AppAction) -> Void

    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hasMoreContrast) private var hasMoreContrast

    var body: some View {
        HStack(spacing: NotchLayout.tabGap) {
            button(.music, "music.note", "Music")
            // The icon carries the date.
            button(.today, "\(Calendar.current.component(.day, from: .now)).calendar", "Calendar")
            button(.files, "square.stack.fill", "Files and AirDrop")
            button(.tools, "circle.grid.2x2.fill", "Tools")
                .overlay(alignment: .topTrailing) {
                    if questions > 0 { Circle().fill(Palette.today.color).frame(width: 7, height: 7).offset(x: -2, y: 3).transition(.scale).accessibilityHidden(true) }
                }
                .accessibilityValue(questions > 0 ? "\(questions) waiting for an answer" : "")
            Spacer(minLength: 0)
            StageButton(mode: stageMode, isPlaying: isPlaying, send: send)
            if let battery { BatteryView(state: battery).padding(.leading, 4) }
        }
        .padding(.horizontal, NotchLayout.headerInset)
        .frame(width: NotchLayout.openWidth)
        .animation(reduceMotion ? Motion.crossFade : Motion.snappy.animation, value: tab)
    }

    private func button(_ target: NotchTab, _ symbol: String, _ label: LocalizedStringKey) -> some View {
        Button { send(.showTab(target)) } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .opacity(tab == target ? 1 : Emphasis.text(0.6, isIncreased: hasMoreContrast))
        }
        .buttonStyle(TransportButtonStyle(width: NotchLayout.tabWidth))
        .background {
            // One capsule that slides from tab to tab.
            if tab == target {
                let capsule = Capsule()
                    .fill(Palette.text.color.opacity(hasMoreContrast ? 0.32 : 0.2))
                    .strokeBorder(Palette.text.color.opacity(hasMoreContrast ? 0.8 : 0), lineWidth: 1)
                if reduceMotion { capsule.transition(.opacity) } else { capsule.matchedGeometryEffect(id: "tab", in: namespace) }
            }
        }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(tab == target ? .isSelected : [])
    }
}

/// Shows or hides the Music Stage on the desktop. It works without music too.
struct StageButton: View {
    let mode: StageMode
    let isPlaying: Bool
    let send: (AppAction) -> Void

    var body: some View {
        let isShown = mode.isShown(isPlaying: isPlaying)
        Button { send(.setStageMode(mode.toggled(isPlaying: isPlaying))) } label: {
            Image(systemName: isShown ? "music.note.tv.fill" : "music.note.tv")
                .font(.system(size: 14, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(TransportButtonStyle())
        .background(Palette.text.color.opacity(isShown ? 0.18 : 0), in: .circle)
        .help(isShown ? "Hide the Music Stage" : "Show the Music Stage on the desktop")
        .accessibilityLabel("Music Stage on the desktop")
        .accessibilityValue(isShown ? "On" : "Off")
    }
}
