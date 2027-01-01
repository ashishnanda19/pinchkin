import AppKit
import Core
import DesignSystem
import NowPlaying
import SwiftUI

struct WelcomeView: View {
    let model: WelcomeModel
    let settings: AppSettings
    let store: PlaybackStore
    let login: LoginItem
    /// True for a notch, false for a pill, nil for neither.
    let hasNotch: () -> Bool?
    let dispatcher: ActionDispatcher
    let close: () -> Void

    static let size = CGSize(width: 720, height: 590)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isTitleFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            WelcomeScene(page: model.page, store: store, settings: settings)
            ZStack {
                columns
                    .id(model.page)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(x: model.isGoingBack ? -36 : 36).combined(with: .opacity), removal: .opacity))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .tint(Palette.signal.color)
        .animation(reduceMotion ? Motion.crossFade : Motion.settle.animation, value: model.page)
        .onChange(of: model.page) { isTitleFocused = true }
        // These happen without a press, so VoiceOver would not notice.
        .onChange(of: model.hasOpenedNotch) { if model.hasOpenedNotch { announce("The notch is open") } }
        .onChange(of: store.snapshot.track?.id) { if model.page == .music, let track = store.snapshot.track { announce("Found \(track.title)") } }
    }

    private func announce(_ text: LocalizedStringResource) { AccessibilityNotification.Announcement(String(localized: text)).post() }

    // MARK: Pages

    /// What the page is about on the left, what to do on the right.
    private var columns: some View {
        HStack(alignment: .top, spacing: 36) {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.system(size: 26, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isTitleFocused)
                ForEach(Array(text.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph).font(.system(size: 13)).lineSpacing(2.5).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 296, alignment: .leading)
            // Read column by column, not line by line across both.
            .accessibilityElement(children: .contain)
            card
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14, style: .continuous))
        }
        .padding(.horizontal, 40)
        .padding(.top, 30)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var title: LocalizedStringKey {
        switch model.page {
        case .welcome: "Welcome to \(AppInfo.name)"
        case .music: "Your music"
        case .lyrics: "Lyrics and privacy"
        case .finish: "You're all set"
        }
    }

    private var text: [LocalizedStringKey] {
        switch model.page {
        case .welcome: ["Your music, your day and the files you need in a moment now live in the notch.", "Point at it and it opens. Move away and it closes."]
        case .music: ["\(AppInfo.name) follows Apple Music and Spotify by itself. There is nothing to connect and no account to add."]
        case .lyrics: ["Lyrics come from lrclib.net, a free service run by volunteers. To find them, the app sends four things about the song that is playing.",
                       "The only thing added is the name and version of this app. Like every website, lrclib.net sees your internet address. Lyrics that were found stay on this Mac."]
        case .finish: ["Settings are behind the logo in the menu bar. To keep a file at hand, drag it onto the notch.",
                       "The calendar asks for permission only when you turn it on in the notch."]
        }
    }

    @ViewBuilder
    private var card: some View {
        switch model.page {
        case .welcome: tryIt
        case .music: music
        case .lyrics: privacy
        case .finish: choices
        }
    }

    // MARK: Welcome

    private var tryIt: some View {
        let hasNotch = hasNotch(), isDone = model.hasOpenedNotch
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: isDone ? "checkmark.circle.fill" : hasNotch == nil ? "macbook.slash" : "cursorarrow.rays")
                .font(.system(size: 26))
                .foregroundStyle(isDone ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(isDone ? "That's all there is to it" : hasNotch == nil ? "This display has no notch" : "Try it now").font(.headline)
                Text(isDone ? "Look around in it. It closes when you move away."
                     : hasNotch == nil ? "You can turn on a pill for it later, in the General settings."
                     : hasNotch == true ? "Rest the pointer on the real notch, at the top of your screen. Without a mouse, choose Open the Notch in the menu bar." : "Rest the pointer on the small pill at the top of your screen. Without a mouse, choose Open the Notch in the menu bar.")
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .animation(Motion.crossFade, value: isDone)
        .accessibilityElement(children: .combine)
    }

    // MARK: Music

    @ViewBuilder
    private var music: some View {
        Group {
            if let track = store.snapshot.track {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        CoverPicture(artwork: store.artwork, side: 58)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.headline).lineLimit(2)
                            if let artist = track.artist { Text(artist).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer(minLength: 0)
                        if store.snapshot.canControl {
                            Button { dispatcher.send(.playback(.togglePlayPause)) } label: {
                                Image(systemName: store.snapshot.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 15)).frame(width: 22, height: 22)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .buttonBorderShape(.circle)
                            .accessibilityLabel(store.snapshot.isPlaying ? "Pause" : "Play")
                        }
                    }
                    Label {
                        Text(store.snapshot.canControl ? "Found it. The button controls it too. macOS may ask you to allow that." : store.snapshot.isRefused ? "Found it. To control it from the notch, allow it in System Settings, Privacy & Security, Automation." : "Found it.")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else if store.isDetectionWorking {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Waiting for a song").font(.headline)
                    }
                    let players = InstalledPlayer.all
                    if !players.isEmpty {
                        HStack(spacing: 10) {
                            ForEach(players) { player in
                                Button { dispatcher.send(.openPlayer(player.id)) } label: {
                                    HStack(spacing: 6) {
                                        Image(nsImage: player.icon).resizable().interpolation(.high).frame(width: 20, height: 20).accessibilityHidden(true)
                                        Text("Open \(player.name)")
                                    }
                                }
                                .controlSize(.large)
                            }
                        }
                    }
                    Text("Start any song there. It appears here by itself.").foregroundStyle(.secondary)
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 22)).foregroundStyle(.orange).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Music can't be detected").font(.headline)
                        Text("The way to read it does not work on this macOS version. Files, calendar and battery work without it.").foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18)
        .animation(Motion.crossFade, value: store.snapshot.track?.id)
    }

    // MARK: Lyrics

    private var privacy: some View {
        let track = store.snapshot.track, isOn = settings.stageShowsLyrics
        return VStack(alignment: .leading, spacing: 0) {
            Text(isOn ? "Sent to lrclib.net" : "Nothing is sent").font(.headline).contentTransition(.opacity).padding(.bottom, 8)
            VStack(spacing: 5) {
                row("Title", track?.title)
                row("Artist", track?.artist)
                row("Album", track?.album)
                row("Length", track?.duration.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) })
            }
            .opacity(isOn ? 1 : 0.4)
            Divider().padding(.vertical, 13)
            Toggle(isOn: Binding(get: { isOn }, set: { dispatcher.send(.stage(.lyrics($0))) })) { Text("Show lyrics").frame(maxWidth: .infinity, alignment: .leading) }
                .toggleStyle(.switch)
        }
        .padding(18)
        .animation(Motion.crossFade, value: isOn)
    }

    /// With the values of the song that plays now, if there is one.
    private func row(_ name: LocalizedStringKey, _ value: String?) -> some View {
        HStack(spacing: 12) {
            Text(name).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
            Text(value ?? "–").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Finish

    private var choices: some View {
        VStack(alignment: .leading, spacing: 0) {
            choice("Music Stage", "Cover and lyrics on the desktop while music plays",
                   Binding(get: { settings.stageMode != .off }, set: { dispatcher.send(.setStageMode($0 ? .whilePlaying : .off)) }))
            Divider().padding(.vertical, 13)
            choice("Open at login", login.failed ? "macOS did not accept this. Move \(AppInfo.name) to the Applications folder and try again."
                   : login.needsApproval ? "macOS needs your permission for this" : "The notch is ready when you are",
                   Binding(get: { login.isOn }, set: { dispatcher.send(.setOpensAtLogin($0)) }))
            if login.needsApproval { Button("Open Login Items…") { dispatcher.send(.openLoginItems) }.padding(.top, 8) }
        }
        .padding(18)
    }

    private func choice(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
    }

    // MARK: Footer

    private var footer: some View {
        ZStack {
            HStack {
                if let back = WelcomePage(rawValue: model.page.rawValue - 1) {
                    Button("Back") { model.go(to: back) }.controlSize(.large)
                }
                Spacer()
                Button(action: forward) { Text(forwardTitle).frame(minWidth: 84) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
            HStack(spacing: 6) {
                ForEach(WelcomePage.allCases, id: \.self) { page in
                    Capsule()
                        .fill(page == model.page ? AnyShapeStyle(Palette.signal.color) : AnyShapeStyle(.tertiary))
                        .frame(width: page == model.page ? 20 : 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(model.page.rawValue + 1) of \(WelcomePage.allCases.count)")
            .accessibilityAddTraits(.isStaticText)
        }
        .padding(.horizontal, 40)
        .padding(.bottom, 26)
    }

    private var forwardTitle: LocalizedStringKey {
        switch model.page {
        case .welcome, .lyrics: "Continue"
        case .music: store.snapshot.track == nil ? "Skip for Now" : "Continue"
        case .finish: "Done"
        }
    }

    private func forward() {
        // From here on the user knows what is sent, and has chosen.
        if model.page == .lyrics { dispatcher.send(.finishWelcome) }
        if let next = WelcomePage(rawValue: model.page.rawValue + 1) { model.go(to: next) } else { close() }
    }
}

/// A music app on this Mac, with the name and icon it has there.
struct InstalledPlayer: Identifiable {
    let id: String
    let name: String
    let icon: NSImage

    @MainActor static let all = Player.allCases.compactMap { player -> InstalledPlayer? in
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.rawValue) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return InstalledPlayer(id: player.rawValue, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, icon: NSWorkspace.shared.icon(forFile: url.path))
    }
}
