import AppKit
import Core
import DesignSystem
import NowPlaying
import SwiftUI
import Tools

struct ExpandedView: View {
    let store: PlaybackStore
    let volume: VolumeStore
    /// The small player lies on the desktop.
    let isFloating: Bool
    let namespace: Namespace.ID?
    let send: (AppAction) -> Void
    let onControlDrag: (Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                PosterButton(image: store.artwork, player: store.snapshot.track?.sourceBundleID, namespace: namespace, send: send)
                if let track = store.snapshot.track {
                    VStack(alignment: .leading, spacing: 1) {
                        MarqueeText(text: track.title)
                            .id(track.id)
                        if let artist = track.artist {
                            Text(artist)
                                .font(.system(size: 12))
                                .ink(0.8)
                                .lineLimit(1)
                        }
                    }
                    // A title that scrolls is drawn in a way that VoiceOver would skip.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel([track.title, track.artist].compactMap(\.self).joined(separator: ", "))
                    .accessibilityAddTraits(.isStaticText)
                    .localShade(PanelGlass.textShade)
                    Button { send(.setPlayerFloats(!isFloating)) } label: {
                        Image(systemName: isFloating ? "pip.exit" : "pip.enter").font(.system(size: 13, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(TransportButtonStyle())
                    .help(isFloating ? "Close the small player" : "Small player on the desktop")
                    .accessibilityLabel("Small player on the desktop")
                    .accessibilityValue(isFloating ? "On" : "Off")
                    .localShade(PanelGlass.controlShade, reach: 7)
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.isDetectionWorking ? "Nothing is playing" : "Music detection is not working on this macOS version")
                            .font(.system(size: store.isDetectionWorking ? 14 : 12, weight: .semibold))
                        if store.isDetectionWorking { Text("Play a song, and it shows here").font(.system(size: 12)).ink(0.8) }
                    }
                    .localShade(PanelGlass.textShade)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: NotchLayout.artwork)
            if let track = store.snapshot.track {
                ProgressRow(snapshot: store.snapshot, canSeek: store.snapshot.canControl, onSeek: { send(.seek(to: $0)) }, onDrag: onControlDrag)
                    .id(track.id)
                    .allowsHitTesting(store.snapshot.canControl)
                    .localShade(PanelGlass.progressShade, reach: 8)
                    .padding(.top, NotchLayout.progressGap)
                if let state = volume.state {
                    VolumeControl(state: state, send: send, onDrag: onControlDrag)
                        .localShade(PanelGlass.controlShade, reach: 7)
                        .padding(.top, NotchLayout.volumeGap)
                }
                Group {
                    if store.snapshot.isRefused {
                        // Grey buttons alone would not say what to do.
                        Button("Allow control in System Settings…") { send(.openAutomationSettings) }
                            .font(.system(size: 12, weight: .semibold))
                            .buttonStyle(TransportButtonStyle(width: 230))
                            .background(Palette.text.color.opacity(0.14), in: .capsule)
                            .localShade(PanelGlass.controlShade, reach: 7)
                    } else {
                        TransportControls(isPlaying: store.snapshot.isPlaying, send: send).disabled(!store.snapshot.canControl)
                    }
                }
                .padding(.top, NotchLayout.controlsGap)
            } else if !store.isDetectionWorking {
                Button("Check for updates…") { send(.update(.check)) }
                    .font(.system(size: 12, weight: .semibold))
                    .buttonStyle(TransportButtonStyle(width: 170))
                    .background(Palette.text.color.opacity(0.14), in: .capsule)
                    .localShade(PanelGlass.controlShade, reach: 7)
                    .padding(.top, NotchLayout.controlsGap)
            } else {
                HStack(spacing: 8) {
                    ForEach(Player.allCases.filter(\.isInstalled), id: \.self) { player in
                        Button("Open \(player.name)") { send(.openPlayer(player.rawValue)) }
                            .font(.system(size: 12, weight: .semibold))
                            .buttonStyle(TransportButtonStyle(width: 116))
                            .background(Palette.text.color.opacity(0.14), in: .capsule)
                    }
                }
                .localShade(PanelGlass.controlShade, reach: 7)
                .padding(.top, NotchLayout.progressGap + NotchLayout.progressHeight + NotchLayout.controlsGap)
            }
        }
        .frame(width: NotchLayout.openWidth - 2 * NotchLayout.contentInset, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// The cover. A click opens the app that plays the song.
private struct PosterButton: View {
    let image: CGImage?
    /// The bundle id, or nil without a song.
    let player: String?
    let namespace: Namespace.ID?
    let send: (AppAction) -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let name = player.flatMap(Player.init)?.name ?? "the player"
        Button { if let player { send(.openPlayer(player)) } } label: {
            ArtworkView(image: image, side: NotchLayout.artwork, radius: 12, namespace: namespace)
                .overlay {
                    if hovering {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.45))
                            .overlay { Image(systemName: "arrow.up.forward").font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.text.color) }
                            .transition(.opacity)
                    }
                }
                .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .scaleEffect(hovering && !reduceMotion ? 1.06 : 1)
        .modifier(PointerPlace { place in
            let isInside = place != nil && player != nil
            if hovering != isInside { hovering = isInside }
        })
        .animation(reduceMotion ? Motion.crossFade : Motion.snappy.animation, value: hovering)
        .disabled(player == nil)
        .help("Open \(name)")
        .accessibilityLabel("Open \(name)")
        .accessibilityHidden(player == nil)
    }
}

