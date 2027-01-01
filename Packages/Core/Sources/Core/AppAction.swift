import Foundation

/// Every user action in the app, whatever triggers it.
public enum AppAction: Equatable, Sendable {
    case playback(PlaybackCommand)
    case seek(to: TimeInterval)
    /// The volume of the Mac, from 0 to 1.
    case setVolume(Double)
    case setMuted(Bool)
    case showTab(NotchTab)
    case setPillMode(PillMode)
    case setBendingGlass(Bool)
    case setHoverDelay(TimeInterval)
    case setHidesInFullScreen(Bool)
    case setStageMode(StageMode)
    case stage(StageChange)
    case setLyricsOffset(TimeInterval)
    case shelf(ShelfCommand)
    case tray(TrayCommand)
    case transform(TransformCommand)
    case calendar(CalendarCommand)
    case tool(ToolCommand)
    /// Control-Option-C opens "Ask Claude" from any app.
    case setClaudeShortcut(Bool)
    /// The small player on the desktop.
    case setPlayerFloats(Bool)
    case setPlayerStays(Bool)
    case setLockLook(LockLook)
    case setShelfExpiry(ShelfExpiry)
    /// Files that come by AirDrop land in the tray.
    case setCatchesAirDrop(Bool)
    /// Closes the notice of macOS about it.
    case setHidesAirDropNotice(Bool)
    /// Where macOS keeps which folders this app may see.
    case openFolderSettings
    case setOpensAtLogin(Bool)
    case openLoginItems
    /// Opens the panel without the pointer, for the keyboard and VoiceOver.
    case openNotch
    case openSettings
    case openWelcome
    /// The user has seen what is sent for lyrics.
    case finishWelcome
    /// Opens a music app by its bundle id.
    case openPlayer(String)
    /// Where macOS keeps whether this app may control Music and Spotify.
    case openAutomationSettings
    case update(UpdateCommand)
    case quit
}

/// The pages of the open panel.
public enum NotchTab: CaseIterable, Sendable {
    case music, today, files, tools
}

/// What lies on the bench of the tools tab.
public enum Tool: String, CaseIterable, Identifiable, Sendable {
    case weather, markets, converter, agents, system, copies, calls, prompter, claude, chatgpt, apps, limits, sound
    public var id: Self { self }

    /// For the tools that are a conversation.
    public var assistant: Assistant? {
        switch self {
        case .claude: .claude
        case .chatgpt: .chatgpt
        default: nil
        }
    }
}

public enum Assistant: String, CaseIterable, Identifiable, Sendable {
    case claude, chatgpt
    public var id: Self { self }
}

/// Never carries what was asked or answered, because actions are logged.
public enum ChatCommand: Equatable, Sendable {
    /// Sends the draft.
    case ask(Assistant)
    case stop(Assistant)
    case restart(Assistant)
    /// Puts one answer on the clipboard.
    case copy(Assistant, UUID)
    /// Opens what is missing for it to work.
    case help(Assistant)
}

/// What the tools can do. Actions are logged, so none of these carries what the user typed or copied, or an address.
public enum ToolCommand: Equatable, Sendable {
    /// nil goes back to the bench.
    case show(Tool?)
    case openActivityMonitor
    case copies(CopyCommand)
    case calls(CallCommand)
    case prompter(PrompterCommand)
    /// Starts writing down what the user says into the text of a tool, or ends it.
    case dictate(Tool)
    case endDictation
    /// Where macOS keeps which apps may listen.
    case openMicrophoneSettings
    case chat(ChatCommand)
    case market(MarketCommand)
    case weather(WeatherCommand)
    case convert(ConvertCommand)
    case apps(AppsCommand)
    case agent(AgentCommand)
    case notice(NoticeCommand)
    /// Asks the coding agents again how much of their plans is left.
    case refreshLimits
    case sound(SoundCommand)
}

/// The volume of single apps. The number is one that the list gave out, because the name of an app in the log would tell what the user does.
public enum SoundCommand: Equatable, Sendable {
    /// 0 to 1. At 1 the app is left alone.
    case set(Int, Double)
    /// Silent, or back to what it was.
    case mute(Int)
    /// Everything back to 100%.
    case reset
    case openPrivacySettings
}

/// Notifications that show themselves at the notch. Never carries what they say.
public enum NoticeCommand: Equatable, Sendable {
    case turnOn(Bool)
    /// Opens the app it comes from.
    case open(UUID)
    /// One of its buttons, by place.
    case press(UUID, Int)
    case dismiss(UUID)
    /// Where macOS keeps whether this app may read them.
    case openPrivacySettings
}

/// Numbers are places in the list, because a symbol in the log would tell what the user follows.
public enum MarketCommand: Equatable, Sendable {
    /// Nothing is asked from the service before this.
    case turnOn(Bool)
    /// From the results of the search.
    case add(Int)
    case remove(Int)
    /// Shows one on the closed notch. nil takes it away.
    case pin(Int?)
    /// The same without choosing one: the first of the list. The open notch shows prices either way.
    case onNotch(Bool)
    /// Apple's Stocks app.
    case open
}

