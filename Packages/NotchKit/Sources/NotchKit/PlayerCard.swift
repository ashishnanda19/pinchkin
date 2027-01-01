import AppKit
import Core
import DesignSystem
import NowPlaying
import Observation
import SwiftUI

/// What the window of the small player tells its card.
@MainActor
@Observable
public final class PlayerFace {
    /// It grows out of nothing and goes back into it.
    public var isHere = false
    /// On the lock screen there is nothing to move or to close.
    public var isLocked = false
    public init() {}
}

/// The player as a small pane of glass: on the lock screen between the clock and the login, or floating on the desktop.
public struct PlayerCard: View {
    private let store: PlaybackStore
    private let settings: AppSettings
    private let face: PlayerFace
    private let send: (AppAction) -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public nonisolated static let size = CGSize(width: 312, height: 146)
    private static let cover: CGFloat = 50

    public init(store: PlaybackStore, settings: AppSettings, face: PlayerFace, send: @escaping (AppAction) -> Void) { (self.store, self.settings, self.face, self.send) = (store, settings, face, send) }

    public var body: some View {
        let snapshot = store.snapshot
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                cover
                VStack(alignment: .leading, spacing: 1) {
                    MarqueeText(text: snapshot.track?.title ?? "Nothing is playing").id(snapshot.track?.id)
                    if let artist = snapshot.track?.artist { Text(artist).font(.system(size: 12)).ink(0.8).lineLimit(1) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([snapshot.track?.title, snapshot.track?.artist].compactMap(\.self).joined(separator: ", "))
                .accessibilityAddTraits(.isStaticText)
                AudioBars(isPlaying: snapshot.isPlaying).frame(width: 18, height: 15).accessibilityHidden(true)
            }
            .frame(height: Self.cover)
            Spacer(minLength: 0)
            if let track = snapshot.track {
                ProgressRow(snapshot: snapshot, canSeek: snapshot.canControl, onSeek: { send(.seek(to: $0)) }, onDrag: { _ in })
                    .id(track.id)
                    .allowsHitTesting(snapshot.canControl)
            }
            Spacer(minLength: 0)
            TransportControls(isPlaying: snapshot.isPlaying, send: send)
                .disabled(!snapshot.canControl)
                .frame(maxWidth: .infinity)
                .overlay {
                    if !face.isLocked {
                        HStack {
                            StageButton(mode: settings.stageMode, isPlaying: snapshot.isPlaying, send: send)
                            Spacer()
                            Button { send(.setPlayerFloats(false)) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                                .buttonStyle(TransportButtonStyle())
                                .help("Close the small player")
                                .accessibilityLabel("Close the small player")
                        }
                        .opacity(hovering ? 1 : 0.7)
                        .transition(.opacity)
                    }
                }
        }
        .padding(.horizontal, 16)
        .padding(.top, 15)
        .padding(.bottom, 11)
        .frame(width: Self.size.width, height: Self.size.height)
        // Only the ground moves the window. On it lie a timeline that is dragged too, and buttons.
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture(), isEnabled: !face.isLocked) }
        .deskGlass(radius: 28)
        .scaleEffect(reduceMotion || face.isHere ? 1 : 0.7)
        .blur(radius: reduceMotion || face.isHere ? 0 : 14)
        .opacity(face.isHere ? 1 : 0)
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: face.isHere)
        .animation(Motion.crossFade, value: face.isLocked)
        .animation(Motion.crossFade, value: hovering)
        .onPointer { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Small player")
    }

    /// With the icon of the app that plays. A click opens it, not on the lock screen.
    private var cover: some View {
        let player = store.snapshot.track?.sourceBundleID
        return Button { if let player { send(.openPlayer(player)) } } label: {
            ArtworkView(image: store.artwork, side: Self.cover, radius: 12)
                .overlay(alignment: .bottomTrailing) {
                    if let icon = player.flatMap(Player.init).flatMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.rawValue) }).map({ NSWorkspace.shared.icon(forFile: $0.path(percentEncoded: false)) }) {
                        Image(nsImage: icon).resizable().interpolation(.high).frame(width: 21, height: 21).shadow(color: .black.opacity(0.4), radius: 2, y: 1).offset(x: 5, y: 5)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(player == nil || face.isLocked)
        .help("Open the player")
        .accessibilityLabel("Open the player")
    }
}
