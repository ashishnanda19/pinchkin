import AppKit
import Core
import NotchKit
import NowPlaying
import Observation
import Stage
import SwiftUI

/// The window of the small player. While the Mac is locked it lies on the lock screen, above the login and below the clock;
/// when the Mac is unlocked it glides to its place on the desktop.
@MainActor
final class MiniPlayer {
    private let store: PlaybackStore
    private let settings: AppSettings
    private let send: (AppAction) -> Void
    private var desk: PlayerPanel?
    private var lock: PlayerPanel?
    private var lockLayer: LockScreenLayer?
    private var watching: Task<Void, Never>?
    private var leaving: Task<Void, Never>?
    /// Something of macOS would have been hidden. Not tried again before the next lock.
    private var isSpoiled = false
    private var tokens: [any NSObjectProtocol] = []
    private var isStarted = false
    #if DEBUG
    /// The probe cannot lock the screen. The window then lies where it would be, on the desktop.
    var pretendsLock = false { didSet { refresh() } }
    var window: NSWindow? { lock ?? desk }
    #endif

    init(store: PlaybackStore, settings: AppSettings, send: @escaping (AppAction) -> Void) { (self.store, self.settings, self.send) = (store, settings, send) }

    func start() {
        isStarted = true
        for name in [LockScreenLayer.locked, LockScreenLayer.unlocked] {
            tokens.append(DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isSpoiled = false
                    self?.refresh()
                }
            })
        }
        follow()
    }

    func stop() {
        isStarted = false
        tokens.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        tokens = []
        endLock()
        lockLayer?.remove()
        lockLayer = nil
        desk?.orderOut(nil)
        desk = nil
    }

    private func follow() {
        guard isStarted else { return }
        withObservationTracking {
            _ = (store.snapshot.track?.id, store.snapshot.isPlaying, settings.playerFloats, settings.lockLook)
        } onChange: { [weak self] in Task { @MainActor in
            self?.refresh()
            self?.follow()
        } }
        refresh()
    }

    private var isLocked: Bool {
        #if DEBUG
        if pretendsLock { return true }
        #endif
        return LockScreenLayer.isLocked
    }

    private func refresh() {
        guard isStarted else { return }
        let hasSong = store.snapshot.track != nil
        if isLocked {
            // It comes with music, and stays when it is paused, so that it can be played again.
            if settings.lockLook == .player, hasSong, !isSpoiled, lock != nil || store.snapshot.isPlaying { beginLock() } else { endLock() }
            return
        }
        let from = lock?.frame
        // It comes along, and is then an ordinary small player that the user can close.
        if from != nil, settings.playerStays, !settings.playerFloats { settings.playerFloats = true }
        endLock()
        if settings.playerFloats, hasSong { show(from: from) } else { hide() }
    }

    // MARK: Desktop

    private func show(from start: CGRect?) {
        leaving?.cancel()
        leaving = nil
        guard desk == nil else {
            desk?.face.isHere = true
            return
        }
        let end = CGRect(origin: place, size: PlayerPanel.size)
        let panel = PlayerPanel(frame: start ?? end, level: .floating, store: store, settings: settings, send: send)
        desk = panel
        // Coming from the lock screen it is the same player, so it does not appear again.
        if start != nil { panel.face.isHere = true }
        panel.orderFrontRegardless()
        panel.face.isHere = true
        guard let start, start != end, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.setFrame(end, display: true)
            return panel.follow { [settings] in settings.playerPlace = $0 }
        }
        NSAnimationContext.runAnimationGroup { move in
            (move.duration, move.timingFunction) = (0.85, CAMediaTimingFunction(controlPoints: 0.3, 0.9, 0.25, 1))
            panel.animator().setFrame(end, display: true)
        } completionHandler: { [weak panel, settings] in MainActor.assumeIsolated { panel?.follow { settings.playerPlace = $0 } } }
    }

    private func hide() {
        guard let desk, leaving == nil else { return }
        desk.face.isHere = false
        leaving = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            self?.desk?.orderOut(nil)
            self?.desk = nil
            self?.leaving = nil
        }
    }

    /// Bottom left corner of the window: where the user has put the card, if that is still on a screen, and otherwise below the notch,
    /// so low that the open music tab does not cover it. It is opened from there.
    private var place: CGPoint {
        let margin = PlayerPanel.margin, card = PlayerCard.size
        if let last = settings.playerPlace, NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -40, dy: -4).contains(CGRect(x: last.x, y: last.y - card.height, width: card.width, height: card.height)) }) {
            return CGPoint(x: last.x - margin, y: last.y + margin - PlayerPanel.size.height)
        }
        let screen = NSScreen.screens.first?.frame ?? .zero
        return CGPoint(x: screen.midX - PlayerPanel.size.width / 2, y: screen.maxY - 190 + margin - PlayerPanel.size.height)
    }

    // MARK: Lock screen

    /// The login of macOS ends 192 points above the bottom edge (measured, see `LockPlaces`), and a card over it or the clock is not wanted.
    static func lockFrame(on screen: CGRect) -> CGRect {
        CGRect(x: screen.midX - PlayerPanel.size.width / 2, y: screen.minY + 192 + 32 - PlayerPanel.margin, width: PlayerPanel.size.width, height: PlayerPanel.size.height)
    }

    private func beginLock() {
        guard lock == nil, let screen = NSScreen.screens.first else { return }
        var isPretended = false
        #if DEBUG
        isPretended = pretendsLock
        #endif
        if !isPretended {
            if lockLayer == nil { lockLayer = LockScreenLayer() }
            guard lockLayer != nil else { return isSpoiled = true }
        }
        let panel = PlayerPanel(frame: Self.lockFrame(on: screen.frame), level: isPretended ? .floating : NSWindow.Level(rawValue: LockScreenLayer.windowLevel), store: store, settings: settings, send: send)
        panel.canBecomeVisibleWithoutLogin = true
        panel.face.isLocked = true
        panel.orderFrontRegardless()
        if !isPretended { lockLayer?.take(panel) }
        panel.face.isHere = true
        lock = panel
        desk?.alphaValue = 0
        watching = Task { [weak self] in await self?.watchLockScreen() }
    }

    private func endLock() {
        watching?.cancel()
        watching = nil
        lock?.orderOut(nil)
        lock = nil
        desk?.alphaValue = 1
    }

    /// The notifications of macOS alone are not enough: a window of this level would stay in front of everything.
    private func watchLockScreen() async {
        while !Task.isCancelled, let lock {
            do { try await Task.sleep(for: .seconds(0.4)) } catch { return }
            guard isLocked else { return refresh() }
            #if DEBUG
            if pretendsLock { continue }
            #endif
            if LockScreenLayer.isInTheWay(lock) {
                Log.stage.error("the small player could hide something on the lock screen and was taken away")
                isSpoiled = true
                return endLock()
            }
        }
    }
}

