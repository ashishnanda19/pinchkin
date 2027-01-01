import AppKit
import Core
import Quartz
import Transforms
import UniformTypeIdentifiers

/// Performs shelf commands, and listens to the keyboard after the user has clicked an item.
@MainActor
public final class ShelfActions: NSObject, NSSharingServiceDelegate {
    private let shelf: ShelfStore
    /// The panel at the notch never takes the keyboard. This tiny window does, only between a click on an item and the closing of the panel.
    private(set) lazy var keys = ShelfKeys()

    private let airDropWith: (([URL]) -> Bool)?
    /// The one that is sending. macOS does not keep it, nor us as its delegate.
    private var sending: NSSharingService?
    /// Called when AirDrop has sent these files.
    public var onSent: ([URL]) -> Void = { _ in }

    public convenience init(shelf: ShelfStore) { self.init(shelf: shelf, share: nil) }

    /// `share` returns false when it cannot send these. Tests replace it.
    init(shelf: ShelfStore, pasteboard: NSPasteboard = .general, downloads: URL = .downloadsDirectory, share: (([URL]) -> Bool)?) {
        (self.shelf, self.pasteboard, self.downloads, airDropWith) = (shelf, pasteboard, downloads, share)
    }

    private func sendViaAirDrop(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else { return false }
        // Its window belongs to us, and would open behind the app in use.
        NSApp.activate()
        service.delegate = self
        sending = service
        service.perform(withItems: urls)
        return true
    }

    public func sharingService(_ service: NSSharingService, didShareItems items: [Any]) {
        guard service === sending else { return }
        sending = nil
        let files = items.compactMap { $0 as? URL }.filter(\.isFileURL)
        if !files.isEmpty { onSent(files) }
    }

