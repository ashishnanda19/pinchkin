import Foundation
import Observation

/// Where the floating pill appears on screens that have no notch.
public enum PillMode: String, CaseIterable, Sendable {
    case off, mainScreen, allScreens
}

/// When the Music Stage covers the desktop.
public enum StageMode: String, CaseIterable, Sendable {
    case off, whilePlaying, always

    public func isShown(isPlaying: Bool) -> Bool { self == .always || (self == .whilePlaying && isPlaying) }

    /// The mode after a press on the panel's button. The press always has a visible effect:
    /// with paused music, "while playing" would show nothing, so the Stage then stays on.
    public func toggled(isPlaying: Bool) -> StageMode {
        isShown(isPlaying: isPlaying) ? .off : isPlaying ? .whilePlaying : .always
    }
}

/// Which screens get a Music Stage. The main display is the one with the menu bar.
public enum StageDisplays: String, CaseIterable, Sendable {
    case main, all, chosen
}

/// How long items stay on the shelf.
public enum ShelfExpiry: String, CaseIterable, Sendable {
    case hour, day, week, never

    /// nil means that items stay.
    public var seconds: TimeInterval? {
        switch self {
        case .hour: 3600
        case .day: 86_400
        case .week: 7 * 86_400
        case .never: nil
        }
    }
}

@MainActor
@Observable
public final class AppSettings {
    private enum Key {
        static let welcomeDone = "welcome.done"
        static let pillMode = "notch.pillMode"
        static let hoverDelay = "notch.hoverDelay"
        static let hidesInFullScreen = "notch.hidesInFullScreen"
        static let bendingGlass = "notch.bendingGlass"
        static let stageMode = "stage.mode"
        static let stageDisplays = "stage.displays"
        static let stageChosenDisplays = "stage.chosenDisplays"
        static let stageGlow = "stage.glow"
        static let stageShowsPoster = "stage.poster"
        static let stageShowsLyrics = "stage.lyrics"
        static let stageSavesEnergy = "stage.savesEnergy"
        static let stageHidesFromCapture = "stage.hidesFromCapture"
        static let stageOnLockScreen = "stage.onLockScreen"
        static let stageKeepsDisplayOn = "stage.keepsDisplayOn"
        static let lyricsOffset = "lyrics.offset"
        static let shelfExpiry = "shelf.expiry"
        static let catchesAirDrop = "shelf.catchesAirDrop"
        static let hidesAirDropNotice = "shelf.hidesAirDropNotice"
        static let askedForNotices = "shelf.askedForNotices"
        static let keepsCopies = "tools.keepsCopies"
        static let claudeShortcut = "tools.claudeShortcut"
        static let script = "tools.script"
        static let scriptSpeed = "tools.scriptSpeed"
        static let showsMarkets = "tools.markets"
        static let marketSymbols = "tools.marketSymbols"
        static let marketPin = "tools.marketPin"
        static let weatherPlace = "tools.weatherPlace"
        static let weatherOnNotch = "tools.weatherOnNotch"
        static let showsNotices = "tools.notices"
        static let pinnedApps = "tools.pinnedApps"
        static let transformPresets = "transform.presets"
        static let trayPlace = "tray.place"
        static let playerFloats = "player.floats"
        static let playerStays = "player.stays"
        static let playerPlace = "player.place"
        static let playerOnLockScreen = "player.onLockScreen"
    }

    public static let defaultHoverDelay: TimeInterval = 0.15
    public static let lyricsOffsetRange: ClosedRange<TimeInterval> = -2...2
    /// 1 is the light as designed.
    public static let stageGlowRange: ClosedRange<Double> = 0...1.6
    public static let hoverDelayRange: ClosedRange<TimeInterval> = 0...1

    @ObservationIgnored private let defaults: UserDefaults

    /// True once the user has seen what is sent for lyrics, and chosen.
    public private(set) var welcomeDone: Bool {
        didSet { defaults.set(welcomeDone, forKey: Key.welcomeDone) }
    }

    /// Nothing is asked from the lyrics service before the welcome has explained it, or while nobody would see the lyrics.
    public var wantsLyrics: Bool { welcomeDone && stageMode != .off && stageShowsLyrics }