/// Floats above other windows and never takes the keyboard. The edge around the card is for its shadow and for the movement.
private final class PlayerPanel: NSPanel {
    static let margin: CGFloat = 26
    static let size = CGSize(width: PlayerCard.size.width + 2 * margin, height: PlayerCard.size.height + 2 * margin)
    let face = PlayerFace()
    private var moves: (any NSObjectProtocol)?
    private var onMove: (CGPoint) -> Void = { _ in }

    init(frame: CGRect, level: NSWindow.Level, store: PlaybackStore, settings: AppSettings, send: @escaping (AppAction) -> Void) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        (backgroundColor, isOpaque, hasShadow) = (.clear, false, true)
        (hidesOnDeactivate, isReleasedWhenClosed, animationBehavior) = (false, false, .none)
        title = "Small player"
        let host = PlayerHost(rootView: AnyView(PlayerCard(store: store, settings: settings, face: face, send: send).padding(Self.margin)))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: frame.size)
        contentView = host
    }

    isolated deinit { if let moves { NotificationCenter.default.removeObserver(moves) } }

    /// From now on it is the user who moves it. Tells the top left corner of the card.
    func follow(_ act: @escaping (CGPoint) -> Void) {
        guard moves == nil else { return }
        onMove = act
        moves = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { self.onMove(CGPoint(x: self.frame.minX + Self.margin, y: self.frame.maxY - Self.margin)) } }
        }
    }

    override var canBecomeKey: Bool { false }
}

private final class PlayerHost: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