    public func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: any Error) { if service === sending { sending = nil } }

    private func airDrop(_ urls: [URL]) { if airDropWith?(urls) ?? sendViaAirDrop(urls) { shelf.noteLaunch() } else { shelf.show("AirDrop is not available") } }

    /// A drop on the AirDrop square. Files and links are sent from where they are. Anything else has no file yet, so it goes onto the shelf first.
    /// False when the drag carries nothing that can be sent.
    public func airDrop(from pasteboard: NSPasteboard) -> Bool {
        let pieces = ShelfDrop.pieces(on: pasteboard)
        guard !pieces.isEmpty else { return false }
        let urls = pieces.compactMap { piece -> URL? in
            switch piece {
            case .file(let url), .link(let url): url
            case .promise, .image, .text: nil
            }
        }
        if urls.count == pieces.count {
            // After the drop has ended, because the window of AirDrop takes over.
            Task { airDrop(urls) }
        } else {
            shelf.take(pieces) { [weak self] ids in self?.perform(.airDrop(ids)) }
        }
        return true
    }

    public func perform(_ command: ShelfCommand) {
        switch command {
        case .open(let ids):
            for (_, url) in shelf.found(ids) { NSWorkspace.shared.open(url) }
        case .reveal(let ids):
            let urls = files(ids)
            if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        case .airDrop(let ids):
            airDrop(shelf.found(ids).map(\.url))
        case .preview(let ids): preview(files(ids))
        case .remove(let ids): shelf.remove(ids)
        case .copy(let ids):
            let found = shelf.found(ids)
            guard !found.isEmpty else { return }
            pasteboard.clearContents()
            pasteboard.writeObjects(found.map { $0.url as NSURL })
            shelf.show(found.count == 1 ? "Copied" : "\(found.count) items copied")
        case .share(let ids): share(shelf.found(ids).map(\.url))
        case .openWith(let ids, let app):
            NSWorkspace.shared.open(files(ids), withApplicationAt: app, configuration: .init()) { _, error in
                if let error { Log.shelf.error("an app could not open files: \((error as NSError).code)") }
            }
        case .saveToDownloads(let ids): Task { await shelf.copy(ids, to: downloads) }
        case .move(let ids, let place): move(ids, to: place)
        case .rename(let id): shelf.startRenaming(id)
        case .trash(let ids): Task { await shelf.trash(ids) }
        case .undo: Task { await shelf.takeBack() }
        case .readText(let id): read(id) { url in
            let text = try await PictureReader.text(in: url)
            return text.isEmpty ? nil : .init(text: text, isCode: false)
        }
        case .scanCode(let id): read(id) { url in try await PictureReader.code(in: url).map { .init(text: $0, isCode: true) } }
        case .useFinding(let use): useFinding(use)
        case .newFolder(let ids): Task { await shelf.newFolder(ids) }
        }
    }

    private let pasteboard: NSPasteboard
    private let downloads: URL

    private func move(_ ids: [UUID], to place: ShelfPlace) {
        let folder: FileManager.SearchPathDirectory
        switch place {
        case .desktop: folder = .desktopDirectory
        case .documents: folder = .documentDirectory
        case .downloads: folder = .downloadsDirectory
        case .choose:
            let panel = NSOpenPanel()
            (panel.canChooseFiles, panel.canChooseDirectories, panel.canCreateDirectories) = (false, true, true)
            (panel.prompt, panel.message) = ("Move", ids.count == 1 ? "Where should the item go?" : "Where should the \(ids.count) items go?")
            NSApp.activate()
            panel.begin { [weak self] answer in
                guard answer == .OK, let url = panel.url else { return }
                Task { await self?.shelf.move(ids, to: url) }
            }
            return
        }
        guard let url = FileManager.default.urls(for: folder, in: .userDomainMask).first else { return }
        Task { await shelf.move(ids, to: url) }
    }

    private func share(_ urls: [URL]) {
        guard !urls.isEmpty, let anchor = shelf.shareAnchor, anchor.window != nil else { return }
        let picker = NSSharingServicePicker(items: urls)
        picker.delegate = anchor
        anchor.onHold(true)
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    private func read(_ id: UUID, _ look: @escaping @Sendable (URL) async throws -> ShelfStore.Finding?) {
        guard let url = files([id]).first else { return }
        shelf.working = "Reading the picture…"
        Task {
            defer { shelf.working = nil }
            do {
                guard let finding = try await look(url) else { return shelf.show("Nothing to read was found") }
                if !finding.isCode { put(finding.text) }
                shelf.showFinding(finding)
            } catch {
                Log.shelf.error("a picture could not be read: \((error as NSError).code)")
                shelf.show("This picture cannot be read")
            }
        }
    }

    private func put(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func useFinding(_ use: FindingUse) {
        guard case .finding(let finding) = shelf.row else { return }
        switch use {
        // Only an address that the user has seen, and only of the web.
        case .open: if let link = finding.link { NSWorkspace.shared.open(link) }
        case .copy:
            put(finding.text)
            shelf.show("Copied")
        case .keep: shelf.take([finding.link.map { .link($0) } ?? .text(finding.text)])
        case .dismiss: break
        }
        shelf.closeRow()
    }

    private func files(_ ids: [UUID]) -> [URL] { shelf.found(ids).filter { !$0.item.isLink }.map(\.url) }

    private func preview(_ urls: [URL]) {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible { return panel.orderOut(nil) }
        guard !urls.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        keys.previewed = urls
        // Quick Look asks the key window for its content.
        keys.makeKeyAndOrderFront(nil)
        panel.makeKeyAndOrderFront(nil)
    }

    /// `rect` is the panel, in screen coordinates.
    public func takeKeys(near rect: CGRect, send: @escaping (AppAction) -> Void) {
        keys.setFrameOrigin(CGPoint(x: rect.midX, y: rect.maxY - 1))
        keys.onKey = { [weak self] in self?.handle($0, send: send) }
        keys.makeKeyAndOrderFront(nil)
    }

    /// Gives the keyboard back to the app in use. Waits for Quick Look if it is open.
    public func releaseKeys() { keys.release() }

    #if DEBUG
    // For the probe only.
    public var isListening: Bool { keys.isKeyWindow }
    public var isPreviewVisible: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }
    public var previewState: String {
        guard let panel = QLPreviewPanel.shared() else { return "none" }
        return "key \(panel.isKeyWindow), seen \(panel.occlusionState.contains(.visible)), level \(panel.level.rawValue), app active \(NSApp.isActive), shows \(panel.currentPreviewItem?.previewItemURL?.lastPathComponent ?? "nothing")"
    }
    public func pressSpace() { keys.onKey?(.space) }
    #endif

    /// A key pressed in the panel itself. False if the shelf does not use it.
    public func press(_ event: NSEvent, send: (AppAction) -> Void) -> Bool {
        guard let key = ShelfKeys.Key(event), key != .escape else { return false }
        handle(key, send: send)
        return true
    }

    private func handle(_ key: ShelfKeys.Key, send: (AppAction) -> Void) {
        let ids = shelf.items.map(\.id).filter(shelf.selection.contains)
        switch key {
        case .space: if !ids.isEmpty { send(.shelf(.preview(ids))) }
        case .open: if !ids.isEmpty { send(.shelf(.open(ids))) }
        case .remove: if !ids.isEmpty { send(.shelf(.remove(ids))) }
        case .left: shelf.step(-1)
        case .right: shelf.step(1)
        case .all: shelf.selectAll()
        case .copy: if !ids.isEmpty { send(.shelf(.copy(ids))) }
        case .rename: if let id = ids.first, ids.count == 1 { send(.shelf(.rename(id))) }
        case .undo: if shelf.canUndo { send(.shelf(.undo)) }
        case .escape:
            shelf.clearSelection()
            releaseKeys()
        }
    }
}