public enum WeatherCommand: Equatable, Sendable {
    /// From the results of the search.
    case choose(Int)
    case change
    /// Nothing is asked from the service any more.
    case forget
    case onNotch(Bool)
    /// Apple's Weather app.
    case open
    case openSource
}

public enum ConvertFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case png, jpg, tiff, heic, mp4
    public var id: Self { self }
    public var title: String { rawValue.uppercased() }
    public static let pictures: [Self] = [.png, .jpg, .tiff, .heic]
}

public enum ConvertCommand: Equatable, Sendable {
    /// Items of the shelf.
    case start([UUID], ConvertFormat)
    case cancel(UUID)
    /// Lets the user pick files, which then lie on the shelf.
    case pick
}

/// Numbers are places in the list of pinned apps, or for `pin` in the list of all apps.
public enum AppsCommand: Equatable, Sendable {
    case open(Int), pin(Int), unpin(Int)
}

/// The programs that write code and ask before they do something.
public enum CodingAgent: String, CaseIterable, Identifiable, Sendable {
    case claude, codex, antigravity
    public var id: Self { self }
}

public enum AgentAnswer: Equatable, Sendable {
    case allow, deny
    /// The program asks in its own window.
    case askThere
}

public enum AgentCommand: Equatable, Sendable {
    case answer(UUID, AgentAnswer)
    case connect(CodingAgent), disconnect(CodingAgent)
    /// Opens Codex in Terminal, where the user has to trust the connection.
    case openCodex
}

public enum CopyCommand: Equatable, Sendable {
    case keep(Bool)
    /// Puts it on the clipboard again.
    case use(UUID)
    case remove(UUID), clear, openPrivacySettings
}

public enum CallCommand: Equatable, Sendable {
    case mute(Bool)
    /// The next meeting of the calendar that has a link.
    case join
    /// Brings the app with the call to the front, in a browser also its tab.
    case show
    /// Closes the browser tab with the call.
    case leave
    case connectCalendar
}

public enum PrompterCommand: Equatable, Sendable {
    case play, pause, restart, line(Int), speed(Int)
}

/// How the Music Stage looks and where it shows.
/// What shows on the lock screen while music plays.
public enum LockLook: String, CaseIterable, Sendable {
    /// The Music Stage fills it.
    case stage
    /// A small player. Everything else stays as macOS draws it.
    case player
    case nothing
}

public enum StageChange: Equatable, Sendable {
    case displays(StageDisplays)
    /// Adds or removes one display from the chosen ones.
    case display(String, isOn: Bool)
    case glow(Double), poster(Bool), lyrics(Bool), savesEnergy(Bool), hidesFromCapture(Bool), onLockScreen(Bool), keepsDisplayOn(Bool)
}

/// What the calendar tab can do. `show` counts days from today.
public enum CalendarCommand: Equatable, Sendable {
    case connect, show(day: Int), open, openSettings
}

/// `check` shows the page with the result. `install` ends the app and opens the new version.
public enum UpdateCommand: Equatable, Sendable {
    case check, install
}

/// What can be done with items on the shelf. Drops are not here: their content can only be read during the drop itself.
public enum ShelfCommand: Equatable, Sendable {
    case open([UUID]), preview([UUID]), reveal([UUID]), airDrop([UUID]), remove([UUID])
    /// Puts the files on the clipboard, as the Finder does.
    case copy([UUID])
    /// The apps of macOS that can take them.
    case share([UUID])
    case openWith([UUID], app: URL)
    /// Copies them. The originals stay.
    case saveToDownloads([UUID])
    /// These three change the files of the user, and can be taken back.
    case move([UUID], ShelfPlace), rename(UUID), trash([UUID])
    case undo
    case readText(UUID), scanCode(UUID)
    /// What was found in a picture.
    case useFinding(FindingUse)
    /// A new folder on the shelf with copies of them.
    case newFolder([UUID])
}

public enum ShelfPlace: CaseIterable, Equatable, Sendable { case desktop, documents, downloads, choose }

public enum FindingUse: Equatable, Sendable { case open, copy, keep, dismiss }

/// The small window on the desktop that carries items of the shelf along.
public enum TrayCommand: Equatable, Sendable {
    case show([UUID]), remove(UUID), expand(Bool), close
}

/// The single route from a user action to the code that performs it.
@MainActor
public final class ActionDispatcher {
    private let perform: (AppAction) -> Void

    public init(perform: @escaping (AppAction) -> Void) {
        self.perform = perform
    }

    public func send(_ action: AppAction) {
        Log.app.debug("action: \(String(describing: action), privacy: .public)")
        perform(action)
    }
}
