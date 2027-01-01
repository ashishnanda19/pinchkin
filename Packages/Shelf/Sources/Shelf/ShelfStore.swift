import AppKit
import Core
import Observation
import UniformTypeIdentifiers

/// Counts the pieces of one drop until all have arrived.
@MainActor
private final class Arrival {
    private var waiting = 1
    private var ids: [UUID] = []
    private let whenHere: ([UUID]) -> Void

    init(_ whenHere: @escaping ([UUID]) -> Void) { self.whenHere = whenHere }

    func expect(_ count: Int) { waiting += count }
    func add(_ id: UUID?) { if let id { ids.append(id) } }

    func finish() {
        waiting -= 1
        if waiting == 0, !ids.isEmpty { whenHere(ids) }
    }
}

/// The items on the shelf, newest first.
@MainActor
@Observable
public final class ShelfStore {
    private(set) var items: [ShelfItem] = []
    /// Where each item is now. An item without a place is missing.
    private(set) var places: [UUID: URL] = [:]
    private(set) var thumbnails: [UUID: CGImage] = [:]
    /// False until every item has been looked up once, so nothing is shown as missing too early.
    private(set) var hasLooked = false
    private(set) var selection: Set<UUID> = []
    /// A short message, for example when not everything fitted.
    private(set) var notice: String?
    /// How often AirDrop was given something. The orb answers each time.
    private(set) var launches = 0

    /// Drops that are still arriving. Mail may first have to download an attachment.
    private var arriving: Set<UUID> = []

    /// True when nothing is here, on its way, or to be said.
    public var isEmpty: Bool { items.isEmpty && notice == nil && arriving.isEmpty }
    var isFull: Bool { items.count >= ShelfRules.limit }

    @ObservationIgnored private let disk: ShelfDisk
    @ObservationIgnored private let expiry: () -> ShelfExpiry
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var expiring: Task<Void, Never>?
    @ObservationIgnored private var noticing: Task<Void, Never>?
    @ObservationIgnored private var lastClicked: UUID?
    @ObservationIgnored private let promiseQueue = OperationQueue()

    static let thumbnailSide: CGFloat = 52

    /// `support` keeps the list, `cache` keeps dropped text and images and all thumbnails.
    public init(support: URL, cache: URL, expiry: @escaping () -> ShelfExpiry, now: @escaping () -> Date = { .now }) {
        disk = ShelfDisk(list: support.appending(path: "shelf.json"), folder: cache.appending(path: "shelf"))
        (self.expiry, self.now) = (expiry, now)
    }

    /// Reads the shelf from disk. Safe to call again.
    @discardableResult
    public func start() -> Task<Void, Never> {
        if let loading { return loading }
        let task = Task { [weak self, disk] in
            let stored = await disk.load()
            guard let self else { return }
            items = Array(stored.prefix(ShelfRules.limit))
            applyExpiry()
            await look()
        }
        loading = task
        return task
    }

    /// Looks up every item again, because files can be moved or deleted at any time.
    public func refresh() {
        applyExpiry()
        Task { await look() }
    }

    func look() async {
        for item in items {
            let place = await disk.place(of: item)
            guard let index = items.firstIndex(where: { $0.id == item.id }) else { continue }
            if places[item.id] != place.url { places[item.id] = place.url }
            if let updated = place.updated {
                items[index] = updated
                save()
            }
            if thumbnails[item.id] == nil, !item.isLink, let image = await disk.thumbnail(of: item.id, url: nil, side: Self.thumbnailSide) { thumbnails[item.id] = image }
        }
        if !hasLooked { hasLooked = true }
    }

    func isMissing(_ item: ShelfItem) -> Bool { hasLooked && places[item.id] == nil }

    /// Apps and other packages are folders too, but have a picture of their own.
    func isFolder(_ item: ShelfItem) -> Bool {
        guard !item.isLink, let place = places[item.id], place.hasDirectoryPath else { return false }
        return UTType(filenameExtension: place.pathExtension)?.conforms(to: .package) != true
    }

    // MARK: Adding

