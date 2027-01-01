import AppKit
import Core
import Observation

/// What was copied since the app was opened, newest first. It stays in memory and is gone when the app quits.
@MainActor
@Observable
public final class CopyStore {
    public enum Access: Sendable {
        case off
        /// macOS would ask at every single copy. The user has to allow it for good in System Settings.
        case asks, refused, allowed
    }

    public private(set) var items: [Copy] = []
    public private(set) var access = Access.off
    /// The one that was put back on the clipboard last, for its answer on the card.
    private(set) var used: UUID?

    @ObservationIgnored private let board: NSPasteboard
    @ObservationIgnored private let behaviour: () -> NSPasteboard.AccessBehavior
    @ObservationIgnored private let reader = CopyReader()
    @ObservationIgnored private var seen = 0
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var thanking: Task<Void, Never>?

    public convenience init() { self.init(board: .general, behaviour: { NSPasteboard.general.accessBehavior }) }

    init(board: NSPasteboard, behaviour: @escaping () -> NSPasteboard.AccessBehavior) { (self.board, self.behaviour) = (board, behaviour) }

    public func setOn(_ isOn: Bool) {
        watching?.cancel()
        watching = nil
        guard isOn else {
            access = .off
            items = []
            return
        }
        // What is there already is taken too. For a new user, reading it makes macOS ask.
        seen = board.changeCount - 1
        watching = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: .milliseconds(500), tolerance: .milliseconds(200))
            }
        }
    }

    /// Counting changes needs no permission, so the content is only read when there is something new.
    func look() async {
        let now = behaviour()
        let new: Access = now == .alwaysDeny ? .refused : now == .ask ? .asks : .allowed
        if new != access { access = new }
        let change = board.changeCount
        guard new == .allowed, change != seen else { return }
        seen = change
        let front = NSWorkspace.shared.frontmostApplication
        guard let copy = await reader.read(board.name, app: front?.bundleIdentifier, now: .now), !Task.isCancelled else { return }
        add(copy)
    }

    func add(_ copy: Copy) {
        items.removeAll { $0.content == copy.content }
        items.insert(copy, at: 0)
        if items.count > CopyRules.limit { items.removeLast(items.count - CopyRules.limit) }
    }

    func use(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        board.clearContents()
        switch item.content {
        case .text(let text): board.setString(text, forType: .string)
        case .image(let data, let type): board.setData(data, forType: .init(type))
        case .files(let urls): board.writeObjects(urls.map { $0 as NSURL })
        }
        // Our own writing is nothing new.
        seen = board.changeCount
        used = id
        thanking?.cancel()
        thanking = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
            self?.used = nil
        }
    }

    /// An answer that the user wants to paste somewhere. It is taken into the list like any other copy.
    func put(_ text: String) {
        board.clearContents()
        board.setString(text, forType: .string)
    }

    func perform(_ command: CopyCommand) {
        switch command {
        // The setting is kept by the app, which then calls `setOn`.
        case .keep: break
        case .use(let id): use(id)
        case .remove(let id): items.removeAll { $0.id == id }
        case .clear: items = []
        case .openPrivacySettings: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard").map { _ = NSWorkspace.shared.open($0) }
        }
    }

    #if DEBUG
    /// For the pictures of the probe only.
    public func pretend(texts: [String], image: CGImage?) {
        setOn(false)
        access = .allowed
        for (index, text) in texts.reversed().enumerated() { add(Copy(.text(text), at: .now.addingTimeInterval(Double(index - texts.count) * 400), app: "com.apple.Safari")) }
        if let image { add(Copy(.image(Data(), type: "public.png"), at: .now, app: "com.apple.Photos", picture: image)) }
    }
    #endif
}
