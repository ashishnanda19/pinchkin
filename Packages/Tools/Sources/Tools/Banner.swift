import AppKit
import ApplicationServices
import Core

/// One notification of macOS, as its banner shows it.
struct Banner: Equatable, Sendable {
    struct Action: Equatable, Sendable {
        let title: String
        /// As macOS wants to have it back.
        let name: String
    }

    var app = "", title = "", text = ""
    /// Stays until someone reacts, such as a call. Other banners go away by themselves.
    var isAlert = false
    var actions: [Action] = []
    /// What macOS wants to hear to close it, as the cross on the banner does.
    var close: String?

    /// AirDrop tells that files have arrived. A question of another person or files still on their way have another title,
    /// and a banner with something to answer is never meant. The words are the ones of macOS 27.2 in English.
    var isFinishedAirDrop: Bool {
        title.caseInsensitiveCompare("AirDrop Complete") == .orderedSame && !actions.contains { ["Accept", "Decline", "Cancel"].contains($0.title) }
    }

    /// The label of a banner begins with the name of the app. `texts` are the lines in it, with the names macOS gives them.
    init?(label: String, texts: [(name: String, value: String)], actions: [String], isAlert: Bool) {
        let lines = texts.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !["date", "header"].contains($0.name) }
        func named(_ name: String) -> String? { lines.first { $0.name == name }?.value }
        let free = lines.filter { !["title", "subtitle", "body"].contains($0.name) }.map(\.value)
        let first = named("title") ?? (named("body") == nil ? free.first : nil)
        let rest = named("body") ?? (named("title") == nil ? free.dropFirst().joined(separator: "\n") : "")
        if let first, let place = label.range(of: first), place.lowerBound > label.startIndex {
            app = label[..<place.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: ", ").union(.whitespacesAndNewlines))
        } else { app = label.split(separator: ",", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "" }
        title = first ?? app
        text = [named("subtitle"), rest].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "\n")
        guard !title.isEmpty else { return nil }
        self.isAlert = isAlert
        self.actions = actions.compactMap(Self.action)
        close = actions.first { $0.hasPrefix("Name:") && $0.dropFirst(5).split(separator: "\n").first == "Close" }
    }

    /// "Name:Accept\nTarget:0x0\nSelector:(null)". The ones of every banner are left out: the notch has its own.
    static func action(_ name: String) -> Action? {
        guard name.hasPrefix("Name:"), let title = name.dropFirst(5).split(separator: "\n").first.map(String.init), !["Close", "Clear All", "Show Details", "Show", "Show More", "Show Less"].contains(title) else { return nil }
        return Action(title: title, name: name)
    }
}

/// Finds the banners in the windows of a program. Everything here is the public Accessibility interface of macOS.
enum BannerSearch {
    struct Found {
        let element: AXUIElement
        let banner: Banner
    }

    /// The names that Notification Center gives its banners, read from the program itself (macOS 27.2).
    static let banner = "AXNotificationCenterBanner", alert = "AXNotificationCenterAlert"

    static func look(in process: pid_t) -> [Found] {
        let app = AXUIElementCreateApplication(process)
        // It must never hold this app up for long.
        AXUIElementSetMessagingTimeout(app, 0.5)
        var found: [Found] = [], left = 400
        for window in elements(app, kAXWindowsAttribute) { walk(window, depth: 0, left: &left, into: &found) }
        return found
    }

    private static func walk(_ element: AXUIElement, depth: Int, left: inout Int, into found: inout [Found]) {
        guard depth < 12, left > 0 else { return }
        left -= 1
        let kind = text(element, kAXSubroleAttribute)
        if kind == banner || kind == alert {
            var texts: [(name: String, value: String)] = [], names: CFArray?
            collect(element, depth: 0, into: &texts)
            AXUIElementCopyActionNames(element, &names)
            if let read = Banner(label: text(element, kAXDescriptionAttribute), texts: texts, actions: names as? [String] ?? [], isAlert: kind == alert) { found.append(Found(element: element, banner: read)) }
            return
        }
        for child in elements(element, kAXChildrenAttribute) { walk(child, depth: depth + 1, left: &left, into: &found) }
    }

    private static func collect(_ element: AXUIElement, depth: Int, into texts: inout [(name: String, value: String)]) {
        guard depth < 6, texts.count < 12 else { return }
        for child in elements(element, kAXChildrenAttribute) {
            if text(child, kAXRoleAttribute) == kAXStaticTextRole { texts.append((text(child, kAXIdentifierAttribute), text(child, kAXValueAttribute))) } else { collect(child, depth: depth + 1, into: &texts) }
        }
    }