    /// The Music Stage waits for this too, unless the user has already switched it on or off.
    public func finishWelcome() {
        guard !welcomeDone else { return }
        if defaults.string(forKey: Key.stageMode) == nil { stageMode = .whilePlaying }
        welcomeDone = true
    }

    public var pillMode: PillMode {
        didSet { defaults.set(pillMode.rawValue, forKey: Key.pillMode) }
    }

    /// Seconds the pointer must rest on the notch before it opens.
    public var hoverDelay: TimeInterval {
        didSet { defaults.set(hoverDelay, forKey: Key.hoverDelay) }
    }

    /// The notch and the pill leave displays on which an app is full screen.
    public var hidesInFullScreen: Bool {
        didSet { defaults.set(hidesInFullScreen, forKey: Key.hidesInFullScreen) }
    }

    /// Glass that bends what is behind the panel. Off at first, because it needs the Screen Recording permission.
    public var bendingGlass: Bool {
        didSet { defaults.set(bendingGlass, forKey: Key.bendingGlass) }
    }

    public var stageMode: StageMode {
        didSet { defaults.set(stageMode.rawValue, forKey: Key.stageMode) }
    }

    public var stageDisplays: StageDisplays {
        didSet { defaults.set(stageDisplays.rawValue, forKey: Key.stageDisplays) }
    }

    /// Identifiers of displays, for `StageDisplays.chosen`. They stay when a display is unplugged.
    public private(set) var stageChosenDisplays: Set<String> {
        didSet { defaults.set(stageChosenDisplays.sorted(), forKey: Key.stageChosenDisplays) }
    }

    /// Strength of the light along the edges.
    public var stageGlow: Double {
        didSet { defaults.set(stageGlow, forKey: Key.stageGlow) }
    }

    /// The cover with the artist and the title.
    public var stageShowsPoster: Bool {
        didSet { defaults.set(stageShowsPoster, forKey: Key.stageShowsPoster) }
    }

    /// Without them nothing is asked from the lyrics service.
    public var stageShowsLyrics: Bool {
        didSet { defaults.set(stageShowsLyrics, forKey: Key.stageShowsLyrics) }
    }

    /// Still light and calm words, as in Low Power Mode.
    public var stageSavesEnergy: Bool {
        didSet { defaults.set(stageSavesEnergy, forKey: Key.stageSavesEnergy) }
    }

    /// Screenshots, recordings and shared screens then show the wallpaper instead.
    public var stageHidesFromCapture: Bool {
        didSet { defaults.set(stageHidesFromCapture, forKey: Key.stageHidesFromCapture) }
    }

    /// Around the clock and the password field while the screen is locked.
    public var stageOnLockScreen: Bool {
        didSet { defaults.set(stageOnLockScreen, forKey: Key.stageOnLockScreen) }
    }

    /// macOS switches the display off soon after locking. This prevents it while music plays and the Mac is plugged in.
    public var stageKeepsDisplayOn: Bool {
        didSet { defaults.set(stageKeepsDisplayOn, forKey: Key.stageKeepsDisplayOn) }
    }

    /// The small player lies on the desktop.
    public var playerFloats: Bool {
        didSet { defaults.set(playerFloats, forKey: Key.playerFloats) }
    }

    /// After unlocking, the player of the lock screen comes along.
    public var playerStays: Bool {
        didSet { defaults.set(playerStays, forKey: Key.playerStays) }
    }

    public private(set) var playerOnLockScreen: Bool {
        didSet { defaults.set(playerOnLockScreen, forKey: Key.playerOnLockScreen) }
    }

    /// Only one of the two can be there.
    public var lockLook: LockLook {
        get { playerOnLockScreen ? .player : stageOnLockScreen ? .stage : .nothing }
        set { (playerOnLockScreen, stageOnLockScreen) = (newValue == .player, newValue == .stage) }
    }

    /// Top left corner of the small player, or nil where it comes by itself.
    public var playerPlace: CGPoint? {
        didSet { defaults.set(playerPlace.map { [$0.x, $0.y] }, forKey: Key.playerPlace) }
    }

