import AppKit
import ApplicationServices
import Core
import Observation
import Today

/// Something that shows itself below the closed notch.
public struct Notice: Identifiable, Equatable, Sendable {
    public let id: UUID
    /// The name of the app it comes from, and its bundle id if the app is on this Mac.
    var app: String
    var bundleID: String?
    var title: String
    var text = ""
    /// Stays until someone reacts, such as a call.
    var isAlert = false
    var actions: [String] = []
}

/// Brings the notifications of macOS, and meetings that are about to begin, to the notch. They are kept only while they
/// show, and never written anywhere.
@MainActor
@Observable
public final class NoticeStore {
    /// The last one is on top.
    private(set) var all: [Notice] = []
    public var current: Notice? { all.last }
    /// macOS lets an app read the notifications of others only with the Accessibility permission.
    public private(set) var isAllowed: Bool

    /// Longer than macOS shows a banner, in case its end is not noticed.
    static let limit = Duration.seconds(9)
    /// How long a meeting shows before it begins, and after.
    static let ahead: TimeInterval = 60
    static let meetingLimit = Duration.seconds(40)

    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored private let source: any BannerSource
    @ObservationIgnored private let day: any DaySource
    @ObservationIgnored private let access: @MainActor (_ asks: Bool) -> Bool
    @ObservationIgnored private let openApp: @MainActor (String) -> Void
    @ObservationIgnored private let openLink: @MainActor (URL) -> Void
    @ObservationIgnored private var banners: [UUID: Banner] = [:]
    @ObservationIgnored private var links: [UUID: URL] = [:]
    @ObservationIgnored private var ending: [UUID: Task<Void, Never>] = [:]
    /// Ended while the pointer was on them.
    @ObservationIgnored private var ended: Set<UUID> = []
    @ObservationIgnored private var isHeld = false
    @ObservationIgnored private var hidesAirDrop = false
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private var meetings: Task<Void, Never>?
    @ObservationIgnored private var announced: Set<String> = []
    @ObservationIgnored private var names: [String: String] = [:]

    public convenience init(settings: AppSettings, day: any DaySource) {
        self.init(settings: settings, day: day, source: BannerReader(), access: Self.macAccess, openApp: { AppLink.open($0) }, openLink: { NSWorkspace.shared.open($0) })
    }

    init(settings: AppSettings, day: any DaySource, source: any BannerSource, access: @escaping @MainActor (Bool) -> Bool, openApp: @escaping @MainActor (String) -> Void, openLink: @escaping @MainActor (URL) -> Void) {
        (self.settings, self.day, self.source, self.access, self.openApp, self.openLink) = (settings, day, source, access, openApp, openLink)
        isAllowed = access(false)
    }