/// The volume of the Mac, in the middle below the timeline: the speaker mutes, the bar sets.
struct VolumeControl: View {
    let state: VolumeState
    let send: (AppAction) -> Void
    let onDrag: (Bool) -> Void
    static let barWidth: CGFloat = 170, gap: CGFloat = 4, side: CGFloat = 26

    var body: some View {
        let level = state.isMuted ? 0 : state.level
        HStack(spacing: Self.gap) {
            Button { send(.setMuted(!state.isMuted)) } label: {
                Image(systemName: level == 0 ? "speaker.slash.fill" : "speaker.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .ink(0.85)
            }
            .buttonStyle(TransportButtonStyle(width: Self.side, height: NotchLayout.volumeHeight))
            .help(state.isMuted ? "Sound on" : "Mute")
            .accessibilityLabel("Mute")
            .accessibilityAddTraits(state.isMuted ? .isSelected : [])
            DragBar(value: level, onMove: { send(.setVolume(($0 * 100).rounded() / 100)) }, onDrag: onDrag)
                .frame(width: Self.barWidth)
                .accessibilityRepresentation {
                    Slider(value: Binding(get: { level }, set: { send(.setVolume($0)) }), in: 0...1, step: VolumeStore.step) { Text("Volume") }
                        .accessibilityValue("\(Int((level * 100).rounded())) percent")
                }
            Image(systemName: "speaker.wave.3.fill", variableValue: level)
                .font(.system(size: 10.5, weight: .semibold))
                .ink(0.85)
                .frame(width: Self.side)
                .accessibilityHidden(true)
        }
        .frame(height: NotchLayout.volumeHeight)
    }
}

extension Player {
    fileprivate var name: String {
        switch self {
        case .music: "Music"
        case .spotify: "Spotify"
        }
    }

    @MainActor fileprivate var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: rawValue) != nil }
}

struct TransportControls: View {
    let isPlaying: Bool
    let send: (AppAction) -> Void

    var body: some View {
        HStack(spacing: NotchLayout.controlGap) {
            button("backward.fill", "Previous track", size: 12, .previous)
            button(isPlaying ? "pause.fill" : "play.fill", isPlaying ? "Pause" : "Play", size: 17, .togglePlayPause)
            button("forward.fill", "Next track", size: 12, .next)
        }
        .localShade(PanelGlass.controlShade, reach: 7)
    }

