import AppKit
import Core
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

struct ShelfTile: View {
    let item: ShelfItem
    let shelf: ShelfStore
    let band: RubberBand
    let send: (AppAction) -> Void
    let onHold: (Bool) -> Void
    let onClick: () -> Void

    nonisolated static let width: CGFloat = 72
    nonisolated static let gap: CGFloat = 2
    nonisolated static let height: CGFloat = 112
    /// Before the first tile and after the last.
    nonisolated static let margin: CGFloat = 8

    /// The parts of a tile that are the item: its picture and its name, from the top left. A drag from there takes the item along, one from beside them selects.
    nonisolated static func solid(name: String) -> [CGRect] {
        let text = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium)]).width
        let label = min(text + 10, width)
        return [CGRect(x: 8, y: 14, width: width - 16, height: 65), CGRect(x: (width - label) / 2, y: 79, width: label, height: 15)]
    }

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isMissing = shelf.isMissing(item), isSelected = shelf.selection.contains(item.id)
        card(isSelected: isSelected)
        .saturation(isMissing ? 0 : 1)
        .opacity(isMissing ? 0.45 : 1)
        .contentShape(.rect)
        .onPointer { hovering = $0 && !isMissing }
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: hovering)
        .animation(reduceMotion ? Motion.crossFade : Motion.land.animation, value: isSelected)
        .overlay { ShelfHandle(item: item, shelf: shelf, band: band, send: send, onHold: onHold, onClick: onClick) }
        .overlay(alignment: .topTrailing) {
            if isMissing {
                Button { send(.shelf(.remove([item.id]))) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Palette.notch.color, Palette.text.color)
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
                .padding(.trailing, 2)
            }
        }
        .help(tip(isMissing))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isMissing ? "\(item.name), original missing" : item.name)
        .accessibilityValue(shelf.isFolder(item) ? "Folder" : item.detail)
        .accessibilityHint("Opens it")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { send(.shelf(.open([item.id]))) }
        .accessibilityAction(named: "Quick Look") { send(.shelf(.preview([item.id]))) }
        .accessibilityAction(named: "Show in Finder") { send(.shelf(.reveal([item.id]))) }
        .accessibilityAction(named: isSelected ? "Deselect" : "Select") { shelf.click(item.id, .toggle) }
        .accessibilityAction(named: "AirDrop") { send(.shelf(.airDrop([item.id]))) }
        .accessibilityAction(named: "Rename") { send(.shelf(.rename(item.id))) }
        .accessibilityAction(named: "Carry in the Tray") { send(.tray(.show([item.id]))) }
        .accessibilityAction(named: "Remove") { send(.shelf(.remove([item.id]))) }
    }

    /// The size, and under the pointer the dimensions. Both together do not fit.
    private var small: String { hovering ? item.dimensions ?? item.size : item.size }

    private func tip(_ isMissing: Bool) -> String {
        if isMissing { return "\(item.name): the original is missing" }
        return item.detail.isEmpty ? item.name : item.name + "\n" + item.detail
    }

    private func card(isSelected: Bool) -> some View {
        VStack(spacing: 0) {
            picture
                .frame(width: ShelfStore.thumbnailSide, height: ShelfStore.thumbnailSide, alignment: .bottom)
                .shadow(color: .black.opacity(hovering ? 0.5 : 0.3), radius: hovering ? 7 : 3, y: hovering ? 5 : 2)
                .scaleEffect(hovering && !reduceMotion ? 1.08 : 1, anchor: .bottom)
                .offset(y: hovering && !reduceMotion ? -4 : 0)
                .frame(height: ShelfView.ledge, alignment: .bottom)
            Text(item.name)
                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(Palette.text.color)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 5)
                .frame(height: 15)
                .padding(.top, 9)
            Text(small)
                .contentTransition(.opacity)
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .ink(isSelected ? 0.95 : 0.65)
                .padding(.horizontal, 3)
                .frame(height: 11)
        }
        .frame(width: Self.width, height: Self.height, alignment: .top)
        .background {
            // The card of a selected item grows out of the item itself.
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Palette.signal.color)
                .padding(.top, 7)
                .padding(.bottom, 2)
                .scaleEffect(isSelected || reduceMotion ? 1 : 0.6, anchor: .center)
                .opacity(isSelected ? 1 : 0)
        }
    }

    @ViewBuilder
    private var picture: some View {
        if shelf.isFolder(item) {
            FolderPicture(isOpen: hovering).frame(width: 50)
        } else if item.isLink {
            Image(systemName: "link")
                .font(.system(size: 21, weight: .medium))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.text.color.opacity(0.16), in: .rect(cornerRadius: 9))
        } else if let image = shelf.thumbnails[item.id] {
            Image(decorative: image, scale: 2).resizable().scaledToFit().clipShape(.rect(cornerRadius: 3))
        } else {
            Image(nsImage: ShelfHandleView.icon(for: item)).resizable().scaledToFit()
        }
    }
}