    #if DEBUG
    /// How the windows are built: roles, names and lengths.
    static func describe(_ process: pid_t) -> [String] {
        var lines: [String] = []
        func walk(_ element: AXUIElement, _ depth: Int) {
            guard depth < 14, lines.count < 80 else { return }
            var names: CFArray?
            AXUIElementCopyActionNames(element, &names)
            lines.append(String(repeating: " ", count: depth) + [text(element, kAXRoleAttribute), text(element, kAXSubroleAttribute), "id=\(text(element, kAXIdentifierAttribute))", "label \(text(element, kAXDescriptionAttribute).count)", "value \(text(element, kAXValueAttribute).count)",
                "\((names as? [String] ?? []).map { $0.split(separator: "\n").first.map(String.init) ?? "" })"].joined(separator: " "))
            elements(element, kAXChildrenAttribute).forEach { walk($0, depth + 1) }
        }
        elements(AXUIElementCreateApplication(process), kAXWindowsAttribute).forEach { walk($0, 0) }
        return lines
    }
    #endif

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func text(_ element: AXUIElement, _ name: String) -> String { value(element, name) as? String ?? "" }
    private static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] { value(element, name) as? [AXUIElement] ?? [] }
}

protocol BannerSource: Sendable {
    func events() async -> AsyncStream<BannerEvent>
    func stop() async
    /// nil presses the banner itself, which opens its app. Returns false if it is no longer there.
    func act(_ id: UUID, _ action: String?) async -> Bool
    /// Closes the notices of finished AirDrops as soon as they come, and keeps them to itself.
    func hideAirDrop(_ isOn: Bool) async
}

enum BannerEvent: Equatable, Sendable {
    case came(UUID, Banner)
    /// Answered, closed or timed out.
    case gone(UUID)
}