    /// Files that come by AirDrop land in the tray. Off at first, because macOS asks for the Downloads folder.
    public var catchesAirDrop: Bool {
        didSet { defaults.set(catchesAirDrop, forKey: Key.catchesAirDrop) }
    }

    /// The notice of macOS that AirDrop is complete is closed, because the files are already in the tray. Needs the Accessibility permission.
    public var hidesAirDropNotice: Bool {
        didSet { defaults.set(hidesAirDropNotice, forKey: Key.hidesAirDropNotice) }
    }

    /// macOS has asked for that permission after the first files. Not again at every AirDrop.
    public var askedForNotices: Bool {
        didSet { defaults.set(askedForNotices, forKey: Key.askedForNotices) }
    }

    public var shelfExpiry: ShelfExpiry {
        didSet { defaults.set(shelfExpiry.rawValue, forKey: Key.shelfExpiry) }
    }

    /// Off until the user asks for it: it looks at everything that is copied.
    public var keepsCopies: Bool {
        didSet { defaults.set(keepsCopies, forKey: Key.keepsCopies) }
    }

    public var claudeShortcut: Bool {
        didSet { defaults.set(claudeShortcut, forKey: Key.claudeShortcut) }
    }

    /// The text of the prompter.
    public var script: String {
        didSet { defaults.set(script, forKey: Key.script) }
    }

    public static let scriptSpeedRange = 60...260
    /// Words per minute.
    public var scriptSpeed: Int {
        didSet { defaults.set(scriptSpeed, forKey: Key.scriptSpeed) }
    }

    /// Off until the user asks for prices: the service sees which ones are followed.
    public var showsMarkets: Bool {
        didSet { defaults.set(showsMarkets, forKey: Key.showsMarkets) }
    }

    /// One of each kind to start with: a share, a currency pair, a commodity, a cryptocurrency.
    public static let firstSymbols = ["AAPL", "EURUSD=X", "GC=F", "BTC-USD"]
    public var marketSymbols: [String] {
        didSet { defaults.set(marketSymbols, forKey: Key.marketSymbols) }
    }

    /// The one on the closed notch.
    public var marketPin: String? {
        didSet { defaults.set(marketPin, forKey: Key.marketPin) }
    }

    /// As the weather tool has written it. Nothing is asked from the service without it.
    public var weatherPlace: Data? {
        didSet { defaults.set(weatherPlace, forKey: Key.weatherPlace) }
    }

    public var weatherOnNotch: Bool {
        didSet { defaults.set(weatherOnNotch, forKey: Key.weatherOnNotch) }
    }

    /// Off until the user asks for it: macOS wants the Accessibility permission for it.
    public var showsNotices: Bool {
        didSet { defaults.set(showsNotices, forKey: Key.showsNotices) }
    }

    /// The user's own ways to transform files, as the module with the window writes them.
    public var transformPresets: Data? {
        didSet { defaults.set(transformPresets, forKey: Key.transformPresets) }
    }

    /// Where the user has moved the tray to: its top left corner on the screen. nil until then.
    public var trayPlace: CGPoint? {
        didSet { defaults.set(trayPlace.map { [$0.x, $0.y] }, forKey: Key.trayPlace) }
    }

    /// Bundle ids.
    public var pinnedApps: [String] {
        didSet { defaults.set(pinnedApps, forKey: Key.pinnedApps) }
    }

    /// Seconds by which lyrics come earlier. Negative values make them later.
    public var lyricsOffset: TimeInterval {
        didSet { defaults.set(lyricsOffset, forKey: Key.lyricsOffset) }
    }