/// Clicks, dragging out and the context menu of one tile. SwiftUI cannot limit a drag to copying, which keeps originals safe.
private struct ShelfHandle: NSViewRepresentable {
    let item: ShelfItem
    let shelf: ShelfStore
    let band: RubberBand
    let send: (AppAction) -> Void
    let onHold: (Bool) -> Void
    let onClick: () -> Void

    func makeNSView(context: Context) -> ShelfHandleView { ShelfHandleView() }
    func updateNSView(_ view: ShelfHandleView, context: Context) {
        (view.item, view.shelf, view.band, view.send, view.onHold, view.onClick) = (item, shelf, band, send, onHold, onClick)
    }
}

final class ShelfHandleView: NSView, NSDraggingSource, NSMenuDelegate {
    var item: ShelfItem?
    weak var shelf: ShelfStore?
    weak var band: RubberBand?
    var send: (AppAction) -> Void = { _ in }
    /// True while a drag or a menu needs the panel to stay open.
    var onHold: (Bool) -> Void = { _ in }
    var onClick: () -> Void = {}
    private var pressed: NSEvent?
    /// The press was beside the picture and the name.
    private var isBeside = false

    /// From the type alone, so the file itself is not read.
    static func icon(for item: ShelfItem) -> NSImage {
        NSWorkspace.shared.icon(for: UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let item, let shelf else { return }
        pressed = event
        band?.settle()
        onClick()
        let place = convert(event.locationInWindow, from: nil), point = CGPoint(x: place.x, y: bounds.height - place.y)
        isBeside = !ShelfTile.solid(name: item.name).contains { $0.contains(point) }
        // Not yet clear whether this is a click on the item or the start of a frame.
        if !isBeside { press(item, in: shelf, with: event) }
    }

    private func press(_ item: ShelfItem, in shelf: ShelfStore, with event: NSEvent) {
        if event.modifierFlags.contains(.command) { shelf.click(item.id, .toggle) } else if event.modifierFlags.contains(.shift) { shelf.click(item.id, .extend) }
        // An already selected item keeps the others selected, because a drag of all of them may follow.
        else if !shelf.selection.contains(item.id) { shelf.click(item.id, .plain) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed, let item, let shelf else { return }
        self.pressed = nil
        if isBeside {
            if band?.end() == true { return }
            press(item, in: shelf, with: pressed)
        }
        guard pressed.modifierFlags.isDisjoint(with: [.command, .shift]) else { return }
        shelf.click(item.id, .plain)
        if event.clickCount == 2 { send(.shelf(.open([item.id]))) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed, let item, let shelf else { return }
        if isBeside {
            band?.drag(from: start, to: event, over: shelf, onHold: onHold)
            return
        }
        guard RubberBand.isDrag(from: start, to: event) else { return }
        pressed = nil
        let items = Self.draggingItems(shelf.found(shelf.group(with: item.id)), thumbnails: shelf.thumbnails, around: bounds)
        guard !items.isEmpty else { return }
        onHold(true)
        shelf.dragged = item.id
        let session = beginDraggingSession(with: items, event: start, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .stack
    }

    static func draggingItems(_ found: [(item: ShelfItem, url: URL)], thumbnails: [UUID: CGImage], around bounds: CGRect) -> [NSDraggingItem] {
        found.map { item, url in
            let dragged = NSDraggingItem(pasteboardWriter: writer(for: item, url: url))
            let image = thumbnails[item.id].map { NSImage(cgImage: $0, size: CGSize(width: $0.width / 2, height: $0.height / 2)) } ?? icon(for: item)
            let side = ShelfStore.thumbnailSide, ratio = min(side / max(image.size.width, 1), side / max(image.size.height, 1))
            let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
            dragged.setDraggingFrame(CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height), contents: image)
            return dragged
        }
    }

    /// Dropped text goes out as a file and as text, so it can also be dropped into a document.
    private static func writer(for item: ShelfItem, url: URL) -> any NSPasteboardWriting {
        guard case .saved(let name) = item.content, name.hasSuffix(".txt"), let text = try? String(contentsOf: url, encoding: .utf8) else { return url as NSURL }
        let both = NSPasteboardItem()
        both.setString(url.absoluteString, forType: .fileURL)
        both.setString(text, forType: .string)
        return both
    }

    // MARK: Dragging out

    /// Only copies are offered, so no app can move or delete an original. Inside the app only the AirDrop square takes them.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    /// Otherwise holding the Command key would turn a copy into a move.
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { onHold(false) }

    // MARK: Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let item, let shelf else { return nil }
        band?.settle()
        if !shelf.selection.contains(item.id) { shelf.click(item.id, .plain) }
        let menu = Self.menu(for: shelf.group(with: item.id), in: shelf, send: send)
        menu.delegate = self
        return menu
    }

    static func menu(for ids: [UUID], in shelf: ShelfStore, send: @escaping (AppAction) -> Void) -> NSMenu {
        let found = shelf.found(ids), files = found.filter { !$0.item.isLink }, names = files.map(\.item.name), count = files.count
        let fileIDs = files.map(\.item.id), pictures = files.filter { ConvertRules.kind(ofFile: $0.item.name) == .picture }.map(\.item.id)
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String, _ action: AppAction, if isEnabled: Bool, to menu: NSMenu) {
            let entry = ShelfMenuItem(title: title, symbol: symbol) { send(action) }
            entry.isEnabled = isEnabled
            menu.addItem(entry)
        }
        func add(_ title: String, _ symbol: String, _ command: ShelfCommand, if isEnabled: Bool) { add(title, symbol, .shelf(command), if: isEnabled, to: menu) }
        func branch(_ title: String, _ symbol: String, _ fill: (NSMenu) -> Void) {
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: ""), choices = NSMenu()
            choices.autoenablesItems = false
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            entry.preferredImageVisibility = .visible
            fill(choices)
            guard !choices.items.isEmpty else { return }
            entry.submenu = choices
            menu.addItem(entry)
        }

        add("Open", "arrow.up.forward.app", .open(ids), if: !found.isEmpty)
        if count > 0, count == found.count { branch("Open With", "square.and.arrow.up.on.square") { choices in
            for app in apps(for: files.map(\.url)) {
                let entry = ShelfMenuItem(title: FileManager.default.displayName(atPath: app.path), symbol: nil) { send(.shelf(.openWith(fileIDs, app: app))) }
                let icon = NSWorkspace.shared.icon(forFile: app.path)
                icon.size = CGSize(width: 16, height: 16)
                entry.image = icon
                entry.preferredImageVisibility = .visible
                choices.addItem(entry)
            }
        } }
        add("Quick Look", "eye", .preview(ids), if: count > 0)
        add("Show in Finder", "folder", .reveal(ids), if: count > 0)
        add("Copy", "doc.on.doc", .copy(ids), if: !found.isEmpty)
        menu.addItem(.separator())
        if !found.isEmpty {
            // Its entries belong to macOS, in the order that the user has chosen in System Settings.
            let share = NSSharingServicePicker(items: found.map(\.url)).standardShareMenuItem
            share.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
            share.preferredImageVisibility = .visible
            menu.addItem(share)
        }
        add("AirDrop…", "dot.radiowaves.left.and.right", .airDrop(ids), if: !found.isEmpty)
        add("Carry in the Tray", "tray", .tray(.show(ids)), if: !found.isEmpty, to: menu)
        if count > 0 {
            menu.addItem(.separator())
            branch("Transform", "wand.and.sparkles") { choices in
                for kind in TransformKind.allCases where names.allSatisfy(kind.takes) { add(kind.title + "…", kind.symbol, .transform(.open(fileIDs, kind)), if: true, to: choices) }
            }
            // Only what every one of them can become. The progress shows in the converter and at the closed notch.
            let formats = names.map { Set(ConvertRules.formats(forFile: $0)) }.reduce(Set(ConvertFormat.allCases)) { $0.intersection($1) }
            branch("Convert to", "arrow.trianglehead.2.clockwise") { choices in
                for format in ConvertFormat.allCases where formats.contains(format) { add(format.title, format == .mp4 ? "film" : "photo", .tool(.convert(.start(fileIDs, format))), if: true, to: choices) }
            }
            if !pictures.isEmpty, pictures.count == found.count {
                add("Remove Background", TransformKind.cutout.symbol, .transform(.now(pictures, .cutout)), if: true, to: menu)
                if let only = pictures.first, pictures.count == 1 {
                    add("Extract Text", "text.viewfinder", .readText(only), if: true)
                    add("Scan QR Code", "qrcode.viewfinder", .scanCode(only), if: true)
                }
            }
            menu.addItem(.separator())
            add(count > 1 ? "Create ZIP of \(count) Items" : "Create ZIP", "zipper.page", .transform(.now(fileIDs, .zip)), if: true, to: menu)
            add("Create Folder with Copies", "folder.badge.plus", .newFolder(fileIDs), if: true)
            add("Save to Downloads", "arrow.down.circle", .saveToDownloads(fileIDs), if: true)
            branch("Move to", "arrow.right.doc.on.clipboard") { choices in
                for (title, symbol, place) in [("Desktop", "menubar.dock.rectangle", ShelfPlace.desktop), ("Documents", "doc", .documents), ("Downloads", "arrow.down.circle", .downloads)] { add(title, symbol, .shelf(.move(fileIDs, place)), if: true, to: choices) }
                choices.addItem(.separator())
                add("Choose a Folder…", "folder", .shelf(.move(fileIDs, .choose)), if: true, to: choices)
            }
            add("Rename…", "pencil", count == 1 ? .shelf(.rename(fileIDs[0])) : .transform(.open(fileIDs, .rename)), if: true, to: menu)
        }
        menu.addItem(.separator())
        add(ids.count > 1 ? "Remove \(ids.count) Items from the Shelf" : "Remove from the Shelf", "xmark", .remove(ids), if: true)
        if count > 0 { add(count > 1 ? "Move \(count) Files to the Trash" : "Move to the Trash", "trash", .trash(fileIDs), if: true) }
        return menu
    }

