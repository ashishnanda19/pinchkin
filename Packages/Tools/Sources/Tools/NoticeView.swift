import Core
import DesignSystem
import SwiftUI

extension Notice {
    /// The app is named only if the title does not already say it.
    var showsApp: Bool { !app.isEmpty && app.localizedCaseInsensitiveCompare(title) != .orderedSame }

    /// What the view needs below the notch.
    public var height: CGFloat {
        let lines: CGFloat = text.isEmpty ? 0 : text.count > 46 || text.contains("\n") ? 2 : 1
        return max((showsApp ? 13 : 0) + 17 + lines * 14.5, 42) + 20 + (actions.isEmpty ? 0 : 36)
    }
}

/// One notification, below the closed notch. A click on it opens its app, as on the banner of macOS.
public struct NoticeView: View {
    let notice: Notice
    let store: NoticeStore
    let send: (AppAction) -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(notice: Notice, store: NoticeStore, send: @escaping (AppAction) -> Void) { (self.notice, self.store, self.send) = (notice, store, send) }

    public var body: some View {
        VStack(spacing: 8) {
            Button { send(.tool(.notice(.open(notice.id)))) } label: {
                HStack(spacing: 11) {
                    Group {
                        if let id = notice.bundleID { AppIcon(bundleID: id, side: 42) } else { BellIcon(side: 42) }
                    }
                    .phaseAnimator([false, true], trigger: notice.id) { [reduceMotion] icon, isUp in icon.scaleEffect(isUp && !reduceMotion ? 1.16 : 1) } animation: { $0 ? Motion.snappy.animation : Motion.land.animation }
                    VStack(alignment: .leading, spacing: 0) {
                        if notice.showsApp { Text(notice.app).font(.system(size: 10.5, weight: .medium)).ink(0.7).frame(height: 13) }
                        Text(notice.title).font(.system(size: 13, weight: .semibold)).frame(height: 17)
                        if !notice.text.isEmpty { Text(notice.text).font(.system(size: 11.5)).ink(0.88).lineLimit(2).multilineTextAlignment(.leading) }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 24)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel([notice.app, notice.title, notice.text].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityHint("Opens it")
            if !notice.actions.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(notice.actions.enumerated()), id: \.offset) { place, title in
                        // The first one is what the app suggests.
                        Button { send(.tool(.notice(.press(notice.id, place)))) } label: { Text(title).frame(maxWidth: .infinity) }
                            .buttonStyle(PillStyle(fill: place == 0 ? Palette.signal.color : nil, height: 28))
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { send(.tool(.notice(.dismiss(notice.id)))) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(PillStyle(width: 20, height: 20))
                .opacity(hovering ? 1 : 0.55)
                .help("Hide it here")
                .accessibilityLabel("Hide")
        }
        .padding(.top, 4)
        .padding(.bottom, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .modifier(PointerPlace { place in
            let isInside = place != nil
            if hovering != isInside { hovering = isInside }
            store.hold(isInside)
        })
        .animation(Motion.crossFade, value: hovering)
    }
}
