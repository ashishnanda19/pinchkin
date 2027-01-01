import AppKit
import Core
import NowPlaying
import Observation

/// Shows the Music Stage on the desktop: above the wallpaper, below the icons and every app.
/// It never touches the wallpaper setting, so closing the window brings back the desktop as it was.
@MainActor
public final class StageCoordinator {
    private let store: PlaybackStore
    let settings: AppSettings
    private let lyrics: (Track) -> [LyricLine]
    private let isPluggedIn: () -> Bool
    let awake = DisplayAwake()
    private let light: StageLight?
    /// One for each screen that shows the Stage, the main one first.
    private var scenes: [(window: NSWindow, view: StageView)] = []
    /// The displays that the scenes were made for.
    private var openScreens: [String] = []
    /// The desktop windows of the scenes, while their views are in windows on the lock screen.
    private var desks: [NSWindow] = []
    private var lockLayer: LockScreenLayer?
    /// Something was wrong with it. Not tried again before the next lock.
    private var isLockScreenSpoiled = false
    private var watching: Task<Void, Never>?
    private var areDisplaysAsleep = false
    var window: NSWindow? { scenes.first?.window }
    var view: StageView? { scenes.first?.view }
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
    private var content = StageView.Content()
    private var trackID: String?
    private var lines: [LyricLine] = []
    private var picking: Task<Void, Never>?
    /// Without it every return of the Stage would start in other colours and draw its words twice.
    private var memory = ColorMemory()
    private var closing: Task<Void, Never>?
    private var isStarted = false
    /// Set only by the debug probe, which photographs the window while other apps cover it.
    var ignoresCovering = false
    /// Set only by the debug probe, which cannot lock the screen. The windows then stay on the desktop.
    var pretendsLock = false { didSet { place() } }
    /// Replaced only by the debug probe, which cannot press keys on the lock screen.
    var sinceInput: () -> TimeInterval = LockTyping.sinceInput

    /// `lyrics` returns the timed lines of a track, or none.
    public init(store: PlaybackStore, settings: AppSettings, isPluggedIn: @escaping () -> Bool, lyrics: @escaping (Track) -> [LyricLine]) {
        (self.store, self.settings, self.isPluggedIn, self.lyrics) = (store, settings, isPluggedIn, lyrics)
        do { light = try StageLight() } catch {
            light = nil
            Log.stage.error("no Music Stage: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func start() {
        isStarted = true
        observe(.default, NSApplication.didChangeScreenParametersNotification) { $0.rebuild() }
        observe(.default, NSWindow.didChangeOcclusionStateNotification) { $0.updateRunning() }
        observe(.default, .NSProcessInfoPowerStateDidChange) { $0.updateRunning() }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { $0.updateRunning() }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidSleepNotification) { ($0.areDisplaysAsleep = true, $0.updateRunning()).1 }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidWakeNotification) { ($0.areDisplaysAsleep = false, $0.updateRunning()).1 }
        for name in [LockScreenLayer.locked, LockScreenLayer.unlocked] {
            observe(DistributedNotificationCenter.default(), name) {
                $0.isLockScreenSpoiled = false
                $0.place()
            }
        }
        follow()
    }

    public func stop() {
        isStarted = false
        watching?.cancel()
        lockLayer?.remove()
        lockLayer = nil
        observers.forEach { $0.0.removeObserver($0.1) }
        observers.removeAll()
        close()
    }

    private var isWanted: Bool { settings.stageMode.isShown(isPlaying: store.snapshot.isPlaying) }

    /// The song's position, moved by the user's correction.
    private var lyricsPosition: TimeInterval { store.snapshot.position(at: .now) + settings.lyricsOffset }

    private func follow() {
        guard isStarted else { return }
        withObservationTracking { update() } onChange: { [weak self] in
            // onChange runs before the new value is stored, so read it on the next turn.
            Task { @MainActor in self?.follow() }
        }
    }