    /// The apps that can open all of them, the usual one first.
    private static func apps(for urls: [URL]) -> [URL] {
        guard let first = urls.first else { return [] }
        let usual = NSWorkspace.shared.urlForApplication(toOpen: first)
        var apps = NSWorkspace.shared.urlsForApplications(toOpen: first)
        // One of each kind is enough to know.
        for other in Dictionary(grouping: urls.dropFirst(), by: { $0.pathExtension.lowercased() }).values.compactMap(\.first) {
            let able = Set(NSWorkspace.shared.urlsForApplications(toOpen: other))
            apps.removeAll { !able.contains($0) }
        }
        let others = apps.filter { $0 != usual }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return Array((usual.map { apps.contains($0) ? [$0] : [] } ?? []) + others.prefix(12))
    }

    func menuWillOpen(_ menu: NSMenu) { onHold(true) }
    func menuDidClose(_ menu: NSMenu) { onHold(false) }
}

final class ShelfMenuItem: NSMenuItem {
    private let act: () -> Void

    init(title: String, symbol: String?, act: @escaping () -> Void) {
        self.act = act
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        // macOS 27 hides the images of menus otherwise.
        preferredImageVisibility = .visible
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("ShelfMenuItem is only created in code") }

    @objc private func run() { act() }
}
