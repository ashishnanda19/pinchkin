import Core
import DesignSystem
import NowPlaying
import Shelf
import SwiftUI
import Today
import Tools

struct NotchView: View {
    let controller: NotchController
    let lens: BackdropLens
    let store: PlaybackStore
    let volume: VolumeStore
    let settings: AppSettings
    let shelf: ShelfStore
    let tabs: PanelTabs
    let calendar: CalendarStore
    let battery: BatteryStore
    let tools: ToolBox
    let anchor: NotchAnchor
    let send: (AppAction) -> Void
    /// The user clicked a shelf item and may use the keyboard now.
    let onShelfClick: () -> Void
    /// A tool wants the keyboard, or no longer needs it.
    let onTyping: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var namespace

    /// The music is higher by the row with the volume. Many displays have none that the Mac can change.
    static func musicExtra(_ store: PlaybackStore, _ volume: VolumeStore) -> CGFloat { store.snapshot.track != nil && volume.state != nil ? NotchLayout.volumeExtra : 0 }

    /// How much higher the panel is than for the calendar.
    static func extra(for tab: NotchTab, store: PlaybackStore, volume: VolumeStore, tools: ToolBox, shelf: ShelfStore) -> CGFloat {
        switch tab {
        case .music: musicExtra(store, volume)
        case .today: 0
        case .files: ShelfView.extra(shelf)
        case .tools: BenchLayout.extra(for: tools.open)
        }
    }

    private var hasMoreContrast: Bool {
        #if DEBUG
        if tabs.forcesContrast { return true }
        #endif
        return contrast == .increased
    }

    var body: some View {
        let state = controller.state
        // A drag needs the files tab, and leaves the chosen tab as it was if it goes away again.
        let tab = state == .dropTarget ? .files : tabs.selected
        let extra = Self.extra(for: tab, store: store, volume: volume, tools: tools, shelf: shelf), notice = state == .notice ? tools.notices.current : nil, glance = tools.glance(hasMusic: controller.showsMusic)
        let form = NotchLayout.form(for: state, anchor: anchor, extra: notice?.height ?? extra, wing: glance == nil ? NotchLayout.wing : NotchLayout.wideWing), openForm = NotchLayout.form(for: .expanded, anchor: anchor, extra: extra)
        let shape = NotchShape(form: form)
        let isOpen = state == .expanded || state == .dropTarget
        ZStack(alignment: .top) {
            // Always covers the hardware notch, whatever the moving shape does on its way back.
            NotchShape(form: NotchLayout.form(for: .idle, anchor: anchor)).fill(Palette.notch.color)
            LensBody(shape: shape, lens: lens, openForm: openForm,
                     solidHeight: anchor.closed.height, lightY: openForm.size.height - extra - NotchLayout.lightFromBottom, isOpen: isOpen, isDeep: tab == .tools || tab == .files && extra > 0, showsLight: tab == .music, isPlaying: store.snapshot.isPlaying, trackID: store.snapshot.track?.id)
            content(for: state, tab: tab, extra: extra, glance: glance)
                .clipShape(shape)
            if hasMoreContrast, state != .idle {
                shape.stroke(Palette.text.color.opacity(0.6), lineWidth: 1)
            }
        }
        .padding(.top, anchor.topGap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Palette.text.color)
        .animation(reduceMotion ? Motion.crossFade : isOpen || state == .notice ? Motion.morph.animation : Motion.settle.animation, value: state)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: tab)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: extra)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: glance)
        .animation(reduceMotion ? Motion.crossFade : Motion.morph.animation, value: notice)
        .environment(\.colorScheme, .dark)
        .environment(\.hasMoreContrast, hasMoreContrast)
    }

    @ViewBuilder
    private func content(for state: NotchState, tab: NotchTab, extra: CGFloat, glance: Glance?) -> some View {
        ZStack(alignment: .top) {
            Color.clear
            switch state {
            case .hidden:
                EmptyView()
            case .idle:
                Color.clear
                    .frame(width: anchor.closed.width, height: anchor.closed.height)
                    .accessibilityElement()
                    .accessibilityLabel("Notch")
                    .opensNotch(send)
            case .peek:
                PeekView(store: store, anchor: anchor, glance: glance, showsMusic: controller.showsMusic, namespace: reduceMotion ? nil : namespace)
                    .opensNotch(send)
                    .transition(.opacity)
            case .notice:
                if let notice = tools.notices.current {
                    NoticeView(notice: notice, store: tools.notices, send: send)
                        .frame(width: NotchLayout.noticeWidth - 2 * NotchLayout.noticeInset, height: notice.height)
                        .padding(.top, NotchLayout.contentTop(anchor, isNotice: true))
                        .id(notice.id)
                        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: -14)).animation(Motion.contentIn), removal: .opacity.animation(Motion.contentOut)))
                }
            case .expanded, .dropTarget:
                let header = NotchLayout.header(anchor)
                ZStack(alignment: .top) {
                    PanelHeader(tab: tab, battery: battery.state, stageMode: settings.stageMode, isPlaying: store.snapshot.isPlaying, questions: tools.agents.waiting, send: send)
                        .frame(height: header.height)
                        .padding(.top, header.top)
                    Group {
                        switch tab {
                        case .music:
                            ExpandedView(store: store, volume: volume, isFloating: settings.playerFloats, namespace: reduceMotion ? nil : namespace, send: send,
                                         onControlDrag: { controller.handle(.controlDrag($0)) })
                                .frame(height: NotchLayout.contentHeight + extra)
                                .transition(tabTransition(from: .leading))
                        case .today:
                            DayView(store: calendar, send: send)
                                .frame(width: NotchLayout.openWidth - 2 * NotchLayout.headerInset, height: NotchLayout.contentHeight)
                                .transition(tabTransition(from: .trailing))
                        case .files:
                            ShelfView(shelf: shelf, target: controller.dropSpot, dragPoint: controller.dragPoint, send: send,
                                      onHold: { controller.handle(.controlDrag($0)) }, onClick: onShelfClick, onKeys: onTyping)
                                .frame(width: NotchLayout.openWidth - 2 * NotchLayout.shelfInset, height: NotchLayout.contentHeight + extra)
                                .transition(tabTransition(from: .trailing))
                        case .tools:
                            ToolsView(box: tools, send: send, onHold: { controller.handle(.controlDrag($0)) }, onKeys: onTyping)
                                .frame(width: NotchLayout.openWidth - 2 * NotchLayout.shelfInset, height: NotchLayout.contentHeight + extra)
                                .transition(tabTransition(from: .trailing))
                        }
                    }
                    .padding(.top, NotchLayout.contentTop(anchor))
                }
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity.animation(Motion.contentIn), removal: .opacity.animation(Motion.contentOut)))
            }
        }
    }

    /// Each tab comes from its own side, by a small distance.
    private func tabTransition(from edge: HorizontalEdge) -> AnyTransition {
        reduceMotion ? .opacity : .offset(x: edge == .leading ? -24 : 24).combined(with: .opacity)
    }
}

