import AppKit
import Core
import DesignSystem
import Observation
import SwiftUI

final class SettingsWindow: AppWindow {
    let selection: SettingsSelection

    init(content: @escaping (SettingsSelection) -> SettingsView) {
        let selection = SettingsSelection()
        self.selection = selection
        super.init(title: "\(AppInfo.name) Settings", size: SettingsView.size, style: .miniaturizable) { AnyView(content(selection)) }
    }
}

@MainActor
@Observable
final class SettingsSelection {
    var page = SettingsPage.general
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, notch, music, stage, shelf, tools, updates, about

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General"
        case .notch: "Notch"
        case .music: "Music"
        case .stage: "Stage"
        case .shelf: "Shelf"
        case .tools: "Tools"
        case .updates: "Updates"
        case .about: "About"
        }
    }

    /// One plain colour each, like the pages of System Settings.
    var color: RGB {
        switch self {
        case .general, .about: RGB(hex: 0x7C7C82)
        case .notch: RGB(hex: 0x1C1C1F)
        case .music: RGB(hex: 0xE23A4E)
        case .stage: RGB(hex: 0x5B54C7)
        case .shelf: Palette.signal
        case .tools: RGB(hex: 0xB8623A)
        case .updates: RGB(hex: 0x2E8B57)
        }
    }

    /// Above the page, where there is room for the full name.
    var heading: LocalizedStringKey { self == .stage ? "Music Stage" : title }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .notch: "macbook"
        case .music: "music.note"
        case .stage: "music.note.tv.fill"
        case .shelf: "folder.fill"
        case .tools: "circle.grid.2x2.fill"
        case .updates: "arrow.down"
        case .about: "info"
        }
    }
}
