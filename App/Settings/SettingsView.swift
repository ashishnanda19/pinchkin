import Core
import DesignSystem
import Lyrics
import NotchKit
import NowPlaying
import Shelf
import Stage
import SwiftUI
import Today
import Tools
import Updates

struct SettingsView: View {
    @Bindable var selection: SettingsSelection
    let settings: AppSettings
    let notices: NoticeStore
    let store: PlaybackStore
    let lyrics: LyricsStore
    let calendar: CalendarStore
    let login: LoginItem
    let neighbour: NotchNeighbour
    let arrivals: ArrivalWatcher
    let updates: UpdateStore
    let dispatcher: ActionDispatcher

    static let size = CGSize(width: 740, height: 600)

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: selection)
            .navigationSplitViewColumnWidth(190)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Form {
                switch selection.page {
                case .general: general
                case .notch: notch
                case .music: music
                case .stage: stage
                case .shelf: shelf
                case .tools: tools
                case .updates: UpdatesPage(updates: updates, send: dispatcher.send)
                case .about: AboutPage { dispatcher.send(.openWelcome) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(selection.page.heading)
        }
        .tint(Palette.signal.color)
        .frame(width: Self.size.width, height: Self.size.height)
    }

    /// Reads a setting directly and changes it through the dispatcher, like every other action.
    private func value<Value>(_ path: KeyPath<AppSettings, Value>, _ action: @escaping (Value) -> AppAction) -> Binding<Value> {
        Binding(get: { settings[keyPath: path] }, set: { dispatcher.send(action($0)) })
    }

    // MARK: General

    @ViewBuilder
    private var general: some View {
        Section {
            Toggle("Open at login", isOn: Binding(get: { login.isOn }, set: { dispatcher.send(.setOpensAtLogin($0)) }))
            if login.needsApproval {
                LabeledContent("macOS needs your permission for this") {
                    Button("Open Login Items…") { dispatcher.send(.openLoginItems) }
                }
            }
        } footer: {
            if login.failed { note("macOS did not accept this. Move \(AppInfo.name) to the Applications folder and try again.") }
        }
        // The user may have changed it in System Settings meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login.refresh() }
        Section("Displays") {
            Picker("Show the Music Stage on", selection: value(\.stageDisplays) { .stage(.displays($0)) }) {
                Text("Main display").tag(StageDisplays.main)
                Text("All displays").tag(StageDisplays.all)
                Text("Displays I choose").tag(StageDisplays.chosen)
            }
            if settings.stageDisplays == .chosen {
                ForEach(StageScreen.connected) { screen in
                    Toggle(screen.name, isOn: Binding(get: { settings.stageChosenDisplays.contains(screen.id) }, set: { dispatcher.send(.stage(.display(screen.id, isOn: $0))) }))
                        .padding(.leading, 16)
                }
            }
            Picker("Show a pill on displays without a notch", selection: value(\.pillMode) { .setPillMode($0) }) {
                Text("Never").tag(PillMode.off)
                Text("On the main display").tag(PillMode.mainScreen)
                Text("On all displays").tag(PillMode.allScreens)
            }
        }
        Section {
            permission("Calendar", "Shows your day in the notch", state: calendar.access == .allowed ? "Allowed" : calendar.access == .refused ? "Off" : nil,
                       button: calendar.access == .refused ? "Open System Settings…" : "Allow…",
                       action: .calendar(calendar.access == .refused ? .openSettings : .connect), isDone: calendar.access == .allowed)
            permission("Music and Spotify", "Plays, pauses and skips while another app, such as a browser, was the last to play", state: store.snapshot.isRefused ? "Off" : nil,
                       button: "Open System Settings…", action: .openAutomationSettings, isDone: false)
        } header: {
            Text("Permissions")
        } footer: {
            note("Everything else works without them. Permissions are only asked for when you use the feature.")
        }
    }

    private func permission(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, state: String?, button: LocalizedStringKey, action: AppAction, isDone: Bool) -> some View {
        LabeledContent {
            HStack {
                if let state { Text(state) }
                if !isDone { Button(button) { dispatcher.send(action) } }
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }

    // MARK: Notch

    @ViewBuilder
    private var notch: some View {
        Section {
            NotchPreview(delay: settings.hoverDelay)
        } footer: {
            note("Point at the small notch to try it.")
        }
        if let name = neighbour.name {
            Section {
                Label {
                    Text("\(name) also draws in the notch")
                    Text("The two cover each other. Quit one of them").foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                }
            }
        }
        Section {
            slider("Open after", value(\.hoverDelay) { .setHoverDelay($0) }, in: AppSettings.hoverDelayRange, step: 0.05,
                   text: settings.hoverDelay == 0 ? "At once" : "\(settings.hoverDelay.formatted(.number.precision(.fractionLength(2)))) s")
        } footer: {
            note("How long the pointer rests on the notch before it opens. A longer time avoids opening it by accident.")
        }
        Section {
            Toggle(isOn: value(\.hidesInFullScreen) { .setHidesInFullScreen($0) }) {
                Text("Hide while an app is full screen")
                Text("For films and presentations. Open the Notch in the menu bar still works")
            }
        }
        Section {
            Toggle(isOn: value(\.bendingGlass) { .setBendingGlass($0) }) {
                Text("Bending glass")
                Text("The glass bends the picture behind the panel at its edges")
            }
            if settings.bendingGlass, !ScreenAccess.isGranted {
                LabeledContent("Needs Screen Recording") { Text("Allow \(AppInfo.name) in System Settings > Privacy & Security, then reopen it").multilineTextAlignment(.trailing) }
            }
        } footer: {
            note("macOS allows this only with the Screen Recording permission. The picture is used for the glass alone and is never saved or sent.")
        }
    }

    // MARK: Music

    @ViewBuilder
    private var music: some View {
        Section("Now playing") {
            if let track = store.snapshot.track {
                LabeledContent {
                    Text(store.snapshot.isPlaying ? "Playing" : "Paused")
                } label: {
                    Text(track.title)
                    if let artist = track.artist { Text(artist) }
                }
                LabeledContent("Lyrics", value: lyricsState)
            } else {
                Text(store.isDetectionWorking ? "Play something in Apple Music or Spotify, and it appears here." : "Music detection is not working on this macOS version.")
                if !store.isDetectionWorking { Button("Check for Updates…") { dispatcher.send(.update(.check)) } }
            }
        }
        Section {
            slider("Show lyrics", value(\.lyricsOffset) { .setLyricsOffset($0) }, in: AppSettings.lyricsOffsetRange, step: 0.25, text: offsetText)
        } header: {
            Text("Timing")
        } footer: {
            note("If the words run ahead of the singer, move this to the left. If they come too late, move it to the right.")
        }
        Section("Privacy") {
            Text("To find lyrics, the title, artist, album and length of a song are sent to lrclib.net. Nothing is sent while lyrics or the Music Stage are off.")
                .foregroundStyle(.secondary)
        }
    }

    private var lyricsState: String {
        guard settings.wantsLyrics else { return "Off" }
        return switch lyrics.state {
        case .idle, .loading: "Searching…"
        case .ready: "Found"
        case .unavailable: "None with times for this song"
        case .failed: "Could not be loaded"
        }
    }

    private var offsetText: String {
        let seconds = settings.lyricsOffset
        return seconds == 0 ? "As published" : "\(abs(seconds).formatted()) s \(seconds > 0 ? "earlier" : "later")"
    }

    // MARK: Stage

    @ViewBuilder
    private var stage: some View {
        Section { StagePreview(settings: settings, artwork: store.artwork) }
        Section {
            Picker("Show it", selection: value(\.stageMode) { .setStageMode($0) }) {
                Text("Never").tag(StageMode.off)
                Text("While music plays").tag(StageMode.whilePlaying)
                Text("Always").tag(StageMode.always)
            }
        }
        Section("Look") {
            Toggle("Cover, artist and title", isOn: value(\.stageShowsPoster) { .stage(.poster($0)) })
            Toggle("Lyrics", isOn: value(\.stageShowsLyrics) { .stage(.lyrics($0)) })
            slider("Edge light", value(\.stageGlow) { .stage(.glow($0)) }, in: AppSettings.stageGlowRange, step: 0.1,
                   text: settings.stageGlow == 0 ? "Off" : settings.stageGlow.formatted(.percent.precision(.fractionLength(0))))
        }
        Section {
            Toggle(isOn: value(\.stageSavesEnergy) { .stage(.savesEnergy($0)) }) {
                Text("Save energy")
                Text("The light stands still. This is always so in Low Power Mode")
            }
            Picker(selection: value(\.lockLook) { .setLockLook($0) }) {
                Text("The Music Stage").tag(LockLook.stage)
                Text("A small player").tag(LockLook.player)
                Text("Nothing").tag(LockLook.nothing)
            } label: {
                Text("On the lock screen")
                Text(!LockScreenLayer.isAvailable ? "Not possible on this version of macOS" : settings.lockLook == .stage ? "With the time, while music plays. The password field appears when you type or click, and pausing shows the usual lock screen. Anyone near your Mac can see the song and its lyrics"
                    : settings.lockLook == .player ? "While music plays, between the clock and your name. Everything else stays as macOS shows it. Anyone near your Mac can see the song and use the player" : "The usual lock screen of macOS")
            }
            .disabled(!LockScreenLayer.isAvailable)
            Toggle(isOn: value(\.playerStays) { .setPlayerStays($0) }) {
                Text("The small player comes along after unlocking")
                Text("It glides to the desktop and floats there until you close it")
            }
            .disabled(!LockScreenLayer.isAvailable || settings.lockLook != .player)
            Toggle(isOn: value(\.stageKeepsDisplayOn) { .stage(.keepsDisplayOn($0)) }) {
                Text("Keep the display on while locked")
                Text("Only while music plays and the Mac is plugged in. Otherwise macOS switches it off after about 30 seconds")
            }
            .disabled(!LockScreenLayer.isAvailable || settings.lockLook != .stage)
            Toggle(isOn: value(\.stageHidesFromCapture) { .stage(.hidesFromCapture($0)) }) {
                Text("Hide from screenshots and recordings")
                Text("Others see your wallpaper instead when you share your screen")
            }
        }
    }

    // MARK: Shelf

    @ViewBuilder
    private var shelf: some View {
        Section {
            Picker("Keep items for", selection: value(\.shelfExpiry) { .setShelfExpiry($0) }) {
                Text("1 hour").tag(ShelfExpiry.hour)
                Text("24 hours").tag(ShelfExpiry.day)
                Text("7 days").tag(ShelfExpiry.week)
                Text("Until I remove them").tag(ShelfExpiry.never)
            }
        } footer: {
            note("The shelf only points to your files. When an item goes away, the file itself stays where it is.")
        }
        Section {
            Toggle(isOn: value(\.catchesAirDrop) { .setCatchesAirDrop($0) }) {
                Text("Catch files that come by AirDrop")
                Text("They fly into a tray on your desktop, ready to drag on. They also stay in the Downloads folder as usual")
            }
            if settings.catchesAirDrop, !arrivals.isAllowed {
                LabeledContent("macOS must allow the Downloads folder") { Button("Open System Settings…") { dispatcher.send(.openFolderSettings) } }
            }
            if settings.catchesAirDrop {
                Toggle(isOn: value(\.hidesAirDropNotice) { .setHidesAirDropNotice($0) }) {
                    Text("Close the notice of macOS")
                    Text("“AirDrop Complete” goes away at once, so only the light and the tray show. When someone else wants to send you something, macOS still asks")
                }
                if settings.hidesAirDropNotice, !notices.isAllowed {
                    LabeledContent("macOS must allow this under Accessibility") { Button("Open System Settings…") { dispatcher.send(.tool(.notice(.openPrivacySettings))) } }
                }
            }
        } header: {
            Text("AirDrop")
        } footer: {
            note("macOS asks once for the Downloads folder. \(AppInfo.name) only looks at which new files AirDrop has brought, not into them.")
        }
        Section {
            Text("Dropped text, images and Mail attachments have no file of their own. They are kept in the app's cache, which macOS may empty when the disk is nearly full.")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Tools

    @ViewBuilder
    private var tools: some View {
        Section {
            Toggle(isOn: value(\.keepsCopies) { .tool(.copies(.keep($0))) }) {
                Text("Keep what I copy")
                Text("The last 30 copies, in memory only. They are gone when \(AppInfo.name) quits")
            }
            if settings.keepsCopies {
                LabeledContent("macOS must allow pasting from other apps") { Button("Open System Settings…") { dispatcher.send(.tool(.copies(.openPrivacySettings))) } }
            }
        } footer: {
            note("What password managers mark as secret is never kept.")
        }
        Section {
            Toggle(isOn: value(\.claudeShortcut) { .setClaudeShortcut($0) }) {
                Text("Ask Claude with Control-Option-C")
                Text("Opens the chat in the notch from every app")
            }
        } footer: {
            note("ChatGPT answers through its app on this Mac, also with a free account. Claude answers through Claude Code, which needs a paid plan. Without one, your question opens in the Claude app, where a free account is enough. \(AppInfo.name) has no key of its own and never uses a sign-in that is paid by the question. Questions count against the limits of your plan. Dictation is written down on this Mac. Chats are gone when \(AppInfo.name) quits.")
        }
        Section {
            if settings.showsMarkets {
                Toggle(isOn: Binding(get: { settings.marketPin != nil }, set: { dispatcher.send(.tool(.market(.onNotch($0)))) })) {
                    Text("Price on the closed notch")
                    Text("The open notch shows prices either way. Choose which one with its pin under Markets")
                }
                .disabled(settings.marketSymbols.isEmpty)
            } else {
                LabeledContent {
                    Button("Turn On") { dispatcher.send(.tool(.market(.turnOn(true)))) }
                } label: {
                    Text("Live prices")
                    Text("From Yahoo Finance, which sees the symbols you follow. For personal use, and some prices are delayed")
                }
            }
            Toggle(isOn: value(\.weatherOnNotch) { .tool(.weather(.onNotch($0))) }) {
                Text("Weather on the closed notch")
                Text(settings.weatherPlace == nil ? "Choose a place under Weather in the notch first" : "The open notch shows the weather either way")
            }
            .disabled(settings.weatherPlace == nil)
            if settings.showsMarkets {
                LabeledContent {
                    Button("Turn Off") { dispatcher.send(.tool(.market(.turnOn(false)))) }
                } label: {
                    Text("Remove prices everywhere")
                    Text("Yahoo Finance is not asked any more")
                }
            }
            if settings.weatherPlace != nil {
                LabeledContent {
                    Button("Remove") { dispatcher.send(.tool(.weather(.forget))) }
                } label: {
                    Text("Remove the weather everywhere")
                    Text("Open-Meteo is not asked any more")
                }
            }
        } header: {
            Text("Markets and weather")
        } footer: {
            note("\(AppInfo.name) never asks macOS where you are. Prices and weather are only loaded while you can see them.")
        }
        Section {
            Toggle(isOn: value(\.showsNotices) { .tool(.notice(.turnOn($0))) }) {
                Text("Show notifications at the notch")
                Text("Calls, reminders, messages: everything macOS shows as a banner. A minute before a meeting with a link, a Join button")
            }
            if settings.showsNotices, !notices.isAllowed {
                LabeledContent("macOS must allow this under Accessibility") { Button("Open System Settings…") { dispatcher.send(.tool(.notice(.openPrivacySettings))) } }
            }
        } header: {
            Text("Notifications")
        } footer: {
            note("There is no other way in macOS to read them. \(AppInfo.name) uses the permission for nothing else, and keeps and sends nothing. The banner of macOS still shows too, and Focus counts for both.")
        }
        Section("Approvals") {
            Text("Connect Claude Code, Codex or Antigravity under Approvals in the notch. This adds one entry to the settings file of that program, and Disconnect takes it out again. Codex also wants you to trust the entry once. Questions stay on this Mac. Without an answer for two minutes, the program asks in its own window.")
                .foregroundStyle(.secondary)
        }
        Section("Calls") {
            Text("The microphone switch works for every app at once. If \(AppInfo.name) muted it, it is switched on again when \(AppInfo.name) quits. Showing or closing the tab of a call needs your permission for that browser.")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Parts

    private func slider(_ title: LocalizedStringKey, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double, text: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                // Rounded here, because the marks of a stepped slider would crowd it.
                Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 / step).rounded() * step }), in: range)
                    .frame(width: 190)
                    .accessibilityLabel(title)
                    .accessibilityValue(text)
                Text(text).monospacedDigit().foregroundStyle(.secondary).frame(width: 92, alignment: .trailing)
            }
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The list of pages. A system list would mark the page in the accent colour of macOS, which clashes with the app's own.
private struct Sidebar: View {
    let selection: SettingsSelection
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 2) {
            ForEach(SettingsPage.allCases) { page in
                let isSelected = page == selection.page
                Button { selection.page = page } label: {
                    HStack(spacing: 8) {
                        Image(systemName: page.symbol)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(page.color.color, in: .rect(cornerRadius: 5.5, style: .continuous))
                            // Keeps the black one visible on a dark window.
                            .overlay { RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
                            .accessibilityHidden(true)
                        Text(page.title).lineLimit(1).foregroundStyle(isSelected ? AnyShapeStyle(Palette.text.color) : AnyShapeStyle(.primary))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 34)
                    .background(isSelected ? Palette.signal.color : .clear, in: .rect(cornerRadius: 8, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pages")
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onMoveCommand { move($0) }
        .onAppear { isFocused = true }
    }

    private func move(_ direction: MoveCommandDirection) {
        let pages = SettingsPage.allCases
        guard let index = pages.firstIndex(of: selection.page) else { return }
        switch direction {
        case .up: selection.page = pages[max(index - 1, 0)]
        case .down: selection.page = pages[min(index + 1, pages.count - 1)]
        default: break
        }
    }
}