/// Watches Notification Center. It only sees what macOS shows, so Focus and the settings of every app keep their say.
actor BannerReader: BannerSource {
    private struct Known {
        let id: UUID, element: AXUIElement, banner: Banner
    }

    private var known: [Known] = []
    private var feed: AsyncStream<BannerEvent>.Continuation?
    private var watching: Task<Void, Never>?
    private var hidesAirDrop = false, bell: BannerBell?
    /// Notices of AirDrop that are on their way out, or were there before.
    private var closed: [AXUIElement] = []
    private var nap: Task<Void, Never>?
    /// Something has just come. A banner needs a moment until it can be read.
    private var hurry = ContinuousClock.now
    static let program = "com.apple.notificationcenterui"

    func events() -> AsyncStream<BannerEvent> {
        stop()
        let (events, feed) = AsyncStream.makeStream(of: BannerEvent.self)
        self.feed = feed
        watching = Task { [weak self] in await self?.watch() }
        return events
    }

    func stop() {
        watching?.cancel()
        nap?.cancel()
        feed?.finish()
        (watching, feed, known, closed, bell) = (nil, nil, [], [], nil)
    }

    func hideAirDrop(_ isOn: Bool) {
        hidesAirDrop = isOn
        bell = nil
        nap?.cancel()
    }

    /// Notification Center says that it has made something new. This comes before the banner can be seen.
    private func ring() {
        hurry = .now + .seconds(1)
        nap?.cancel()
    }

    /// Notification Center has one window that is on the screen exactly while it shows something (measured on macOS 27.2).
    /// Asking macOS for that costs 0.04 ms. Only then is it worth reading what the window says.
    private func watch() async {
        var process: NSRunningApplication?, windows: [CGWindowID] = [], listed = ContinuousClock.now, taken = listed
        // What is already there is not news.
        var isFirst = true
        while !Task.isCancelled {
            // Looking these up costs far more than asking about the window. Both stay the same for days.
            if process?.isTerminated != false || windows.isEmpty || ContinuousClock.now - listed > .seconds(60) {
                process = NSRunningApplication.runningApplications(withBundleIdentifier: Self.program).first
                (windows, listed) = (process.map { Self.windows(of: $0.processIdentifier) } ?? [], .now)
                if bell?.process != process?.processIdentifier { bell = nil }
            }
            // Only for closing at once. For everything else the looks below are early enough.
            if hidesAirDrop, bell == nil, let process { bell = BannerBell(process.processIdentifier) { [weak self] in
                guard let self else { return }
                Task { await self.ring() }
            } }
            let isHurried = ContinuousClock.now < hurry
            let isShowing = isHurried || Self.isOnScreen(windows)
            let found = process.map { isShowing ? closeAirDrop(in: BannerSearch.look(in: $0.processIdentifier), isNews: !isFirst) : [] } ?? []
            // A banner that is still being built has only some of its lines. The quick looks are for closing alone.
            if !isHurried || ContinuousClock.now - taken > .milliseconds(350) {
                take(found, isNews: !isFirst && isShowing)
                taken = .now
            }
            isFirst = false
            // Without its window, for example right after logging in, there is no hurry.
            let pause = isHurried ? Duration.milliseconds(30) : windows.isEmpty ? .seconds(3) : .milliseconds(350)
            let rest = Task { _ = try? await Task.sleep(for: pause) }
            nap = rest
            await rest.value
        }
    }

    private func take(_ found: [BannerSearch.Found], isNews: Bool) {
        let old = known
        known = found.map { one in
            old.first { CFEqual($0.element, one.element) && $0.banner.title == one.banner.title && $0.banner.text == one.banner.text } ?? Known(id: UUID(), element: one.element, banner: one.banner)
        }
        let new = known.filter { one in !old.contains { $0.id == one.id } }
        for one in old where !known.contains(where: { $0.id == one.id }) { feed?.yield(.gone(one.id)) }
        // Many at once mean that the user has opened the list of old ones.
        if isNews, new.count <= 3 { for one in new { feed?.yield(.came(one.id, one.banner)) } }
    }

    /// Returns the banners that are not about a finished AirDrop.
    private func closeAirDrop(in found: [BannerSearch.Found], isNews: Bool) -> [BannerSearch.Found] {
        guard hidesAirDrop else { return found }
        let done = found.filter(\.banner.isFinishedAirDrop), new = done.filter { one in !closed.contains { CFEqual($0, one.element) } }
        closed.removeAll { old in !done.contains { CFEqual($0.element, old) } }
        // Many at once are the list of old ones, and the first look finds what was there before.
        for one in new {
            guard isNews, new.count <= 3, let name = one.banner.close else {
                closed.append(one.element)
                continue
            }
            let answer = AXUIElementPerformAction(one.element, name as CFString)
            // Otherwise the next look tries again.
            if answer == .success { closed.append(one.element) } else { Log.tools.error("the notice of AirDrop did not close: \(answer.rawValue)") }
        }
        return found.filter { !$0.banner.isFinishedAirDrop }
    }

    func act(_ id: UUID, _ action: String?) -> Bool {
        guard let one = known.first(where: { $0.id == id }) else { return false }
        let answer = AXUIElementPerformAction(one.element, (action ?? kAXPressAction) as CFString)
        if answer != .success { Log.tools.error("a notification did not take the click: \(answer.rawValue)") }
        return answer == .success
    }

    /// Above the desktop. Its widgets lie below.
    private static func windows(of process: pid_t) -> [CGWindowID] {
        (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { $0[kCGWindowOwnerPID as String] as? pid_t == process && $0[kCGWindowLayer as String] as? Int ?? 0 > 0 }
            .compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
    }

    private static func isOnScreen(_ windows: [CGWindowID]) -> Bool {
        // The array holds the numbers themselves, not objects.
        var numbers = windows.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard !numbers.isEmpty, let array = CFArrayCreate(nil, &numbers, numbers.count, nil) else { return false }
        return (CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] ?? []).contains { $0[kCGWindowIsOnscreen as String] as? Bool == true }
    }
}

/// Rings when a program makes a new window or a new part of one. Uses nothing while nothing happens.
/// Its parts never change, and macOS lets any thread end the source.
private final class BannerBell: @unchecked Sendable {
    private final class Box: Sendable {
        let ring: @Sendable () -> Void
        init(_ ring: @escaping @Sendable () -> Void) { self.ring = ring }
    }

    let process: pid_t
    private let source: CFRunLoopSource, observer: AXObserver, box: Unmanaged<Box>

    init?(_ process: pid_t, ring: @escaping @Sendable () -> Void) {
        var made: AXObserver?
        guard AXObserverCreate(process, { _, _, _, box in box.map { Unmanaged<Box>.fromOpaque($0).takeUnretainedValue().ring() } }, &made) == .success, let made else { return nil }
        self.process = process
        box = .passRetained(Box(ring))
        let app = AXUIElementCreateApplication(process), source = AXObserverGetRunLoopSource(made)
        for name in [kAXCreatedNotification, kAXWindowCreatedNotification] { AXObserverAddNotification(made, app, name as CFString, box.toOpaque()) }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        (self.source, observer) = (source, made)
    }

    deinit {
        CFRunLoopSourceInvalidate(source)
        // A call that is under way on the main thread may still use it.
        DispatchQueue.main.async { [box] in box.release() }
    }
}