/// Receives the keyboard without activating the app, and tells Quick Look what to show.
final class ShelfKeys: NSPanel, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    /// The Finder's keys: Command-O opens, Command-Delete removes, Return renames.
    enum Key {
        case space, left, right, all, open, remove, copy, rename, undo, escape

        init?(_ event: NSEvent) {
            let isCommand = event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
            switch (event.specialKey, event.charactersIgnoringModifiers, isCommand) {
            case (.leftArrow?, _, false): self = .left
            case (.rightArrow?, _, false): self = .right
            case (.delete?, _, true): self = .remove
            case (_, "a", true): self = .all
            case (_, "c", true): self = .copy
            case (_, "z", true): self = .undo
            case (_, "\r", false): self = .rename
            case (_, "o", true): self = .open
            case (_, " ", false): self = .space
            case (_, "\u{1B}", false): self = .escape
            default: return nil
            }
        }
    }

    var onKey: ((Key) -> Void)?
    var previewed: [URL] = []
    private var isPreviewing = false
    private var isReleased = false

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        ignoresMouseEvents = true
        title = String(localized: "File shelf")
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        isReleased = false
        super.makeKeyAndOrderFront(sender)
    }

    func release() {
        isReleased = true
        if !isPreviewing { orderOut(nil) }
    }

    override func keyDown(with event: NSEvent) {
        // Other keys do nothing here, without a warning sound.
        if let key = Key(event) { onKey?(key) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), let key = Key(event) else { return super.performKeyEquivalent(with: event) }
        onKey?(key)
        return true
    }

    // MARK: Quick Look

    // AppKit declares these three without an actor, and calls them on the main thread like everything about windows.
    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { MainActor.assumeIsolated { !previewed.isEmpty } }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        guard let panel else { return }
        MainActor.assumeIsolated {
            isPreviewing = true
            (panel.dataSource, panel.delegate) = (self, self)
        }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        guard let panel else { return }
        MainActor.assumeIsolated {
            isPreviewing = false
            (panel.dataSource, panel.delegate) = (nil, nil)
            if isReleased { orderOut(nil) }
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewed.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { previewed.indices.contains(index) ? previewed[index] as NSURL : nil }
}