    private func update() {
        let (snapshot, artwork) = (store.snapshot, store.artwork)
        // Read here so that a change of either comes back to this function.
        _ = (settings.stageKeepsDisplayOn, isPluggedIn())
        guard isWanted, let light else { return fadeOut() }
        let screens = wantedScreens
        if !scenes.isEmpty, openScreens != screens.map(\.id) { close() }
        // None of the chosen displays may be connected.
        guard !screens.isEmpty else { return }
        if scenes.isEmpty { open(on: screens, light: light) }
        for scene in scenes {
            scene.window.sharingType = settings.stageHidesFromCapture ? .none : .readOnly
            scene.view.options = .init(glow: settings.stageGlow, showsPoster: settings.stageShowsPoster, showsWords: settings.stageShowsLyrics)
        }
        fadeIn()
        if snapshot.track?.id != trackID {
            trackID = snapshot.track?.id
            content.title = snapshot.track?.title
            content.artist = snapshot.track?.artist
        }
        // Lyrics can arrive long after the track.
        let new = settings.stageShowsLyrics ? snapshot.track.map(lyrics) ?? [] : []
        if new != lines {
            lines = new
            content.words = WordTimeline.words(from: new)
        }
        if artwork !== content.artwork || artwork == nil { pickColors(from: artwork) }
        for (_, view) in scenes {
            view.show(content)
            view.sync(position: lyricsPosition, rate: snapshot.isPlaying ? snapshot.rate : 0)
        }
        place()
        updateRunning()
    }

    private func pickColors(from artwork: CGImage?) {
        content.artwork = artwork
        picking?.cancel()
        guard let artwork else {
            content.colors = .dusk
            return
        }
        let id = store.artworkID
        if let known = memory[id] {
            content.colors = known
            return
        }
        picking = Task { [weak self] in
            let colors = await StageColors.extracted(from: artwork)
            guard !Task.isCancelled, let self else { return }
            memory[id] = colors
            content.colors = colors
            scenes.forEach { $0.view.show(self.content) }
        }
    }

    private func updateRunning() {
        let isCalm = settings.stageSavesEnergy || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled
        for (window, view) in scenes {
            view.isCalm = isCalm
            view.isRunning = isWanted && !areDisplaysAsleep && store.snapshot.isPlaying && (window.occlusionState.contains(.visible) || ignoresCovering)
        }
        // Not after the display went off all the same: then the user wanted it so.
        awake.isOn = !desks.isEmpty && settings.stageKeepsDisplayOn && isPluggedIn() && isWanted && store.snapshot.isPlaying && !areDisplaysAsleep
    }

    #if DEBUG
    func updateRunningForProbe() { updateRunning() }
    var stageCount: Int { scenes.count }
    #endif

    // MARK: Window

    private var wantedScreens: [StageScreen] {
        // The first one is the screen with the menu bar.
        switch settings.stageDisplays {
        case .main: Array(StageScreen.connected.prefix(1))
        case .all: StageScreen.connected
        case .chosen: StageScreen.connected.filter { settings.stageChosenDisplays.contains($0.id) }
        }
    }

    private func open(on screens: [StageScreen], light: StageLight) {
        openScreens = screens.map(\.id)
        scenes = screens.map { scene(on: $0.screen, light: light) }
    }