struct PeekView: View {
    let store: PlaybackStore
    let anchor: NotchAnchor
    /// What the tools want to show here.
    let glance: Glance?
    let showsMusic: Bool
    let namespace: Namespace.ID?

    var body: some View {
        let wing = glance == nil ? NotchLayout.wing : NotchLayout.wideWing
        HStack(spacing: 0) {
            Group {
                if let item = glance?.left { GlanceItem(item: item) } else {
                    ArtworkView(image: store.artwork, side: NotchLayout.peekArtwork, radius: 8, namespace: namespace)
                }
            }
            .frame(width: wing)
            Spacer(minLength: 0)
            Group {
                if let item = glance?.right { GlanceItem(item: item) } else { AudioBars(isPlaying: store.snapshot.isPlaying).frame(width: 18, height: 14) }
            }
            .frame(width: wing)
        }
        .frame(width: anchor.closed.width + 2 * wing, height: anchor.closed.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsMusic || glance == nil ? [glance?.summary, label].compactMap(\.self).joined(separator: ". ") : glance?.summary ?? "")
    }

    private var label: String {
        guard let track = store.snapshot.track else { return "Music" }
        let state = store.snapshot.isPlaying ? "Playing" : "Paused"
        return "\(state): \([track.title, track.artist].compactMap(\.self).joined(separator: ", "))"
    }
}

extension View {
    /// The closed notch opens when the pointer rests on it. For VoiceOver it is a button.
    fileprivate func opensNotch(_ send: @escaping (AppAction) -> Void) -> some View {
        accessibilityAddTraits(.isButton).accessibilityHint("Opens music, calendar, files and tools").accessibilityAction { send(.openNotch) }
    }

    /// Moves the artwork between the wing and the open panel. Without a namespace it simply cross-fades.
    @ViewBuilder
    func matchedArtwork(_ namespace: Namespace.ID?) -> some View {
        if let namespace { matchedGeometryEffect(id: "artwork", in: namespace) } else { self }
    }
}