    private func button(_ symbol: String, _ label: LocalizedStringKey, size: CGFloat, _ command: PlaybackCommand) -> some View {
        Button { send(.playback(command)) } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(TransportButtonStyle())
        .accessibilityLabel(label)
    }
}

struct TransportButtonStyle: ButtonStyle {
    /// Wider than high gives a capsule.
    var width = NotchLayout.control
    var height = NotchLayout.control
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: width, height: height)
            .background(Palette.text.color.opacity(configuration.isPressed ? 0.22 : hovering ? 0.12 : 0), in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.35)
            .animation(Motion.snappy.animation, value: configuration.isPressed)
            .onPointer { hovering = $0 && isEnabled }
    }
}

struct ProgressRow: View {
    let snapshot: PlaybackSnapshot
    let canSeek: Bool
    let onSeek: (TimeInterval) -> Void
    let onDrag: (Bool) -> Void

    /// Position under the pointer while the user drags.
    @State private var dragged: TimeInterval?

    var body: some View {
        // A timer, not `.animation`: that schedule keeps the display link running at full rate
        // whatever its minimum interval, which cost 6 to 8% CPU. Two updates a second are enough here.
        TimelineView(TickSchedule(interval: 0.5, isRunning: snapshot.isPlaying && dragged == nil)) { context in
            row(position: dragged ?? snapshot.position(at: max(context.date, .now)))
        }
        .frame(height: NotchLayout.progressHeight)
    }

    @ViewBuilder
    private func row(position: TimeInterval) -> some View {
        HStack(spacing: 7) {
            time(position)
            if let duration = snapshot.track?.duration, duration > 0 {
                bar(position: position, duration: duration)
                time(duration)
            } else {
                Text("Live")
                    .font(.system(size: 10, weight: .medium))
            }
        }
        .background {
            // Without a seek bar the text sits on the brightest part of the light.
            if (snapshot.track?.duration ?? 0) <= 0 {
                Capsule().fill(Palette.notch.color.opacity(0.6)).padding(.horizontal, -8).padding(.vertical, -1)
            }
        }
    }

    private func time(_ seconds: TimeInterval) -> some View {
        Text(TimeFormat.clock(seconds))
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .accessibilityHidden(true)
    }

    private func bar(position: TimeInterval, duration: TimeInterval) -> some View {
        // Half a second ahead, where the song will be when the next tick comes.
        DragBar(value: (position + (snapshot.isPlaying && dragged == nil ? 0.5 : 0)) / duration, glide: 0.5, shines: snapshot.isPlaying, onMove: { dragged = $0 * duration }, onEnd: {
            onSeek($0 * duration)
            dragged = nil
        }, onDrag: onDrag)
        // For VoiceOver this is a slider in steps of ten seconds.
        .accessibilityRepresentation {
            Slider(value: Binding(get: { position }, set: { if canSeek { onSeek(min(max($0, 0), duration)) } }), in: 0...duration, step: 10) { Text("Position") }
                .accessibilityValue("\(TimeFormat.spoken(position)) of \(TimeFormat.spoken(duration))")
                .disabled(!canSeek)
        }
    }
}

/// Ticks at a fixed interval while running, and once when not.
struct TickSchedule: TimelineSchedule {
    let interval: TimeInterval
    let isRunning: Bool

    func entries(from start: Date, mode: Mode) -> AnyIterator<Date> {
        var next: Date? = start
        return AnyIterator {
            defer { next = isRunning ? next?.addingTimeInterval(interval) : nil }
            return next
        }
    }
}

enum TimeFormat {
    /// "3 minutes, 5 seconds" instead of "3:05", for VoiceOver.
    static func spoken(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return spoken(0) }
        return Duration.seconds(Int(seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    static func clock(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
