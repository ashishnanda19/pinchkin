import AppKit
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
import Transforms
import Updates

struct NotchStageApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(store: delegate.store, settings: delegate.settings, lyrics: delegate.lyrics, neighbour: delegate.notch.neighbour, dispatcher: delegate.dispatcher)
        } label: {
            Image(nsImage: BrandMark.menuBarImage).accessibilityLabel(AppInfo.name)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = AppDelegate.savedSettings()
    let store = PlaybackStore(provider: AppDelegate.provider())
    private var sleepObservers: [any NSObjectProtocol] = []
    private(set) lazy var dispatcher: ActionDispatcher = ActionDispatcher { [weak self, store, settings, shelf, shelfActions] action in
        switch action {
        case .playback(let command): store.send(command)
        case .seek(let seconds): store.seek(to: seconds)
        case .setVolume(let level): self?.volume.set(level)
        case .setMuted(let isMuted): self?.volume.mute(isMuted)
        case .showTab(let tab): self?.notch.show(tab)
        case .setPillMode(let mode): settings.pillMode = mode
        case .setHoverDelay(let seconds): settings.hoverDelay = min(max(seconds, AppSettings.hoverDelayRange.lowerBound), AppSettings.hoverDelayRange.upperBound)
        case .setStageMode(let mode): settings.stageMode = mode
        case .stage(let change):
            settings.apply(change)
            // Starts with the main display, so choosing does not first empty every screen.
            if change == .displays(.chosen), settings.stageChosenDisplays.isEmpty, let main = StageScreen.connected.first { settings.apply(.display(main.id, isOn: true)) }
        case .setLyricsOffset(let seconds): settings.lyricsOffset = seconds
        case .calendar(let command): self?.calendar.perform(command)
        case .tool(let command): self?.tools.perform(command)
        case .setClaudeShortcut(let isOn):
            settings.claudeShortcut = isOn
            self?.followShortcut()
        case .shelf(let command): shelfActions.perform(command)
        case .tray(let command): self?.trayWindow.perform(command)
        case .transform(let command):
            // The window comes down where the panel is.
            if case .open = command { self?.notch.closeForApp() }
            self?.transform.perform(command)
        case .setPlayerFloats(let isOn): settings.playerFloats = isOn
        case .setPlayerStays(let isOn): settings.playerStays = isOn
        case .setLockLook(let look): settings.lockLook = look
        case .setShelfExpiry(let expiry):
            settings.shelfExpiry = expiry
            shelf.applyExpiry()
        case .setCatchesAirDrop(let isOn):
            settings.catchesAirDrop = isOn
            self?.followArrivals()
        case .setHidesAirDropNotice(let isOn):
            settings.hidesAirDropNotice = isOn
            if isOn { self?.tools.notices.ask() }
        case .openFolderSettings: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders").map { _ = NSWorkspace.shared.open($0) }
        case .setHidesInFullScreen(let isOn): settings.hidesInFullScreen = isOn
        case .setBendingGlass(let isOn):
            settings.bendingGlass = isOn
            if isOn, !ScreenAccess.isGranted { ScreenAccess.request() }
        case .setOpensAtLogin(let isOn): self?.login.set(isOn)
        case .openLoginItems: self?.login.openSystemSettings()
        case .openNotch: self?.notch.openForKeyboard()
        case .openSettings:
            self?.notch.lookForNeighbour()
            self?.settingsWindow.show()
        case .openWelcome: self?.welcomeWindow.show()
        case .finishWelcome: settings.finishWelcome()
        case .openPlayer(let id):
            // The player should be seen, not the panel in front of it.
            self?.notch.closeForApp()
            Self.openApp(id)
        case .openAutomationSettings: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation").map { _ = NSWorkspace.shared.open($0) }
        case .update(.check):
            self?.showUpdates()
            self?.updates.check()
        case .update(.install): self?.updates.install()
        case .quit: NSApp.terminate(nil)
        }
    }
    let lyrics = LyricsStore(provider: LRCLIBProvider(
        userAgent: "\(AppInfo.name)/\(AppInfo.version) (\(AppInfo.website.absoluteString))", cacheFolder: URL.cachesDirectory.appending(path: "\(AppInfo.logSubsystem)/lyrics")))
    // A Mac without a battery is always plugged in.
    private(set) lazy var stage = StageCoordinator(store: store, settings: settings, isPluggedIn: { [battery] in battery.state?.isPluggedIn ?? true }) { [lyrics] track in
        #if DEBUG
        // The sample tracks of the probes have invented lyrics.
        let samples = SampleLyrics.lines(for: track)
        if !samples.isEmpty { return samples }
        #endif
        return lyrics.lines(for: track)
    }
    private(set) lazy var notch: NotchCoordinator = NotchCoordinator(store: store, volume: volume, settings: settings, calendar: calendar, battery: battery, tools: tools, shelf: shelf, shelfActions: shelfActions, dispatcher: dispatcher)
    private lazy var login = LoginItem()
    fileprivate let updates = UpdateStore { NSApp.terminate(nil) }
    fileprivate lazy var settingsWindow: SettingsWindow = SettingsWindow { [unowned self] in
        SettingsView(selection: $0, settings: settings, notices: tools.notices, store: store, lyrics: lyrics, calendar: calendar, login: login, neighbour: notch.neighbour, arrivals: arrivals, updates: updates, dispatcher: dispatcher)
    }
    fileprivate lazy var welcomeWindow: WelcomeWindow = WelcomeWindow { [unowned self] in
        WelcomeView(model: $0, settings: settings, store: store, login: login, hasNotch: { [notch] in notch.hasHardwareNotch }, dispatcher: dispatcher,
                    close: { [weak self] in self?.welcomeWindow.close() })
    }
    private let calendar = CalendarStore(source: AppDelegate.daySource())
    private let battery = BatteryStore()
    private let volume = VolumeStore(source: AppDelegate.volumeSource())
    lazy var tools: ToolBox = Self.toolBox(settings, tray: tray)
    private var claudeKey: HotKey?
    fileprivate(set) lazy var shelfActions = ShelfActions(shelf: shelf)
    private(set) lazy var trayWindow = TrayWindow(store: TrayStore(shelf: shelf), settings: settings) { [weak self] in self?.dispatcher.send($0) }
    fileprivate(set) lazy var miniPlayer = MiniPlayer(store: store, settings: settings) { [weak self] in self?.dispatcher.send($0) }
    private(set) lazy var arrivals: ArrivalWatcher = {
        let note: ([URL]) -> Void = { [weak self] in self?.arrived($0) }
        #if DEBUG
        if let folder = Self.probeFolder { return ArrivalWatcher(folder: folder.appending(path: "arrivals"), onArrival: note) }
        #endif
        return ArrivalWatcher(onArrival: note)
    }()
    let arrivalLight = ArrivalLight()
    private(set) lazy var transform = TransformWindow(store: TransformStore(tray: tray, settings: settings, onWorking: { [weak self] in self?.shelf.working = $0 }, onMessage: { [weak self] in self?.shelf.show($0) }))
    private(set) lazy var shelf: ShelfStore = {
        #if DEBUG
        // The probes must not touch the user's shelf.
        if let folder = Self.probeFolder { return ShelfStore(support: folder, cache: folder, expiry: { [settings] in settings.shelfExpiry }) }
        #endif
        return ShelfStore(support: .applicationSupportDirectory.appending(path: AppInfo.logSubsystem), cache: .cachesDirectory.appending(path: AppInfo.logSubsystem),
                          expiry: { [settings] in settings.shelfExpiry })
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        #endif
        notch.start()
        stage.start()
        miniPlayer.start()
        store.start()
        shelf.start()
        battery.start()
        volume.start()
        tools.start()
        followShortcut()
        followArrivals()
        followAirDropNotice()
        shelfActions.onSent = { [weak self] in self?.sent($0) }
        followSleep()
        followLyrics()
        notch.onOpen = { [weak self] in self?.welcomeWindow.model.notchOpened() }
        if !settings.welcomeDone { welcomeWindow.show() }
        if case .updated = updates.state { showUpdates() }
        #if DEBUG
        runProbeIfAsked(frontmostAtLaunch: frontmost)
        #endif
    }

    private func followShortcut() {
        claudeKey = settings.claudeShortcut ? HotKey { [weak self] in self?.notch.open(.claude) } : nil
    }

    private func followArrivals() {
        arrivals.setOn(settings.catchesAirDrop)
        shelf.offersArrivals = !settings.catchesAirDrop
        if settings.catchesAirDrop { arrivalLight.prepare() }
    }

    /// Without the Downloads folder no tray comes, and then the notice of macOS is all the user has.
    private func followAirDropNotice() {
        withObservationTracking { tools.notices.hideAirDrop(settings.catchesAirDrop && settings.hidesAirDropNotice && arrivals.isAllowed) } onChange: { [weak self] in
            Task { @MainActor in self?.followAirDropNotice() }
        }
    }

    /// AirDrop has sent files from the shelf. They leave from the notch.
    private func sent(_ files: [URL]) {
        Task {
            var pictures: [CGImage] = []
            for file in files.prefix(3) { if let picture = await ArrivalLight.picture(of: file) { pictures.append(picture) } }
            guard let frame = NSScreen.screens.first?.frame else { return }
            arrivalLight.send(pictures, from: CGPoint(x: frame.midX, y: frame.maxY - 20), bends: settings.bendingGlass)
        }
    }

    /// Files have come by AirDrop. They stay in the Downloads folder; the shelf and the tray only point to them.
    private func arrived(_ files: [URL]) {
        shelf.add(files: files) { [weak self] ids in
            guard !ids.isEmpty else { return }
            if let self, settings.hidesAirDropNotice, !tools.notices.isAllowed, !settings.askedForNotices {
                settings.askedForNotices = true
                tools.notices.ask()
            }
            Task {
                var pictures: [CGImage] = []
                for file in files.prefix(3) { if let picture = await ArrivalLight.picture(of: file) { pictures.append(picture) } }
                guard let self else { return }
                self.arrivalLight.play(pictures, to: self.trayWindow.landing, bends: self.settings.bendingGlass) { [weak self] in self?.dispatcher.send(.tray(.show(ids))) }
            }
        }
    }

    /// The shelf, as the converter sees it.
    private var tray: Tray {
        Tray(files: { [weak self] in self?.shelf.files.map { TrayFile(id: $0.id, name: $0.name, url: $0.url, picture: $0.picture, isOriginal: self?.shelf.isOwn($0.id) == false) } ?? [] },
             add: { [weak self] in await self?.shelf.add(finished: $0) ?? false }, rename: { [weak self] in await self?.shelf.rename($0) ?? [] }, pick: { [weak self] in self?.pickFiles(then: $0) })
    }

    private func pickFiles(then: @escaping ([UUID]) -> Void) {
        let panel = NSOpenPanel()
        let isTransforming = transform.isOpen
        (panel.allowedContentTypes, panel.allowsMultipleSelection) = (isTransforming ? [.item] : [.image, .movie], true)
        panel.message = isTransforming ? "Files to add" : "Pictures and videos to convert"
        NSApp.activate()
        panel.begin { [weak self] answer in
            guard let self, answer == .OK else { return }
            shelf.add(files: panel.urls, whenHere: then)
            if !isTransforming { notch.openForKeyboard() }
        }
    }

    private static func toolBox(_ settings: AppSettings, tray: Tray) -> ToolBox {
        #if DEBUG
        // Nothing of the user may get into the pictures of the probes.
        if ProcessInfo.processInfo.environment["NOTCH_PROBE_LOG"] != nil { return .sample(settings: settings, day: daySource(), tray: tray, realChats: ProcessInfo.processInfo.environment["NOTCH_PROBE_MODE"] == "chat") }
        #endif
        return ToolBox(settings: settings, system: SystemStore(source: MacSystem()), copies: CopyStore(), calls: CallStore(source: MacCalls(), day: daySource()), prompter: PrompterStore(settings: settings), chats: Assistant.allCases.map { ChatStore($0) },
                       weather: WeatherStore(settings: settings), markets: MarketStore(settings: settings), converter: ConvertStore(tray: tray), apps: LauncherStore(settings: settings), agents: AgentStore(), notices: NoticeStore(settings: settings, day: daySource()), limits: LimitStore(), sound: SoundStore(), voice: Dictation())
    }

    private func showUpdates() {
        settingsWindow.selection.page = .updates
        settingsWindow.show()
    }

    private static func savedSettings() -> AppSettings {
        #if DEBUG
        // The probes press buttons that change settings, so they get their own, empty at every start.
        let name = "\(AppInfo.logSubsystem).probe"
        let environment = ProcessInfo.processInfo.environment
        if environment["NOTCH_PROBE_LOG"] != nil, let defaults = UserDefaults(suiteName: name) {
            defaults.removePersistentDomain(forName: name)
            let settings = AppSettings(defaults: defaults)
            if environment["NOTCH_PROBE_MODE"]?.hasPrefix("welcome") != true { settings.finishWelcome() }
            return settings
        }
        #endif
        return AppSettings()
    }

    private static func daySource() -> any DaySource {
        #if DEBUG
        // The probes take pictures, so they never see the user's calendar.
        let environment = ProcessInfo.processInfo.environment
        if environment["NOTCH_PROBE_LOG"] != nil { return environment["NOTCH_PROBE_MODE"] == "first" ? EmptyDay() : SampleDay() }
        #endif
        return SystemCalendar()
    }

    private static func volumeSource() -> any VolumeSource {
        #if DEBUG
        if ProcessInfo.processInfo.environment["NOTCH_PROBE_LOG"] != nil { return SampleVolume() }
        #endif
        return MacVolume()
    }

    private static func provider() -> any NowPlayingProvider {
        let missing = URL(filePath: "/missing")
        #if DEBUG
        // The probes need tracks that are always the same. Only the `music` probe looks at the real player.
        let environment = ProcessInfo.processInfo.environment
        let mode = environment["NOTCH_PROBE_MODE"]
        // This one has no adapter, like a macOS version on which detection fails.
        if mode == "welcome-broken" { return LivePlayerProvider(files: AdapterFiles(script: missing, framework: missing, testClient: missing)) }
        if mode?.hasPrefix("film") == true, let player = filmPlayer { return player }
        if environment["NOTCH_PROBE_LOG"] != nil, mode?.hasPrefix("music") != true { return ["welcome-empty", "first"].contains(mode) ? MockNowPlayingProvider(items: []) : MockNowPlayingProvider() }
        #endif
        return LivePlayerProvider(files: AdapterFiles(bundle: .main) ?? AdapterFiles(script: missing, framework: missing, testClient: missing))
    }

    private static func openApp(_ id: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            if let error { Log.app.error("could not open a player: \((error as NSError).code)") }
        }
    }

    /// Lyrics are only asked for while the Stage can show them.
    private func followLyrics() {
        withObservationTracking {
            let track = settings.wantsLyrics ? store.snapshot.track : nil
            lyrics.follow(track.flatMap { $0.sourceBundleID == "mock" ? nil : $0 })
        } onChange: { [weak self] in Task { @MainActor in self?.followLyrics() } }
    }

    /// The adapter process does not run while the Mac sleeps.
    private func followSleep() {
        let center = NSWorkspace.shared.notificationCenter
        sleepObservers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [store] _ in Task { await store.pause() } },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [store] _ in Task { @MainActor in store.resume() } },
        ]
    }

    func applicationWillTerminate(_ notification: Notification) {
        notch.stop()
        stage.stop()
        miniPlayer.stop()
        arrivals.setOn(false)
        arrivalLight.close()
        battery.stop()
        volume.stop()
        tools.stop()
    }
}

