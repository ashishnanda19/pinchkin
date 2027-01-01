import Core
import DesignSystem
import SwiftUI

/// The favourite apps in one row. A click opens one.
struct Dock: View {
    let store: LauncherStore
    let send: (AppAction) -> Void
    @State private var hovering = false

    var body: some View {
        if store.pinned.isEmpty { empty } else { row }
    }

    /// In the columns of the tools above it, and all of it is the button.
    private var empty: some View {
        Button { send(.tool(.show(.apps))) } label: {
            HStack(spacing: BenchLayout.gap) {
                Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Palette.text.color.opacity(hovering ? 0.22 : 0.12), in: .rect(cornerRadius: 10, style: .continuous))
                    .frame(width: BenchLayout.cell)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Quick apps").font(.system(size: 12, weight: .semibold))
                    Text("Keep your favorite apps here, one click away").font(.system(size: 10.5)).ink(0.75)
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onPointer { hovering = $0 }
        .animation(Motion.crossFade, value: hovering)
        .accessibilityLabel("Quick apps, choose your favorite apps")
    }

    private var row: some View {
        HStack(spacing: 4) {
            ForEach(Array(store.pinned.enumerated()), id: \.element) { index, id in
                LaunchButton(id: id, name: store.name(of: id), side: 42, jumps: store.launched.id == id ? store.launched.count : 0) { send(.tool(.apps(.open(index)))) }
            }
            Spacer(minLength: 0)
            Button { send(.tool(.show(.apps))) } label: { Image(systemName: "plus").font(.system(size: 13, weight: .semibold)) }
                .buttonStyle(PillStyle(width: 30, height: 30))
                .frame(width: BenchLayout.dock)
                .help("Choose your favorite apps")
                .accessibilityLabel("Quick apps")
        }
    }
}

/// An app that jumps when it is opened, as in the Dock.
private struct LaunchButton: View {
    let id: String
    let name: String
    let side: CGFloat
    let jumps: Int
    let open: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: open) {
            AppIcon(bundleID: id, side: side)
                .keyframeAnimator(initialValue: 0.0, trigger: jumps) { [reduceMotion] icon, height in icon.offset(y: reduceMotion ? 0 : -height) } keyframes: { _ in
                    CubicKeyframe(12, duration: 0.16)
                    SpringKeyframe(0, duration: 0.5, spring: .bouncy)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background { if hovering { Glow(strength: 0.22).transition(.opacity) } }
        .scaleEffect(hovering && !reduceMotion ? 1.14 : 1)
        .onPointer { hovering = $0 }
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: hovering)
        .help(name)
        .accessibilityLabel("Open \(name)")
    }
}

/// The favourites above, all other apps below. A click on one of those puts it into the row.
struct AppsView: View {
    let store: LauncherStore
    let back: () -> Void
    let send: (AppAction) -> Void
    let onKeys: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var store = store
        HStack(spacing: 8) {
            Rail(back: back) {}
            VStack(spacing: 8) {
                HStack(spacing: 2) {
                    if store.pinned.isEmpty { Text("Click an app to keep it here").font(.system(size: 12, weight: .medium)).ink(0.75) }
                    ForEach(Array(store.pinned.enumerated()), id: \.element) { index, id in
                        LaunchButton(id: id, name: store.name(of: id), side: 42, jumps: store.launched.id == id ? store.launched.count : 0) { send(.tool(.apps(.open(index)))) }
                            .overlay(alignment: .topTrailing) {
                                Button { send(.tool(.apps(.unpin(index)))) } label: {
                                    Image(systemName: "minus.circle.fill").font(.system(size: 13)).symbolRenderingMode(.palette).foregroundStyle(Palette.notch.color, Palette.text.color)
                                }
                                .buttonStyle(.plain)
                                .help("Take it out of the row")
                                .accessibilityLabel("Remove \(store.name(of: id))")
                            }
                            .transition(reduceMotion ? .opacity : .offset(y: 60).combined(with: .scale(scale: 0.6)).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                SearchField(prompt: "Search your apps", text: $store.query, onKeys: onKeys)
                if store.pinned.count >= LauncherStore.limit {
                    Text("The row is full. Take one out to add another.").font(.system(size: 11)).ink(0.75)
                }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 8) {
                        ForEach(Array(store.found.enumerated()), id: \.element.id) { index, app in
                            Button { send(.tool(.apps(.pin(index)))) } label: {
                                VStack(spacing: 1) {
                                    AppIcon(bundleID: app.id, side: 42)
                                    Text(app.name).font(.system(size: 9.5)).lineLimit(1).ink(0.85)
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Add \(app.name)")
                        }
                    }
                    .padding(.vertical, 8)
                }
                .scrollIndicators(.automatic)
                .modifier(SoftEnds())
                .disabled(store.pinned.count >= LauncherStore.limit)
                .opacity(store.pinned.count >= LauncherStore.limit ? 0.5 : 1)
                .overlay { if store.found.isEmpty, !store.query.isEmpty { Text("No app with this name").font(.system(size: 12)).ink(0.75) } }
            }
        }
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: store.pinned)
    }
}
