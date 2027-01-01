import AppKit
import Core
import Observation
import SwiftUI

/// The four screens that a new user sees first. The menu and the About page open them again.
final class WelcomeWindow: AppWindow {
    let model: WelcomeModel

    init(content: @escaping (WelcomeModel) -> WelcomeView) {
        let model = WelcomeModel()
        self.model = model
        super.init(title: "Welcome to \(AppInfo.name)", size: WelcomeView.size, style: []) { AnyView(content(model)) }
    }

    override func show() {
        if window == nil { model.restart() }
        super.show()
    }

    override func prepare(_ window: NSWindow, _ controller: NSHostingController<AnyView>) {
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        for button in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] { window.standardWindowButton(button)?.isHidden = true }
        // The little screen at the top reaches the edges of the window.
        controller.safeAreaRegions = []
    }
}

enum WelcomePage: Int, CaseIterable {
    case welcome, music, lyrics, finish
}

@MainActor
@Observable
final class WelcomeModel {
    private(set) var page = WelcomePage.welcome
    /// Where a new page comes in from.
    private(set) var isGoingBack = false
    /// The user has opened the real notch while the first page was showing.
    private(set) var hasOpenedNotch = false

    func restart() { (page, isGoingBack, hasOpenedNotch) = (.welcome, false, false) }

    func go(to new: WelcomePage) {
        isGoingBack = new.rawValue < page.rawValue
        page = new
    }

    func notchOpened() { if page == .welcome { hasOpenedNotch = true } }
}