#if DEBUG
extension AppDelegate {
    /// A new folder for every probe run, or nil in normal use.
    fileprivate static let probeFolder: URL? = ProcessInfo.processInfo.environment["NOTCH_PROBE_LOG"].map { _ in
        FileManager.default.temporaryDirectory.appending(path: "notch-probe-\(UUID().uuidString)")
    }

    private static var probeGround: ProbeGround?
    private static var filmed: NSWindow?

    /// `scripts/probe.sh` sets these variables.
    fileprivate func runProbeIfAsked(frontmostAtLaunch: pid_t?) {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["NOTCH_PROBE_LOG"] else { return }
        // The user may be at the Mac meanwhile. Their pointer must not press or light up anything here.
        // The probes hand their own events straight to the window, which this does not see.
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .mouseMoved, .mouseEntered, .mouseExited]) { _ in nil }
        // For pictures that may be shown to others.
        if environment["NOTCH_PROBE_GROUND"] != nil { Self.probeGround = ProbeGround() }
        Self.filmed = Self.filmGround()
        let log = URL(filePath: path)
        let write: (String) -> Void = { line in
            guard let handle = try? FileHandle(forWritingTo: log) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data((line + "\n").utf8))
        }
        Task {
            switch environment["NOTCH_PROBE_MODE"] {
            case "looks": await notch.runLooksProbe(write: write, next: { store.send(.next) })
            case "shelf":
                guard let folder = Self.probeFolder else { return }
                await notch.runShelfProbe(write: write, folder: folder.appending(path: "user files"))
                try? FileManager.default.removeItem(at: folder)
            case "stage":
                await stage.runProbe(write: write, next: { store.send(.next) }, togglePlayback: { store.send(.togglePlayPause) }, seek: { store.seek(to: $0) })
            case "lock-stage": await stage.runLockLookProbe(write: write)
            case "music-stage":
                let start = ContinuousClock.now
                while lyrics.state == .idle || lyrics.state == .loading, ContinuousClock.now - start < .seconds(20) { try? await Task.sleep(for: .milliseconds(20)) }
                let lines = store.snapshot.track.map(lyrics.lines) ?? []
                write("INFO lyrics \(lyrics.state) after \(String(format: "%.2f", (ContinuousClock.now - start) / .seconds(1))) s: \(lines.count) lines, \(lines.filter { !$0.words.isEmpty }.count) with word times; \(store.snapshot.isPlaying ? "playing" : "paused") at \(String(format: "%.1f", store.snapshot.position(at: .now))) s")
                await stage.runLiveProbe(write: write)
            case "files":
                guard let folder = Self.probeFolder else { return }
                await runFilesProbe(write: write, folder: folder.appending(path: "user files"))
                try? FileManager.default.removeItem(at: folder)
                write("DONE")
            case "arrival":
                guard let folder = Self.probeFolder else { return }
                await runArrivalProbe(write: write, folder: folder.appending(path: "arrivals"))
                try? FileManager.default.removeItem(at: folder)
                write("DONE")
            case let scene? where scene.hasPrefix("film-"):
                guard let folder = Self.probeFolder else { return }
                await runFilm(scene, write: write, folder: folder.appending(path: "arrivals"))
                try? FileManager.default.removeItem(at: folder)
                write("DONE")
            case "player":
                await runPlayerProbe(write: write)
                write("DONE")
            case "tools": await notch.runToolsProbe(write: write)
            case "first": await notch.runFirstProbe(write: write)
            case "real-notices": await ToolBox.probeRealBanner(write: write)
            case "notices": await notch.runNoticeProbe(write: write)
            case "widgets": await notch.runToolsProbe(write: write, isNew: true)
            case "chat": await notch.runToolsProbe(write: write, realChats: true)
            case "update": await runUpdateProbe(write: write)
            case "spaces": await notch.runSpacesProbe(write: write)
            case "settings": await runSettingsProbe(write: write)
            case "access":
                guard let folder = Self.probeFolder else { return }
                await notch.runAccessProbe(write: write, isPlaying: { store.snapshot.isPlaying }, addFiles: { addProbeFiles(in: folder.appending(path: "user files")) })
                await readWindows(write: write)
                try? FileManager.default.removeItem(at: folder)
                write("DONE")
            case "welcome": await runWelcomeProbe(write: write, front: frontmostAtLaunch)
            case "welcome-empty", "welcome-broken": await runWelcomeMusicProbe(write: write)
            case "music": await runMusicProbe(write: write, controls: false)
            case "music-controls": await runMusicProbe(write: write, controls: true)
            case "smooth": await notch.runSmoothProbe(write: write)
            case "music-drift": await runDriftProbe(write: write)
            case "motion": await notch.runMotionProbe(write: write)
            case "cost": await notch.runCostProbe(write: write, togglePlayback: { store.send(.togglePlayPause) })
            default:
                await notch.runProbe(write: write, isPlaying: { [store] in store.snapshot.isPlaying },
                                     position: { [store] in store.snapshot.position(at: .now) },
                                     frontmostAtLaunch: frontmostAtLaunch)
            }
        }
    }

    /// Opens every page of the settings and changes some of them. `probe.sh` photographs the window.
    private func runSettingsProbe(write: @escaping (String) -> Void) async {
        func check(_ name: String, _ ok: Bool) { write("\(ok ? "PASS" : "FAIL") \(name)") }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        await pause(1)
        let front = NSWorkspace.shared.frontmostApplication
        dispatcher.send(.openSettings)
        await pause(0.8)
        guard let window = settingsWindow.window else { return write("FAIL no settings window") }
        write("WINDOW \(window.windowNumber)")
        check("the window opens in front", window.isVisible && window.occlusionState.contains(.visible))
        // Without a click by the user, macOS may let the app in use keep the keyboard. A click in the menu gives us the right to it.
        let hasKeyboard = window.isKeyWindow && NSApp.isActive
        write("INFO it has the keyboard: \(hasKeyboard)")
        for page in SettingsPage.allCases {
            settingsWindow.selection.page = page
            await pause(0.6)
            write("SHOT \(page.rawValue)")
            await pause(0.6)
        }
        let sample = Release(version: "9.0", build: 9, file: "", size: 3_400_000, sha256: "", minimumSystem: "27.0", notes: "A first new thing\nA second one")
        for (name, state) in [("available", UpdateStore.State.available(sample)), ("downloading", .downloading(sample, 0.4)), ("failed", .failed(.notReplaceable)), ("updated", .updated(from: "0.1"))] {
            settingsWindow.selection.page = .updates
            updates.pretend(state)
            await pause(0.5)
            write("SHOT updates \(name)")
            await pause(0.5)
        }
        updates.pretend(.idle)
        window.appearance = NSAppearance(named: .aqua)
        dispatcher.send(.stage(.displays(.chosen)))
        check("choosing displays starts with the main one", settings.stageChosenDisplays.count == 1)
        for page in [SettingsPage.general, .notch, .stage] {
            settingsWindow.selection.page = page
            // Would be replaced by what is really there after 4 seconds.
            if page == .notch { notch.neighbour.pretend("Another App") }
            await pause(0.6)
            write("SHOT light \(page.rawValue)")
            await pause(0.6)
        }
        window.appearance = nil
        notch.neighbour.pretend(nil)
        for action in [AppAction.stage(.poster(false)), .stage(.glow(0.3)), .setStageMode(.always)] { dispatcher.send(action) }
        await pause(1.6)
        write("SHOT stage changed")
        check("changes reach the settings", !settings.stageShowsPoster && settings.stageGlow == 0.3 && settings.stageMode == .always)
        await pause(0.7)
        check("the notch stays usable", notch.isPanelVisible)
        dispatcher.send(.setStageMode(.off))
        guard let close = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13) else { return write("FAIL no key event") }
        _ = window.performKeyEquivalent(with: close)
        await pause(1)
        check("Command-W closes it", settingsWindow.window == nil && !window.isVisible)
        let now = NSWorkspace.shared.frontmostApplication
        check("the app from before is in front again", front != nil && now?.processIdentifier == front?.processIdentifier && !NSApp.isActive)
        write("INFO in front \(now?.localizedName ?? "none"), before \(front?.localizedName ?? "none")")
        write("DONE")
    }

    /// Finds and installs an update for real. `scripts/test-update.sh` looks at what comes after.
    private func runUpdateProbe(write: @escaping (String) -> Void) async {
        dispatcher.send(.update(.check))
        while updates.isBusy { try? await Task.sleep(for: .milliseconds(20)) }
        guard case .available(let release) = updates.state else { return write("FAIL no update: \(updates.state)") }
        write("PASS version \(release.version) is offered to \(AppInfo.version)")
        dispatcher.send(.update(.install))
        while updates.isBusy { try? await Task.sleep(for: .milliseconds(20)) }
        write("FAIL still running: \(updates.state)")
    }

    private func addProbeFiles(in folder: URL) {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        var urls = [URL(string: "https://example.com/read-later")!]
        try? FileManager.default.createDirectory(at: folder.appending(path: "Invoices"), withIntermediateDirectories: true)
        try? Data("Notes".utf8).write(to: folder.appending(path: "Meeting notes.txt"))
        urls += ["Meeting notes.txt", "Invoices"].map { folder.appending(path: $0) }
        pasteboard.writeObjects(urls.map { $0 as NSURL })
        _ = shelf.take(from: pasteboard)
    }

    /// Every page of the settings and the welcome, as VoiceOver would read them.
    private func readWindows(write: @escaping (String) -> Void) async {
        func read(_ name: String, _ window: NSWindow?) {
            let elements = AccessibilityAudit.elements(ofWindow: window?.title ?? ""), unnamed = AccessibilityAudit.unnamed(in: elements)
            for element in elements { write("READ \(name): \(element.line)") }
            write("\(unnamed.isEmpty && !elements.isEmpty ? "PASS" : "FAIL") \(name): every control has a name")
        }
        dispatcher.send(.openSettings)
        for page in SettingsPage.allCases {
            settingsWindow.selection.page = page
            try? await Task.sleep(for: .seconds(0.7))
            read("settings \(page)", settingsWindow.window)
        }
        settingsWindow.close()
        dispatcher.send(.openWelcome)
        for page in WelcomePage.allCases {
            welcomeWindow.model.go(to: page)
            try? await Task.sleep(for: .seconds(0.8))
            read("welcome \(page)", welcomeWindow.window)
        }
        welcomeWindow.close()
    }

    private func press(_ characters: String, _ code: UInt16, in window: NSWindow) {
        guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }
        _ = window.performKeyEquivalent(with: key)
    }

    /// Goes through the first start of a new user with the Return key.
    private func runWelcomeProbe(write: @escaping (String) -> Void, front: pid_t?) async {
        func check(_ name: String, _ ok: Bool) { write("\(ok ? "PASS" : "FAIL") \(name)") }
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func shot(_ name: String, after seconds: Double) async {
            await pause(seconds)
            write("SHOT \(name)")
            await pause(0.5)
        }
        await pause(0.3)
        guard let window = welcomeWindow.window else { return write("FAIL no welcome window") }
        write("WINDOW \(window.windowNumber)")
        check("the welcome opens by itself", window.isVisible && welcomeWindow.model.page == .welcome)
        write("INFO it has the keyboard: \(window.isKeyWindow && NSApp.isActive)")
        await shot("logo", after: 0.9)
        await shot("music", after: 2.6)
        await shot("today", after: 2.1)
        await shot("files", after: 2.1)
        check("nothing counts as tried yet", !welcomeWindow.model.hasOpenedNotch)
        await notch.holdForProbe(open: true)
        check("opening the real notch is noticed", welcomeWindow.model.hasOpenedNotch)
        await notch.holdForProbe(open: false)
        await shot("tried", after: 0.2)
        press("\r", 36, in: window)
        await shot("found", after: 0.8)
        check("Return goes to the music page", welcomeWindow.model.page == .music)
        press("\r", 36, in: window)
        await shot("lyrics", after: 1.4)
        check("Return goes to the lyrics page", welcomeWindow.model.page == .lyrics)
        check("no lyrics are asked for and the Stage waits until the choice", !settings.wantsLyrics && settings.stageMode == .off && lyrics.state == .idle)
        dispatcher.send(.stage(.lyrics(false)))
        await shot("lyrics off", after: 0.6)
        dispatcher.send(.stage(.lyrics(true)))
        press("\r", 36, in: window)
        await shot("finish", after: 1)
        check("after the choice lyrics and the Stage are on", welcomeWindow.model.page == .finish && settings.welcomeDone && settings.wantsLyrics && settings.stageMode == .whilePlaying)
        dispatcher.send(.setStageMode(.off))
        await shot("finish without stage", after: 0.8)
        window.appearance = NSAppearance(named: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? .darkAqua : .aqua)
        await shot("other appearance", after: 0.6)
        // The user may have switched apps during the probe, so what counts is the app in front just before closing.
        func name(_ id: pid_t?) -> String { id.flatMap(NSRunningApplication.init(processIdentifier:))?.localizedName ?? "none" }
        let last = NSWorkspace.shared.frontmostApplication?.processIdentifier, expected = last == ProcessInfo.processInfo.processIdentifier ? front : last
        press("\r", 36, in: window)
        await pause(0.8)
        check("Return on the last page closes it", welcomeWindow.window == nil && !window.isVisible)
        let now = NSWorkspace.shared.frontmostApplication?.processIdentifier
        write("INFO in front at launch \(name(front)), before closing \(name(last)), now \(name(now))")
        check("the app from before is in front again", now == expected && !NSApp.isActive)
        dispatcher.send(.openWelcome)
        await pause(0.4)
        check("it can be opened again and starts at the first page", welcomeWindow.window?.isVisible == true && welcomeWindow.model.page == .welcome && !welcomeWindow.model.hasOpenedNotch)
        check("opening it again changes no setting", settings.welcomeDone && settings.stageMode == .off)
        welcomeWindow.close()
        write("DONE")
    }

    /// The music page without music, or without a working detection.
    private func runWelcomeMusicProbe(write: @escaping (String) -> Void) async {
        try? await Task.sleep(for: .seconds(0.5))
        guard let window = welcomeWindow.window else { return write("FAIL no welcome window") }
        write("WINDOW \(window.windowNumber)")
        press("\r", 36, in: window)
        try? await Task.sleep(for: .seconds(1.5))
        write("INFO detection working: \(store.isDetectionWorking), players: \(InstalledPlayer.all.map(\.name))")
        write("SHOT music")
        try? await Task.sleep(for: .seconds(0.6))
        press("\r", 36, in: window)
        try? await Task.sleep(for: .seconds(0.3))
        write("\(welcomeWindow.model.page == .lyrics ? "PASS" : "FAIL") the page can be skipped")
        welcomeWindow.close()
        write("\(!settings.welcomeDone && !settings.wantsLyrics ? "PASS" : "FAIL") closed too early, it is not finished and lyrics stay off")
        write("DONE")
    }

    /// Looks at the real Music app. With `controls` it also plays, pauses, skips and seeks, then puts the state back.
    /// Writes our position once a second for up to four minutes, inside one song. `scripts/drift.sh` asks Music itself meanwhile.
    /// Music that was paused is paused again at its old place.
    private func runDriftProbe(write: @escaping (String) -> Void) async {
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        await pause(3)
        let first = store.snapshot, place = first.position(at: .now)
        guard first.canControl, let track = first.track, let duration = track.duration else { return write("FAIL no song that can be controlled") }
        if !first.isPlaying {
            store.seek(to: 0)
            await pause(1)
            store.send(.play)
            await pause(3)
        }
        let start = store.snapshot.position(at: .now), seconds = min(240, duration - start - 5)
        guard store.snapshot.isPlaying, seconds > 30 else { return write("FAIL no song with time left") }
        write("INFO \(Int(seconds)) s of a song of \(Int(duration)) s, \(first.isPlaying ? "already playing" : "was paused")")
        for _ in 0..<Int(seconds) {
            guard store.snapshot.track?.id == track.id, store.snapshot.isPlaying else { write("INFO stopped early: the song changed or was paused"); break }
            let now = Date.now
            write("POS \(now.timeIntervalSince1970) \(store.snapshot.position(at: now)) \(store.snapshot.measuredAt.timeIntervalSince1970)")
            await pause(1)
        }
        if !first.isPlaying, store.snapshot.track?.id == track.id {
            store.send(.pause)
            await pause(1)
            store.seek(to: place)
            await pause(1)
        }
        write("DONE")
    }

    private func runMusicProbe(write: @escaping (String) -> Void, controls: Bool) async {
        func wait(_ seconds: Double = 5, until done: () -> Bool) async -> Double? {
            let start = ContinuousClock.now
            while !done() {
                if ContinuousClock.now - start > .seconds(seconds) { return nil }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return (ContinuousClock.now - start) / .seconds(1)
        }
        func report(_ name: String, limit: Double, _ time: Double?) {
            write("\(time.map { $0 < limit } == true ? "PASS" : "FAIL") \(name): \(time.map { String(format: "%.3f s", $0) } ?? "never")")
        }
        func position() -> Double { store.snapshot.position(at: .now) }
        report("first track after launch", limit: 1, await wait { store.snapshot.track != nil })
        report("its artwork", limit: 2, await wait { store.artwork != nil })
        let first = store.snapshot
        write("INFO \(first.isPlaying ? "playing" : "paused") at \(String(format: "%.1f", position())) s of \(first.track?.duration ?? 0) s, controls \(first.canControl ? "on" : "off"), detection \(store.isDetectionWorking ? "working" : "failed")")
        guard controls, first.canControl, first.track?.duration ?? 0 > 60 else { return write("DONE") }
        let place = position()
        // Every state that the panel shows, to explain a wrong position afterwards.
        let begin = Date.now
        let log = Task {
            var last = PlaybackSnapshot.empty
            while !Task.isCancelled {
                let new = store.snapshot
                if new != last {
                    write("STATE \(String(format: "%6.3f", Date.now.timeIntervalSince(begin))) \(new.track?.title ?? "none") \(new.isPlaying ? "playing" : "paused") rate \(new.rate) "
                        + "from \(String(format: "%.3f", new.elapsed)) set \(String(format: "%.3f", new.measuredAt.timeIntervalSince(begin))), now \(String(format: "%.3f", position()))")
                    last = new
                }
                try? await Task.sleep(for: .milliseconds(4))
            }
        }
        defer { log.cancel() }

        store.send(.play)
        report("play", limit: 1, await wait { store.snapshot.isPlaying })
        store.seek(to: 30)
        try? await Task.sleep(for: .seconds(2))
        // Music needs a moment for the jump, so our position is compared with the one it reports when it stops.
        var shown = position()
        store.send(.pause)
        report("pause", limit: 1, await wait { shown = store.snapshot.isPlaying ? position() : shown; return !store.snapshot.isPlaying })
        try? await Task.sleep(for: .seconds(0.6))
        write("\(abs(position() - shown) < 0.5 && position() > 30.5 ? "PASS" : "FAIL") jump to 30 s and drift: we showed \(String(format: "%.2f", shown)) s, Music stopped at \(String(format: "%.2f", position())) s")
        store.send(.play)
        _ = await wait { store.snapshot.isPlaying }
        store.send(.next)
        report("next track", limit: 1, await wait { store.snapshot.track?.id != first.track?.id })
        let old = store.artwork
        write("INFO new artwork after \(await wait(4) { store.artwork !== old && store.artwork != nil }.map { String(format: "%.3f s", $0) } ?? "more than 4 s, or the same cover")")
        // The first press can go to the start of the song instead of the one before.
        store.send(.previous)
        if await wait(1.5, until: { store.snapshot.track?.id == first.track?.id }) == nil {
            store.send(.previous)
            report("back to the first track", limit: 1, await wait { store.snapshot.track?.id == first.track?.id })
        } else { write("PASS back to the first track") }
        store.seek(to: place)
        try? await Task.sleep(for: .seconds(0.5))
        if !first.isPlaying { store.send(.pause); _ = await wait { !store.snapshot.isPlaying } }
        try? await Task.sleep(for: .seconds(1))
        write("INFO left \(store.snapshot.isPlaying ? "playing" : "paused") at \(String(format: "%.1f", position())) s")
        write("DONE")
    }
}
#endif