    private func scene(on screen: NSScreen, light: StageLight) -> (NSWindow, StageView) {
        let window = Self.scenery(frame: screen.frame, level: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        let notch = screen.safeAreaInsets.top > 0
            ? CGSize(width: (screen.auxiliaryTopRightArea?.minX ?? 0) - (screen.auxiliaryTopLeftArea?.maxX ?? 0), height: screen.safeAreaInsets.top) : .zero
        let view = StageView(frame: CGRect(origin: .zero, size: screen.frame.size), notch: notch, light: light)
        view.position = { [weak self] in self?.lyricsPosition ?? 0 }
        view.sinceInput = { [weak self] in self?.sinceInput() ?? .infinity }
        window.contentView = view
        view.setAccessibilityElement(false)
        window.setFrame(screen.frame, display: true)
        return (window, view)
    }

    /// A window that only shows something. The song and its controls are in the notch.
    private static func scenery(frame: CGRect, level: Int) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: level)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.backgroundColor = .black
        window.alphaValue = 0
        window.setAccessibilityElement(false)
        return window
    }

    private func fadeIn() {
        closing?.cancel()
        closing = nil
        for (window, _) in scenes where !window.isVisible || window.alphaValue < 1 {
            window.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.7; window.animator().alphaValue = 1 }
        }
    }

    private func fadeOut() {
        guard !scenes.isEmpty, closing == nil else { return }
        for (window, view) in scenes {
            view.isRunning = false
            view.sync(position: lyricsPosition, rate: 0)
            NSAnimationContext.runAnimationGroup { $0.duration = 0.7; window.animator().alphaValue = 0 }
        }
        closing = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(0.8)) } catch { return }
            self?.close()
        }
    }

    private func close() {
        (closing, picking) = (nil, nil)
        for desk in desks {
            desk.orderOut(nil)
            desk.close()
        }
        desks = []
        awake.isOn = false
        for (window, view) in scenes {
            view.isRunning = false
            window.orderOut(nil)
            window.close()
        }
        (scenes, trackID, lines) = ([], nil, [])
        content = .init()
    }

    // MARK: Lock screen

    /// Moves the scenes to the lock screen, or back to the desktop. The views themselves move, so nothing is drawn twice.
    private func place() {
        let isLocked = pretendsLock || LockScreenLayer.isLocked
        guard isLocked, settings.stageOnLockScreen, !isLockScreenSpoiled, closing == nil else { return lower() }
        // It hides most of the lock screen, so it comes only with music. `watchLockScreen` takes it away after a pause.
        if store.snapshot.isPlaying { raise() }
    }

    private func raise() {
        guard desks.isEmpty, !scenes.isEmpty else { return }
        if !pretendsLock {
            if lockLayer == nil { lockLayer = LockScreenLayer() }
            guard lockLayer != nil else { return isLockScreenSpoiled = true }
        }
        for index in scenes.indices {
            let (desk, view) = scenes[index]
            let window = Self.scenery(frame: desk.frame, level: pretendsLock ? desk.level.rawValue : LockScreenLayer.windowLevel)
            window.canBecomeVisibleWithoutLogin = true
            (window.isOpaque, window.backgroundColor) = (false, .clear)
            view.isOnLockScreen = true
            window.sharingType = desk.sharingType
            move(view, to: window)
            window.orderFrontRegardless()
            lockLayer?.take(window)
            NSAnimationContext.runAnimationGroup { $0.duration = 0.4; window.animator().alphaValue = 1 }
            desks.append(desk)
            scenes[index].window = window
        }
        updateRunning()
        watching = Task { [weak self] in await self?.watchLockScreen() }
    }

    private func lower() {
        guard !desks.isEmpty else { return }
        for (index, desk) in desks.enumerated() {
            let (window, view) = scenes[index]
            view.isOnLockScreen = false
            move(view, to: desk)
            desk.alphaValue = 1
            window.orderOut(nil)
            window.close()
            scenes[index].window = desk
        }
        desks = []
        watching?.cancel()
        updateRunning()
    }

    private func move(_ view: StageView, to window: NSWindow) {
        view.isRunning = false
        window.contentView = view
        view.restart()
        view.sync(position: lyricsPosition, rate: store.snapshot.isPlaying ? store.snapshot.rate : 0)
    }

    /// A window that stays after unlocking would cover the whole desktop, and one in front of a question of macOS would hide it.
    /// So this does not rely on the notifications of macOS alone.
    private func watchLockScreen() async {
        var checks = 0, silentChecks = 0
        while !Task.isCancelled, !desks.isEmpty {
            do { try await Task.sleep(for: .seconds(0.4)) } catch { return }
            // Pausing is the way back to the whole lock screen. Not at once, because players can stop for a moment between two songs.
            silentChecks = store.snapshot.isPlaying ? 0 : silentChecks + 1
            guard silentChecks < 5 else { return lower() }
            guard !pretendsLock else { continue }
            guard LockScreenLayer.isLocked else { return lower() }
            checks += 1
            if LockScreenLayer.hidesMore(than: NSScreen.screens.count, behind: Set(scenes.map(\.window.windowNumber)), in: LockScreenLayer.windowsOnScreen()) {
                Log.stage.error("the Stage could hide something on the lock screen and was taken away")
                isLockScreenSpoiled = true
                return lower()
            }
            // Only what was done. macOS calls a window visible here even behind the opaque lock screen.
            if checks == 3 { Log.stage.notice("the Stage was put on the lock screen, running \(self.scenes.first?.view.isRunning ?? false)") }
        }
    }

    /// Also when there is no scene: a chosen display may just have been connected.
    private func rebuild() {
        if !scenes.isEmpty { close() }
        update()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor (StageCoordinator) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { act(self) } }
        }
        observers.append((center, token))
    }
}