    public func apply(_ change: StageChange) {
        switch change {
        case .displays(let displays): stageDisplays = displays
        case .display(let id, let isOn): if isOn { stageChosenDisplays.insert(id) } else { stageChosenDisplays.remove(id) }
        case .glow(let glow): stageGlow = min(max(glow, Self.stageGlowRange.lowerBound), Self.stageGlowRange.upperBound)
        case .poster(let isOn): stageShowsPoster = isOn
        case .lyrics(let isOn): stageShowsLyrics = isOn
        case .savesEnergy(let isOn): stageSavesEnergy = isOn
        case .hidesFromCapture(let isOn): stageHidesFromCapture = isOn
        case .onLockScreen(let isOn): stageOnLockScreen = isOn
        case .keepsDisplayOn(let isOn): stageKeepsDisplayOn = isOn
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pillMode = defaults.string(forKey: Key.pillMode).flatMap(PillMode.init) ?? .mainScreen
        let welcomeDone = defaults.bool(forKey: Key.welcomeDone)
        self.welcomeDone = welcomeDone
        stageMode = defaults.string(forKey: Key.stageMode).flatMap(StageMode.init) ?? (welcomeDone ? .whilePlaying : .off)
        playerFloats = defaults.bool(forKey: Key.playerFloats)
        playerStays = defaults.object(forKey: Key.playerStays) as? Bool ?? true
        playerOnLockScreen = defaults.bool(forKey: Key.playerOnLockScreen)
        playerPlace = (defaults.array(forKey: Key.playerPlace) as? [Double]).flatMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil }
        catchesAirDrop = defaults.bool(forKey: Key.catchesAirDrop)
        hidesAirDropNotice = defaults.object(forKey: Key.hidesAirDropNotice) as? Bool ?? true
        askedForNotices = defaults.bool(forKey: Key.askedForNotices)
        shelfExpiry = defaults.string(forKey: Key.shelfExpiry).flatMap(ShelfExpiry.init) ?? .day
        keepsCopies = defaults.bool(forKey: Key.keepsCopies)
        claudeShortcut = defaults.object(forKey: Key.claudeShortcut) as? Bool ?? true
        script = defaults.string(forKey: Key.script) ?? ""
        let speed = defaults.object(forKey: Key.scriptSpeed) as? Int ?? 140
        scriptSpeed = min(max(speed, Self.scriptSpeedRange.lowerBound), Self.scriptSpeedRange.upperBound)
        showsMarkets = defaults.bool(forKey: Key.showsMarkets)
        marketSymbols = defaults.stringArray(forKey: Key.marketSymbols) ?? Self.firstSymbols
        marketPin = defaults.string(forKey: Key.marketPin)
        weatherPlace = defaults.data(forKey: Key.weatherPlace)
        weatherOnNotch = defaults.bool(forKey: Key.weatherOnNotch)
        showsNotices = defaults.bool(forKey: Key.showsNotices)
        pinnedApps = defaults.stringArray(forKey: Key.pinnedApps) ?? []
        transformPresets = defaults.data(forKey: Key.transformPresets)
        trayPlace = (defaults.array(forKey: Key.trayPlace) as? [Double]).flatMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil }
        stageDisplays = defaults.string(forKey: Key.stageDisplays).flatMap(StageDisplays.init) ?? .main
        stageChosenDisplays = Set(defaults.stringArray(forKey: Key.stageChosenDisplays) ?? [])
        let glow = defaults.object(forKey: Key.stageGlow) as? Double ?? 1
        stageGlow = min(max(glow, Self.stageGlowRange.lowerBound), Self.stageGlowRange.upperBound)
        stageShowsPoster = defaults.object(forKey: Key.stageShowsPoster) as? Bool ?? true
        stageShowsLyrics = defaults.object(forKey: Key.stageShowsLyrics) as? Bool ?? true
        stageSavesEnergy = defaults.bool(forKey: Key.stageSavesEnergy)
        stageHidesFromCapture = defaults.bool(forKey: Key.stageHidesFromCapture)
        stageOnLockScreen = defaults.object(forKey: Key.stageOnLockScreen) as? Bool ?? true
        stageKeepsDisplayOn = defaults.bool(forKey: Key.stageKeepsDisplayOn)
        lyricsOffset = min(max(defaults.double(forKey: Key.lyricsOffset), Self.lyricsOffsetRange.lowerBound), Self.lyricsOffsetRange.upperBound)
        hidesInFullScreen = defaults.bool(forKey: Key.hidesInFullScreen)
        bendingGlass = defaults.bool(forKey: Key.bendingGlass)
        let stored = defaults.object(forKey: Key.hoverDelay) as? Double ?? Self.defaultHoverDelay
        hoverDelay = min(max(stored, Self.hoverDelayRange.lowerBound), Self.hoverDelayRange.upperBound)
    }
}