    /// What the panel should register for.
    public static var acceptedTypes: [NSPasteboard.PasteboardType] { ShelfDrop.types }
    public var canTake: Bool { !isFull }
    /// Items dragged out of the shelf must not be added to it again.
    public static func isOwn(_ drag: any NSDraggingInfo) -> Bool { drag.draggingSource is ShelfHandleView }

    /// False when the drag carries nothing that can be kept.
    public func take(from pasteboard: NSPasteboard) -> Bool { take(ShelfDrop.pieces(on: pasteboard)) != nil }

    /// Keeps the row open until `id` has arrived, but not forever.
    private func expect(_ id: UUID) {
        arriving.insert(id)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            self?.arriving.remove(id)
        }
    }

    /// Takes what a drag carries. Must be called during the drop: macOS gives out promised files only then.
    /// `whenHere` gets the new items once all of them have arrived.
    @discardableResult
    func take(_ pieces: [ShelfDrop.Piece], whenHere: @escaping ([UUID]) -> Void = { _ in }) -> Task<Void, Never>? {
        guard !pieces.isEmpty else { return nil }
        let arrival = Arrival(whenHere)
        let incoming = disk.incoming.appending(path: UUID().uuidString)
        for case .promise(let receiver) in pieces {
            do { try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true) } catch {
                show("The shelf's folder cannot be written")
                continue
            }
            let promise = UUID()
            expect(promise)
            receiver.receivePromisedFiles(atDestination: incoming, options: [:], operationQueue: promiseQueue) { [weak self] url, error in
                let failed = error != nil
                Task { @MainActor in
                    guard let self else { return }
                    if failed { self.show("A file could not be received") } else { arrival.add(await self.add { try await $0.item(adopting: url, now: $1) }) }
                    self.arriving.remove(promise)
                    arrival.finish()
                }
            }
            // One answer comes for each file, and the names are known only now.
            arrival.expect(max(receiver.fileNames.count, 1))
        }
        let drop = UUID()
        expect(drop)
        return Task {
            defer {
                arriving.remove(drop)
                arrival.finish()
            }
            // The first piece ends up in front.
            for piece in pieces.reversed() {
                switch piece {
                case .promise: break
                case .file(let url): arrival.add(await add { try await $0.item(forFile: url, now: $1) })
                case .link(let url):
                    let name = (url.host() ?? "") + (url.path() == "/" ? "" : url.path())
                    arrival.add(await add { ShelfItem(content: .link(url), name: name, addedAt: $1) })
                case .text(let text):
                    let name = ShelfRules.fileName(from: text, extension: "txt", fallback: "Text")
                    arrival.add(await add { try await $0.item(saving: Data(text.utf8), name: name, now: $1) })
                case .image(let data, let type):
                    arrival.add(await add { try await $0.item(saving: data, name: "Image." + (type.preferredFilenameExtension ?? "png"), now: $1) })
                }
            }
        }
    }

    private func add(_ make: @Sendable (ShelfDisk, Date) async throws -> ShelfItem) async -> UUID? {
        await loading?.value
        guard !isFull else { return refuse("The shelf is full (\(ShelfRules.limit) items)") }
        var item: ShelfItem
        do { item = try await make(disk, now()) } catch {
            Log.shelf.error("an item could not be added: \((error as NSError).code)")
            return refuse("This could not be added")
        }
        guard let url = await disk.place(of: item).url else { return refuse("This could not be added") }
        if !item.isLink { (item.bytes, item.pixels) = await disk.facts(of: url) }
        // The same file or link again moves to the front instead of appearing twice.
        for old in items where places[old.id] == url { discard(old) }
        guard !isFull else {
            await disk.forget(item)
            return refuse("The shelf is full (\(ShelfRules.limit) items)")
        }
        places[item.id] = url
        items.insert(item, at: 0)
        save()
        schedule()
        guard !item.isLink else { return item.id }
        if let image = await disk.thumbnail(of: item.id, url: url, side: Self.thumbnailSide), items.contains(where: { $0.id == item.id }) { thumbnails[item.id] = image }
        return item.id
    }

    /// Takes over a finished file from a temporary folder. False if there is no room.
    public func add(finished url: URL) async -> Bool {
        let folder = disk.incoming.appending(path: UUID().uuidString), place = folder.appending(path: url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: place)
        } catch {
            Log.shelf.error("a finished file could not be moved: \((error as NSError).code)")
            return false
        }
        return await add { try await $0.item(adopting: place, now: $1) } != nil
    }

    public func add(files: [URL], whenHere: @escaping ([UUID]) -> Void = { _ in }) { take(files.map { .file($0) }, whenHere: whenHere) }

    /// The empty shelf offers to catch what comes by AirDrop. Set by the app.
    public var offersArrivals = false

    /// Every file that is there now, for the other tools.
    public var files: [(id: UUID, name: String, url: URL, picture: CGImage?)] {
        items.compactMap { item in item.isLink ? nil : places[item.id].map { (item.id, item.name, $0, thumbnails[item.id]) } }
    }

    /// Things that only the shelf has, and no files of the user.
    public func isOwn(_ id: UUID) -> Bool { if case .saved = items.first(where: { $0.id == id })?.content { true } else { false } }

    private func refuse(_ message: String) -> UUID? {
        show(message)
        return nil
    }

    // MARK: Changing files

    /// What the row below the items is for at the moment.
    enum Row: Equatable {
        case actions
        case renaming(UUID)
        /// Text or a code from a picture.
        case finding(Finding)
    }

    struct Finding: Equatable {
        let text: String
        let isCode: Bool
        /// Something that a browser can open.
        var link: URL? { isCode ? URL(string: text).flatMap { ["http", "https"].contains($0.scheme?.lowercased()) && $0.host() != nil ? $0 : nil } : nil }
    }

    /// Goes on in the background, for example an archive.
    public var working: String?
    private(set) var row = Row.actions
    /// The name being typed.
    var draft = ""
    /// Where the menu with the sharing services opens.
    @ObservationIgnored weak var shareAnchor: ShareAnchorView?
    /// The item by which the user drags something off the shelf.
    @ObservationIgnored var dragged: UUID?
    /// The last change to files that can still be taken back.
    private(set) var canUndo = false
    @ObservationIgnored private var undo: (() async -> Bool)?
    /// Changes to files that are not finished.
    @ObservationIgnored private var changing = 0

    func startRenaming(_ id: UUID) {
        guard let item = found([id]).first?.item else { return }
        selection = [id]
        draft = (item.name as NSString).deletingPathExtension
        row = .renaming(id)
    }

    func showFinding(_ finding: Finding) { row = .finding(finding) }
    func closeRow() { row = .actions }

    func finishRenaming() async {
        guard case .renaming(let id) = row, let item = items.first(where: { $0.id == id }) else { return }
        row = .actions
        guard let name = ShelfRules.newName(draft, for: item.name) else { return show("This cannot be a name") }
        let failed = await rename([id: name])
        if failed.isEmpty, canUndo { say("Renamed") }
    }

    /// Files of the user are renamed where they are. Returns the names of those that could not be.
    @discardableResult
    public func rename(_ names: [UUID: String]) async -> [String] {
        await change(items.filter { names[$0.id] != nil }.map(\.id)) { disk, item, url in try await disk.rename(item, at: url, to: names[item.id] ?? item.name) }
    }

    func move(_ ids: [UUID], to folder: URL) async {
        let failed = await change(ids) { disk, item, url in try await disk.move(item, at: url, to: folder) }
        guard failed.isEmpty else { return show(failed.count == 1 ? "1 item could not be moved" : "\(failed.count) items could not be moved") }
        if canUndo { say("Moved to \(folder.lastPathComponent)") }
    }

    private func change(_ ids: [UUID], _ act: @Sendable (ShelfDisk, ShelfItem, URL) async throws -> ShelfDisk.Moved) async -> [String] {
        changing += 1
        defer { changing -= 1 }
        var failed: [String] = [], moved: [ShelfDisk.Moved] = []
        for (item, url) in found(ids) {
            do {
                let new = try await act(disk, item, url)
                if new.old != new.new { moved.append(new) }
                replace(new.item, at: new.new)
            } catch {
                Log.shelf.error("a file could not be moved or renamed: \((error as NSError).code)")
                failed.append(item.name)
            }
        }
        remember(moved.isEmpty ? nil : { [weak self, disk, moved] in
            var all = true
            for one in moved.reversed() {
                guard let item = try? await disk.takeBack(one) else { all = false; continue }
                self?.replace(item, at: one.old)
            }
            return all
        })
        return failed
    }

    private func replace(_ item: ShelfItem, at url: URL) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
        places[item.id] = url
        save()
    }

    func trash(_ ids: [UUID]) async {
        changing += 1
        defer { changing -= 1 }
        var gone: [ShelfDisk.Moved] = [], failed = 0
        for (item, url) in found(ids) {
            do { gone.append(try await disk.trash(item, at: url)) } catch {
                Log.shelf.error("a file could not go to the Trash: \((error as NSError).code)")
                failed += 1
            }
        }
        // Their pictures stay until nobody can take this back any more, so only the row forgets them now.
        let kept = gone.map { ($0, thumbnails[$0.item.id]) }
        for one in gone {
            items.removeAll { $0.id == one.item.id }
            (places[one.item.id], thumbnails[one.item.id]) = (nil, nil)
            selection.remove(one.item.id)
        }
        save()
        remember(gone.isEmpty ? nil : { [weak self, disk] in
            var all = true
            for (one, picture) in kept.reversed() {
                guard let item = try? await disk.takeBack(one), let self else { all = false; continue }
                items.insert(item, at: 0)
                (places[item.id], thumbnails[item.id]) = (one.old, picture)
            }
            self?.save()
            return all
        })
        if failed > 0 { show(failed == 1 ? "1 item could not go to the Trash" : "\(failed) items could not go to the Trash") } else if !gone.isEmpty { say(gone.count == 1 ? "Moved to the Trash" : "\(gone.count) items moved to the Trash") }
    }

    private func remember(_ undo: (() async -> Bool)?) { (self.undo, canUndo) = (undo, undo != nil) }

    func takeBack() async {
        // The file may already be gone while the shelf does not know yet. An older change must not be taken back instead.
        while changing > 0 { try? await Task.sleep(for: .milliseconds(20)) }
        guard let undo else { return }
        remember(nil)
        show(await undo() ? "Taken back" : "Not everything could be taken back")
    }

    func copy(_ ids: [UUID], to folder: URL) async {
        let urls = found(ids).filter { !$0.item.isLink }.map(\.url)
        guard !urls.isEmpty else { return }
        do {
            _ = try await disk.copy(urls, to: folder)
            show("Saved to \(folder.lastPathComponent)")
        } catch {
            Log.shelf.error("files could not be copied: \((error as NSError).code)")
            show("This could not be saved")
        }
    }

    /// Puts copies into a new folder on the shelf, whose name can be typed at once.
    func newFolder(_ ids: [UUID]) async {
        let urls = found(ids).filter { !$0.item.isLink }.map(\.url)
        do {
            let folder = try await disk.folder("New Folder", with: urls)
            if let id = await add({ try await $0.item(adopting: folder, now: $1) }) { startRenaming(id) }
        } catch {
            Log.shelf.error("a folder could not be made: \((error as NSError).code)")
            show("The folder could not be made")
        }
    }

    // MARK: Removing

    /// Takes items off the shelf. Originals stay where they are.
    func remove(_ ids: [UUID]) {
        let leaving = items.filter { ids.contains($0.id) }
        guard !leaving.isEmpty else { return }
        leaving.forEach(discard)
        save()
        schedule()
    }

    private func discard(_ item: ShelfItem) {
        items.removeAll { $0.id == item.id }
        (places[item.id], thumbnails[item.id]) = (nil, nil)
        selection.remove(item.id)
        if row == .renaming(item.id) { row = .actions }
        Task { [disk] in await disk.forget(item) }
    }

    /// Removes what is too old. Called again when the setting changes.
    public func applyExpiry() {
        remove(items.filter { ShelfRules.isExpired($0, expiry: expiry(), now: now()) }.map(\.id))
        schedule()
    }

    private func schedule() {
        expiring?.cancel()
        guard let due = ShelfRules.nextExpiry(of: items, expiry: expiry()) else { return }
        let wait = max(due.timeIntervalSince(now()), 1)
        expiring = Task { [weak self] in
            // This clock goes on while the Mac sleeps.
            do { try await Task.sleep(for: .seconds(wait), tolerance: .seconds(30), clock: .continuous) } catch { return }
            self?.applyExpiry()
        }
    }

    private func save() {
        revision += 1
        Task { [disk, items, revision] in await disk.save(items, revision: revision) }
    }

    func noteLaunch() { launches += 1 }

    public func show(_ message: String) { say(message, for: 3) }

    /// Stands a little longer, because something can be done about it.
    private func say(_ message: String, for seconds: Double = 7) {
        notice = message
        noticing?.cancel()
        noticing = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.notice = nil
        }
    }

    #if DEBUG
    // For the probe only.
    public var count: Int { items.count }
    public var selectionCount: Int { selection.count }
    public func removeAll() { remove(items.map(\.id)) }
    #endif

    // MARK: Selection

    enum Click { case plain, toggle, extend }

    func click(_ id: UUID, _ kind: Click) {
        switch kind {
        case .plain: selection = [id]
        case .toggle: selection.formSymmetricDifference([id])
        case .extend:
            guard let from = items.firstIndex(where: { $0.id == lastClicked }), let to = items.firstIndex(where: { $0.id == id }) else {
                selection = [id]
                break
            }
            selection = Set(items[min(from, to)...max(from, to)].map(\.id))
            return
        }
        lastClicked = id
    }

    /// Moves the selection by one, for the arrow keys.
    func step(_ offset: Int) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { selection.contains($0.id) }
        click(items[min(max((current ?? (offset > 0 ? -1 : items.count)) + offset, 0), items.count - 1)].id, .plain)
    }

    #if DEBUG
    // For the probe only.
    public var probeNames: [String] { items.map(\.name) }
    public var probeSelection: Set<UUID> { selection }
    public var probeNotice: String? { notice }
    public var probeDraft: String { get { draft } set { draft = newValue } }
    public var isRenaming: Bool { if case .renaming = row { true } else { false } }
    public var probeFinding: String? { if case .finding(let found) = row { found.text } else { nil } }
    public func probeMenu(send: @escaping (AppAction) -> Void) -> NSMenu { ShelfHandleView.menu(for: chosen, in: self, send: send) }
    public func probeSelect(_ ids: Set<UUID>) { select(ids) }
    public func probeFinish() async { await finishRenaming() }
    public var probeSelectedNames: [String] { items.filter { selection.contains($0.id) }.map(\.name) }
    #endif

    /// For a frame dragged over the shelf.
    func select(_ ids: Set<UUID>) {
        guard ids != selection else { return }
        selection = ids
        lastClicked = items.first { ids.contains($0.id) }?.id
    }

    func selectAll() { selection = Set(items.map(\.id)) }
    /// What a button acts on: the selected items, or all of them.
    var chosen: [UUID] { toShare }
    public func clearSelection() { if !selection.isEmpty { selection = [] } }

    /// What a click on AirDrop sends: the selected items, or everything that is not missing.
    var toShare: [UUID] { items.map(\.id).filter { places[$0] != nil && (selection.isEmpty || selection.contains($0)) } }

    /// The selected items in their order on the shelf, or only this one if it is not selected.
    func group(with id: UUID) -> [UUID] { selection.contains(id) ? items.map(\.id).filter(selection.contains) : [id] }
    func found(_ ids: [UUID]) -> [(item: ShelfItem, url: URL)] {
        items.filter { ids.contains($0.id) }.compactMap { item in places[item.id].map { (item, $0) } }
    }
}