    /// With `asks`, macOS shows its question once and lists the app in System Settings.
    private static func macAccess(_ asks: Bool) -> Bool {
        // The name of `kAXTrustedCheckOptionPrompt`, which Swift does not let through as a global variable.
        asks ? AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) : AXIsProcessTrusted()
    }

    /// For as long as the tray catches what AirDrop brings. Works without showing notifications at the notch.
    public func hideAirDrop(_ isOn: Bool) {
        guard isOn != hidesAirDrop else { return }
        hidesAirDrop = isOn
        Task { [source] in await source.hideAirDrop(isOn) }
        start()
    }

    /// macOS shows its question once, and lists the app in System Settings.
    public func ask() { isAllowed = access(true) }

    func start() {
        if settings.showsNotices { followMeetings() } else { clear() }
        if settings.showsNotices || hidesAirDrop { read() } else { stop() }
    }

    private func read() {
        guard reading == nil else { return }
        reading = Task { [weak self, source, last] in
            // Switched off and on again at once: the end of the old one must not end the new one.
            await last?.value
            // The user may allow it at any time, and macOS tells nobody.
            while self?.look() == false { do { try await Task.sleep(for: .seconds(2)) } catch { return } }
            for await event in await source.events() {
                switch event {
                case .came(let id, let banner): if self?.settings.showsNotices == true { self?.take(id, banner) }
                case .gone(let id): self?.end(id)
                }
            }
            await source.stop()
        }
    }

    private func followMeetings() {
        guard meetings == nil else { return }
        meetings = Task { [weak self] in
            while !Task.isCancelled {
                await self?.lookForMeeting(at: .now)
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    func stop() {
        reading?.cancel()
        (last, reading) = (reading ?? last, nil)
        clear()
    }

    private func clear() {
        meetings?.cancel()
        meetings = nil
        ending.values.forEach { $0.cancel() }
        (all, banners, links, ending, ended) = ([], [:], [:], [:], [])
    }

    private func look() -> Bool {
        let allowed = access(false)
        if allowed != isAllowed { isAllowed = allowed }
        return allowed
    }

    // MARK: What comes

    private func take(_ id: UUID, _ banner: Banner) {
        let bundleID = bundleID(of: banner.app)
        banners[id] = banner
        show(Notice(id: id, app: banner.app, bundleID: bundleID, title: banner.title, text: banner.text, isAlert: banner.isAlert, actions: banner.actions.prefix(3).map(\.title)), for: banner.isAlert ? nil : Self.limit)
        guard bundleID == nil, !banner.app.isEmpty else { return }
        // An app that does not run, for example a website or the phone. The notice does not wait for its icon.
        Task {
            if names.isEmpty { for app in await LauncherStore.look(in: LauncherStore.folders) { names[app.name.lowercased()] = app.id } }
            if let found = self.bundleID(of: banner.app), let place = all.firstIndex(where: { $0.id == id }) { all[place].bundleID = found }
        }
    }

    /// Only meetings with a link, and only if the calendar is already allowed.
    func lookForMeeting(at now: Date) async {
        guard day.access() == .allowed else { return }
        let events = await day.events(in: DateInterval(start: now, duration: Self.ahead))
        // Started long ago, or already announced.
        for event in events where !event.isAllDay && abs(event.start.timeIntervalSince(now)) <= Self.ahead && !announced.contains(event.id) {
            guard let link = event.link else { continue }
            announced.insert(event.id)
            let id = UUID()
            links[id] = link
            show(Notice(id: id, app: "Calendar", bundleID: "com.apple.iCal", title: event.title, text: event.start > now ? "Starts in a minute" : "Starts now", actions: ["Join"]), for: Self.meetingLimit)
        }
    }

    private func show(_ notice: Notice, for time: Duration?) {
        all.append(notice)
        guard let time else { return }
        ending[notice.id] = Task { [weak self] in
            do { try await Task.sleep(for: time) } catch { return }
            self?.end(notice.id)
        }
    }

    /// What someone is pointing at stays.
    private func end(_ id: UUID) {
        if isHeld, current?.id == id { ended.insert(id) } else { remove(id) }
    }

    private func remove(_ id: UUID) {
        ending.removeValue(forKey: id)?.cancel()
        ended.remove(id)
        (banners[id], links[id]) = (nil, nil)
        all.removeAll { $0.id == id }
    }

    /// The pointer is on the notice.
    func hold(_ isHeld: Bool) {
        guard isHeld != self.isHeld else { return }
        self.isHeld = isHeld
        if !isHeld { ended.forEach(remove) }
    }

    /// By the name that macOS shows. First among what runs, then among the apps found so far.
    private func bundleID(of name: String) -> String? {
        NSWorkspace.shared.runningApplications.first { $0.localizedName?.localizedCaseInsensitiveCompare(name) == .orderedSame && $0.activationPolicy != .prohibited }?.bundleIdentifier ?? names[name.lowercased()]
    }

    // MARK: What the user does

    func perform(_ command: NoticeCommand) {
        switch command {
        case .turnOn(let isOn):
            settings.showsNotices = isOn
            if isOn { ask() }
            start()
        case .openPrivacySettings: AppLink.open(page: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        case .dismiss(let id): remove(id)
        case .open(let id): act(id, nil)
        case .press(let id, let place): act(id, place)
        }
    }

    private func act(_ id: UUID, _ place: Int?) {
        guard let notice = all.first(where: { $0.id == id }) else { return }
        let banner = banners[id], link = place == nil ? nil : links[id]
        remove(id)
        if let link { return openLink(link) }
        let action = place.flatMap { place in banner.flatMap { $0.actions.indices.contains(place) ? $0.actions[place].name : nil } }
        Task { [source, openApp] in
            // The banner of macOS may be gone by now. Its app can still be opened.
            if banner != nil, await source.act(id, action) { return }
            if let app = notice.bundleID { openApp(app) }
        }
    }
}
