import AppKit
import Core
import DesignSystem
import Foundation
import Testing
@testable import Shelf

/// A folder with "the user's files" and the shelf's own places beside each other.
@MainActor
private final class Desk {
    let root = FileManager.default.temporaryDirectory.appending(path: "shelf-test-\(UUID().uuidString)")
    var user: URL { root.appending(path: "user") }
    var cache: URL { root.appending(path: "cache") }
    var expiry = ShelfExpiry.day
    var date = Date(timeIntervalSince1970: 1_000_000)

    init() throws { try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }

    func shelf() async -> ShelfStore {
        let shelf = ShelfStore(support: root.appending(path: "support"), cache: cache, expiry: { self.expiry }, now: { self.date })
        await shelf.start().value
        return shelf
    }

    func file(_ name: String, _ text: String = "content") throws -> URL {
        let url = user.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url.standardizedFileURL
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    /// Files inside the shelf's own folder.
    var kept: [String] {
        (FileManager.default.enumerator(at: cache, includingPropertiesForKeys: [.isRegularFileKey])?.compactMap { $0 as? URL } ?? [])
            .filter { !$0.hasDirectoryPath && $0.pathExtension != "png" }.map(\.lastPathComponent)
    }

    func wait(_ done: () -> Bool) async { for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(10)) } }
}

@MainActor
@Suite struct ShelfStoreTests {
    @Test func filesStayWhereTheyAre() async throws {
        let desk = try Desk(), shelf = await desk.shelf()
        let one = try desk.file("one.txt"), two = try desk.file("two.txt")
        await shelf.take([.file(one), .file(two)])?.value
        #expect(shelf.items.map(\.name) == ["one.txt", "two.txt"])
        #expect(shelf.found(shelf.items.map(\.id)).map { $0.url.lastPathComponent } == ["one.txt", "two.txt"])
        #expect(desk.kept.isEmpty)
        shelf.remove(shelf.items.map(\.id))
        await desk.wait { shelf.items.isEmpty }
        try await Task.sleep(for: .milliseconds(50))
        #expect(desk.exists(one) && desk.exists(two) && shelf.isEmpty)
        #expect(try String(contentsOf: one, encoding: .utf8) == "content")
    }

    @Test func survivesARestart() async throws {
        let desk = try Desk()
        do {
            let shelf = await desk.shelf()
            await shelf.take([.file(try desk.file("one.txt")), .link(URL(string: "https://example.com/page")!), .text("Remember the milk")])?.value
            try await Task.sleep(for: .milliseconds(100))
        }
        let again = await desk.shelf()
        #expect(again.items.map(\.name) == ["one.txt", "example.com/page", "Remember the milk.txt"])
        #expect(again.items.allSatisfy { !again.isMissing($0) })
        let saved = try #require(again.found([again.items[2].id]).first)
        #expect(try String(contentsOf: saved.url, encoding: .utf8) == "Remember the milk")
    }

    @Test func followsARenamedFileAndNoticesAMissingOne() async throws {
        let desk = try Desk(), shelf = await desk.shelf()
        let file = try desk.file("draft.txt"), new = desk.user.appending(path: "final.txt")
        await shelf.take([.file(file)])?.value
        try FileManager.default.moveItem(at: file, to: new)
        await shelf.look()
        #expect(shelf.items.map(\.name) == ["final.txt"] && !shelf.isMissing(shelf.items[0]))
        try FileManager.default.removeItem(at: new)
        await shelf.look()
        #expect(shelf.isMissing(shelf.items[0]) && shelf.found([shelf.items[0].id]).isEmpty)
        // It can still be taken off.
        shelf.remove([shelf.items[0].id])
        #expect(shelf.items.isEmpty)
    }

    @Test func expiryRemovesItemsButNoOriginals() async throws {
        let desk = try Desk(), shelf = await desk.shelf()
        let file = try desk.file("old.txt")
        await shelf.take([.file(file), .text("a note")])?.value
        #expect(desk.kept == ["a note.txt"])
        desk.date += 86_399
        shelf.applyExpiry()
        #expect(shelf.items.count == 2)
        desk.expiry = .never
        desk.date += 10 * 86_400
        shelf.applyExpiry()
        #expect(shelf.items.count == 2)
        desk.expiry = .week
        shelf.applyExpiry()
        #expect(shelf.items.isEmpty && desk.exists(file))
        // The note existed only on the shelf, so its copy goes too.
        await desk.wait { desk.kept.isEmpty }
        #expect(desk.kept.isEmpty)
    }

    @Test func keepsAtMostFiftyAndNoDoubles() async throws {
        let desk = try Desk(), shelf = await desk.shelf()
        let first = try desk.file("first.txt")
        await shelf.take([.file(first)])?.value
        await shelf.take([.file(try desk.file("second.txt"))])?.value
        await shelf.take([.file(first)])?.value
        #expect(shelf.items.map(\.name) == ["first.txt", "second.txt"])
        await shelf.take((0..<60).map { .link(URL(string: "https://example.com/\($0)")!) })?.value
        #expect(shelf.items.count == 50 && shelf.isFull && shelf.notice != nil)
        #expect(shelf.items.suffix(2).map(\.name) == ["first.txt", "second.txt"])
    }

    @Test func anUnreadableListIsSetAside() async throws {
        let desk = try Desk(), list = desk.root.appending(path: "support/shelf.json")
        try FileManager.default.createDirectory(at: list.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: list)
        let shelf = await desk.shelf()
        #expect(shelf.items.isEmpty && desk.exists(list.appendingPathExtension("unreadable")))
    }

    @Test func clearsLeftoversOnlyInItsOwnFolder() async throws {
        let desk = try Desk()
        do {
            let shelf = await desk.shelf()
            await shelf.take([.text("kept")])?.value
            try await Task.sleep(for: .milliseconds(100))
        }
        let stray = desk.cache.appending(path: "shelf/files/\(UUID().uuidString)"), neighbour = desk.cache.appending(path: "lyrics.json")
        try FileManager.default.createDirectory(at: stray, withIntermediateDirectories: true)
        try Data().write(to: neighbour)
        let shelf = await desk.shelf()
        #expect(!desk.exists(stray) && desk.exists(neighbour) && !shelf.isMissing(shelf.items[0]))
    }

    @Test func selectsLikeFinder() async throws {
        let desk = try Desk(), shelf = await desk.shelf()
        await shelf.take((0..<4).map { .link(URL(string: "https://example.com/\($0)")!) })?.value
        let ids = shelf.items.map(\.id)
        shelf.click(ids[1], .plain)
        shelf.click(ids[3], .extend)
        #expect(shelf.group(with: ids[2]) == Array(ids[1...3]))
        #expect(shelf.group(with: ids[0]) == [ids[0]])
        shelf.click(ids[2], .toggle)
        #expect(shelf.selection == [ids[1], ids[3]])
        shelf.click(ids[0], .plain)
        shelf.step(1)
        #expect(shelf.selection == [ids[1]])
    }

    @Test func aFrameSelectsWhatItCovers() {
        let names = (0..<4).map { (id: UUID(), name: "file \($0).txt") }, ids = names.map(\.id)
        let pitch = ShelfTile.width + ShelfTile.gap, between = ShelfTile.margin + pitch - ShelfTile.gap / 2
        // Only the space between two items.
        #expect(RubberBand.hits(CGRect(x: between - 3, y: 20, width: 6, height: 60), names: names).isEmpty)
        // Touching an item is enough.
        #expect(RubberBand.hits(CGRect(x: between, y: 20, width: 20, height: 5), names: names) == [ids[1]])
        #expect(RubberBand.hits(CGRect(x: between, y: 20, width: 2 * pitch, height: 5), names: names) == [ids[1], ids[2]])
        // Above all pictures.
        #expect(RubberBand.hits(CGRect(x: 0, y: 0, width: 400, height: 10), names: names).isEmpty)
        // A name alone counts too.
        #expect(RubberBand.hits(CGRect(x: 0, y: 84, width: 400, height: 4), names: names) == Set(ids))
    }

    /// A drag can start between any two items, also when the shelf is full of long names.
    @Test func thereIsRoomForAFrameBetweenItems() {
        for name in ["a", String(repeating: "long name ", count: 9)] {
            let solid = ShelfTile.solid(name: name)
            #expect(solid.allSatisfy { $0.minX >= 0 && $0.maxX <= ShelfTile.width && $0.maxY <= 98 })
            #expect(!solid.contains { $0.contains(CGPoint(x: 4, y: 45)) || $0.contains(CGPoint(x: 68, y: 45)) })
            #expect(solid.contains { $0.contains(CGPoint(x: 36, y: 45)) } && solid.contains { $0.contains(CGPoint(x: 36, y: 86)) })
        }
    }

    @Test func modifiersKeepTheOldSelection() {
        let a = UUID(), b = UUID(), c = UUID()
        #expect(RubberBand.selection(under: [b, c], base: [], toggles: false) == [b, c])
        #expect(RubberBand.selection(under: [b, c], base: [a, b], toggles: false) == [a, b, c])
        #expect(RubberBand.selection(under: [b, c], base: [a, b], toggles: true) == [a, c])
    }

    @Test func theShelfScrollsOnlyOutsideItsEdges() {
        #expect(RubberBand.scrollStep(pointer: 50, visible: 0...100) == 0)
        #expect(RubberBand.scrollStep(pointer: 120, visible: 0...100) == 5)
        #expect(RubberBand.scrollStep(pointer: -20, visible: 0...100) == -5)
        #expect(RubberBand.scrollStep(pointer: 900, visible: 0...100) == 10)
    }

    @Test func thumbnailsAreKeptForTheNextStart() async throws {
        let desk = try Desk(), shelf = await desk.shelf()
        let file = try desk.file("page.txt", "Some text for a thumbnail")
        await shelf.take([.file(file)])?.value
        #expect(shelf.thumbnails[shelf.items[0].id] != nil)
        try await Task.sleep(for: .milliseconds(100))
        try FileManager.default.removeItem(at: file)
        let again = await desk.shelf()
        #expect(again.thumbnails[again.items[0].id] != nil && again.isMissing(again.items[0]))
    }
}

@MainActor
@Suite struct DragOutTests {
    /// Moving or deleting is never offered, whatever keys are held.
    @Test func onlyCopiesLeaveTheShelf() {
        let view = ShelfHandleView(), session = NSDraggingSession()
        #expect(view.draggingSession(session, sourceOperationMaskFor: .outsideApplication) == .copy)
        #expect(view.draggingSession(session, sourceOperationMaskFor: .withinApplication) == .copy)
        #expect(view.ignoreModifierKeys(for: session))
    }

    @Test func severalItemsLeaveTogetherWithoutMissingOnes() async throws {
        let desk = try Desk(), shelf = await desk.shelf(), gone = try desk.file("gone.txt")
        await shelf.take([.file(try desk.file("one.txt")), .file(gone), .text("a note"), .link(URL(string: "https://example.com/x")!)])?.value
        try FileManager.default.removeItem(at: gone)
        await shelf.look()
        shelf.selectAll()
        let items = ShelfHandleView.draggingItems(shelf.found(shelf.group(with: shelf.items[0].id)), thumbnails: shelf.thumbnails, around: CGRect(x: 0, y: 0, width: 58, height: 60))
        let board = NSPasteboard(name: .init("shelf-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects(items.compactMap { $0.item as? any NSPasteboardWriting })
        let out = board.pasteboardItems ?? []
        #expect(out.count == 3)
        #expect(out.first?.string(forType: .fileURL)?.hasSuffix("/one.txt") == true)
        #expect(out.dropFirst().first?.string(forType: .string) == "a note" && out.dropFirst().first?.string(forType: .fileURL)?.hasSuffix("/a%20note.txt") == true)
        #expect(out.last?.string(forType: .URL) == "https://example.com/x")
    }

    @Test func theMenuOffersWhatWorks() async throws {
        // Menus send their actions through the application object.
        _ = NSApplication.shared
        let desk = try Desk(), shelf = await desk.shelf()
        await shelf.take([.link(URL(string: "https://example.com/x")!)])?.value
        var sent: [AppAction] = []
        let id = shelf.items[0].id, menu = ShelfHandleView.menu(for: [id], in: shelf) { sent.append($0) }
        #expect(menu.items.filter(\.isEnabled).map(\.title).filter { !$0.isEmpty } == ["Open", "Copy", "Share…", "AirDrop…", "Carry in the Tray", "Remove from the Shelf"])
        #expect(menu.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.image != nil })
        menu.performActionForItem(at: menu.items.count - 1)
        #expect(sent == [.shelf(.remove([id]))])
    }
}

@MainActor
@Suite struct ShelfDropTests {
    private func pasteboard(_ objects: [any NSPasteboardWriting]) -> NSPasteboard {
        let board = NSPasteboard(name: .init("shelf-test-\(UUID().uuidString)"))
        board.clearContents()
        board.writeObjects(objects)
        return board
    }

    private func kinds(_ board: NSPasteboard) -> [String] {
        defer { board.releaseGlobally() }
        return ShelfDrop.pieces(on: board).map {
            switch $0 {
            case .file(let url): "file \(url.lastPathComponent)"
            case .promise: "promise"
            case .image(_, let type): "image \(type.identifier)"
            case .link(let url): "link \(url)"
            case .text(let text): "text \(text)"
            }
        }
    }

    private final class Writer: NSObject, NSFilePromiseProviderDelegate {
        func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String { "a.txt" }
        func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping ((any Error)?) -> Void) { completionHandler(nil) }
    }

    @Test func tellsKindsApartInOrder() {
        let image = NSPasteboardItem(), writer = Writer()
        image.setData(Data([1]), forType: .png)
        // Browsers send the address of a picture along with it.
        image.setString("https://example.com/a.png", forType: .URL)
        let board = pasteboard([URL(filePath: "/tmp/a b.txt") as NSURL, NSFilePromiseProvider(fileType: "public.plain-text", delegate: writer),
                                image, URL(string: "https://example.com/x")! as NSURL, "just words" as NSString, "https://example.com/typed" as NSString, "  " as NSString])
        #expect(kinds(board) == ["file a b.txt", "promise", "image public.png", "link https://example.com/x", "text just words", "link https://example.com/typed"])
    }

    @Test func onlyWebAddressesAreLinks() {
        #expect(ShelfDrop.link("https://example.com") != nil)
        for text in ["example.com", "see https://example.com", "javascript:alert(1)", "file:///etc/hosts", "https://"] { #expect(ShelfDrop.link(text) == nil) }
    }

    @Test func fileNamesAreSafe() {
        #expect(ShelfRules.fileName(from: "../../etc/passwd", extension: "txt", fallback: "Text") == "-..-etc-passwd.txt")
        #expect(ShelfRules.fileName(from: " \n ", extension: "txt", fallback: "Text") == "Text.txt")
        #expect(ShelfRules.fileName(from: "शाम की रोशनी", extension: "txt", fallback: "Text") == "शाम की रोशनी.txt")
        #expect(ShelfRules.fileName(from: String(repeating: "long ", count: 40), extension: "txt", fallback: "Text").count <= 44)
    }
}

@MainActor
@Suite struct AirDropTests {
    private func board(_ objects: [any NSPasteboardWriting]) -> NSPasteboard {
        let board = NSPasteboard(name: .init("shelf-test-\(UUID().uuidString)"))
        board.clearContents()
        board.writeObjects(objects)
        return board
    }

    @Test func filesAndLinksAreSentFromWhereTheyAre() async throws {
        let desk = try Desk(), shelf = await desk.shelf(), file = try desk.file("a.txt"), link = try #require(URL(string: "https://example.com/a"))
        var sent: [[URL]] = []
        let actions = ShelfActions(shelf: shelf) { sent.append($0); return true }
        #expect(actions.airDrop(from: board([file as NSURL, link as NSURL])))
        await desk.wait { !sent.isEmpty }
        #expect(sent == [[file, link]] && shelf.isEmpty)
    }

    @Test func textGoesOntoTheShelfFirst() async throws {
        let desk = try Desk(), shelf = await desk.shelf()
        var sent: [[URL]] = []
        let actions = ShelfActions(shelf: shelf) { sent.append($0); return true }
        #expect(actions.airDrop(from: board(["Call the plumber" as NSString])))
        await desk.wait { !sent.isEmpty }
        #expect(sent.count == 1 && sent.first?.count == 1 && shelf.items.count == 1)
        #expect(try String(contentsOf: #require(sent.first?.first), encoding: .utf8) == "Call the plumber")
    }

    @Test func nothingToSendIsRefused() async throws {
        let desk = try Desk(), shelf = await desk.shelf()
        #expect(!ShelfActions(shelf: shelf) { _ in true }.airDrop(from: board([])))
    }

    @Test func aFailureIsSaid() async throws {
        let desk = try Desk(), shelf = await desk.shelf()
        #expect(ShelfActions(shelf: shelf) { _ in false }.airDrop(from: board([try desk.file("a.txt") as NSURL])))
        await desk.wait { shelf.notice != nil }
        #expect(shelf.notice == "AirDrop is not available")
    }

    @Test func aClickSendsTheSelectionOrEverythingFound() async throws {
        let desk = try Desk(), shelf = await desk.shelf(), one = try desk.file("one.txt"), two = try desk.file("two.txt")
        await shelf.take([.file(one), .file(two)])?.value
        let ids = shelf.items.map(\.id)
        #expect(shelf.toShare == ids)
        shelf.click(ids[1], .plain)
        #expect(shelf.toShare == [ids[1]])
        shelf.clearSelection()
        try FileManager.default.removeItem(at: one)
        await shelf.look()
        #expect(shelf.toShare == [ids[1]])
    }
}

@MainActor
@Suite struct FileChangeTests {
    @Test func aNewNameReachesTheFileAndCanBeTakenBack() async throws {
        let desk = try Desk(), shelf = await desk.shelf(), file = try desk.file("draft.txt")
        await shelf.take([.file(file)])?.value
        let id = shelf.items[0].id
        shelf.startRenaming(id)
        #expect(shelf.draft == "draft" && shelf.row == .renaming(id))
        shelf.draft = "a/final"
        await shelf.finishRenaming()
        #expect(desk.exists(desk.user.appending(path: "a-final.txt")) && !desk.exists(file) && shelf.items[0].name == "a-final.txt")
        #expect(shelf.row == .actions && shelf.canUndo)
        await shelf.takeBack()
        #expect(desk.exists(file) && shelf.items[0].name == "draft.txt" && !shelf.canUndo)
        #expect(shelf.found([id]).first?.url.lastPathComponent == "draft.txt")
    }

    @Test func aTakenNameGetsANumber() async throws {
        let desk = try Desk(), shelf = await desk.shelf(), file = try desk.file("one.txt", "one"), other = try desk.file("two.txt", "two")
        await shelf.take([.file(file)])?.value
        #expect(await shelf.rename([shelf.items[0].id: "two.txt"]).isEmpty)
        #expect(try String(contentsOf: other, encoding: .utf8) == "two" && shelf.items[0].name == "two 2.txt")
        // Only large and small letters differ.
        #expect(await shelf.rename([shelf.items[0].id: "TWO 2.txt"]).isEmpty && shelf.items[0].name == "TWO 2.txt")
    }

    @Test func movesAndComesBack() async throws {
        let desk = try Desk(), shelf = await desk.shelf(), file = try desk.file("plan.txt"), folder = desk.user.appending(path: "Work")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await shelf.take([.file(file), .text("A note")])?.value
        await shelf.move(shelf.items.map(\.id), to: folder)
        #expect(desk.exists(folder.appending(path: "plan.txt")) && desk.exists(folder.appending(path: "A note.txt")) && !desk.exists(file))
        // The note is a file of the user now, so clearing the shelf leaves it.
        #expect(shelf.items.allSatisfy { !shelf.isOwn($0.id) } && shelf.notice == "Moved to Work")
        await shelf.takeBack()
        #expect(desk.exists(file) && !desk.exists(folder.appending(path: "plan.txt")) && shelf.isOwn(shelf.items[1].id) && desk.kept == ["A note.txt"])
    }

    @Test func theTrashGivesBack() async throws {
        let desk = try Desk(), shelf = await desk.shelf(), file = try desk.file("old \(UUID().uuidString).txt")
        await shelf.take([.file(file)])?.value
        await shelf.trash(shelf.items.map(\.id))
        #expect(!desk.exists(file) && shelf.items.isEmpty && shelf.canUndo)
        await shelf.takeBack()
        #expect(desk.exists(file) && shelf.items.map(\.name) == [file.lastPathComponent])
    }

    /// Undo right after the Trash, while the file is still on its way: not the older new name, and not nothing.
    @Test func undoWaitsForTheChangeThatRuns() async throws {
        let desk = try Desk(), shelf = await desk.shelf(), file = try desk.file("first.txt"), other = try desk.file("quick \(UUID().uuidString).txt")
        await shelf.take([.file(file), .file(other)])?.value
        let first = try #require(shelf.items.first { $0.name == "first.txt" }), second = try #require(shelf.items.first { $0.name != "first.txt" })
        await shelf.rename([first.id: "second.txt"])
        let trashing = Task { await shelf.trash([second.id]) }, taking = Task { await shelf.takeBack() }
        await trashing.value
        await taking.value
        #expect(desk.exists(other) && desk.exists(desk.user.appending(path: "second.txt")) && shelf.items.count == 2)
    }

    @Test func savesCopiesAndMakesFolders() async throws {
        let desk = try Desk(), shelf = await desk.shelf(), file = try desk.file("a.txt"), target = desk.user.appending(path: "Downloads")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        await shelf.take([.file(file), .link(URL(string: "https://example.com")!)])?.value
        for _ in 0..<2 { await shelf.copy(shelf.items.map(\.id), to: target) }
        #expect(desk.exists(file) && desk.exists(target.appending(path: "a.txt")) && desk.exists(target.appending(path: "a 2.txt")))
        await shelf.newFolder(shelf.items.map(\.id))
        let folder = try #require(shelf.found([shelf.items[0].id]).first)
        #expect(folder.item.name == "New Folder" && desk.exists(folder.url.appending(path: "a.txt")) && shelf.row == .renaming(folder.item.id))
        shelf.draft = "Trip"
        await shelf.finishRenaming()
        #expect(shelf.items[0].name == "Trip" && !shelf.isMissing(shelf.items[0]))
    }

    @Test func tellsSizeAndDimensions() async throws {
        let desk = try Desk(), shelf = await desk.shelf()
        let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        let url = desk.user.appending(path: "p.png")
        try #require(picture?.representation(using: .png, properties: [:])).write(to: url)
        await shelf.take([.file(url), .file(try desk.file("seven.txt", "1234567"))])?.value
        #expect(shelf.items[0].pixels == [320, 200] && shelf.items[0].detail.hasSuffix("320 × 200") && shelf.items[1].detail == "7 bytes")
        #expect(ShelfRules.newName("  ", for: "a.txt") == nil && ShelfRules.newName(".x", for: "a.txt") == nil && ShelfRules.newName("b.TXT", for: "a.txt") == "b.TXT")
    }

    @Test func findingsAreCopiedOpenedOrKept() async throws {
        let desk = try Desk(), shelf = await desk.shelf(), board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let actions = ShelfActions(shelf: shelf, pasteboard: board) { _ in true }
        shelf.showFinding(.init(text: "WIFI:S:home;;", isCode: true))
        #expect(ShelfStore.Finding(text: "file:///etc/passwd", isCode: true).link == nil && ShelfStore.Finding(text: "https://example.com/a", isCode: true).link != nil)
        actions.perform(.useFinding(.copy))
        #expect(board.string(forType: .string) == "WIFI:S:home;;" && shelf.row == .actions)
        shelf.showFinding(.init(text: "https://example.com/a", isCode: true))
        actions.perform(.useFinding(.keep))
        await desk.wait { shelf.items.count == 1 }
        #expect(shelf.items.first?.isLink == true)
    }

    @Test func theTrayCarriesWhatIsOnTheShelf() async throws {
        let desk = try Desk(), shelf = await desk.shelf(), tray = TrayStore(shelf: shelf)
        await shelf.take([.file(try desk.file("1.txt")), .file(try desk.file("2.txt"))])?.value
        let ids = shelf.items.map(\.id)
        tray.perform(.show([ids[0], UUID()]))
        tray.perform(.expand(true))
        #expect(tray.items.map(\.id) == [ids[0]] && !tray.isExpanded && tray.landings == 1)
        tray.perform(.show(ids))
        tray.perform(.expand(true))
        #expect(tray.items.map(\.id) == [ids[1], ids[0]] && tray.isExpanded)
        shelf.remove([ids[1]])
        #expect(tray.items.map(\.id) == [ids[0]])
        tray.perform(.remove(ids[0]))
        #expect(tray.isEmpty && shelf.items.count == 1)
    }
}

@MainActor @Suite struct ArrivalTests {
    private let now = Date(timeIntervalSince1970: 0x6b374b4f)

    @Test func onlyWhatAirDropHasJustBrought() {
        #expect(ArrivalWatcher.isAirDrop("0081;6b374b4f;sharingd;1D2C", now: now))
        #expect(!ArrivalWatcher.isAirDrop("0081;6b374b4f;Safari;1D2C", now: now))
        // An old file that was moved into the folder.
        #expect(!ArrivalWatcher.isAirDrop("0081;6b370b4f;sharingd;1D2C", now: now))
        #expect(!ArrivalWatcher.isAirDrop("sharingd", now: now) && !ArrivalWatcher.isAirDrop("0081;;sharingd;", now: now) && !ArrivalWatcher.isAirDrop("", now: now))
    }

    private func bring(_ name: String, to folder: URL, by program: String?) throws {
        let url = folder.appending(path: name)
        try Data("content".utf8).write(to: url)
        guard let program else { return }
        let note = "0081;\(String(Int(Date.now.timeIntervalSince1970), radix: 16));\(program);1D2C"
        #expect(note.withCString { setxattr(url.path, ArrivalWatcher.attribute, $0, strlen($0), 0, 0) } == 0)
    }

    @Test func tellsWhatHasCome() async throws {
        let desk = try Desk()
        try bring("old.txt", to: desk.user, by: "sharingd")
        var arrived: [String] = []
        let watcher = ArrivalWatcher(folder: desk.user) { arrived += $0.map(\.lastPathComponent) }
        watcher.setOn(true)
        for _ in 0..<500 where !watcher.isWatching { try await Task.sleep(for: .milliseconds(10)) }
        #expect(watcher.isWatching)
        try bring("browser.txt", to: desk.user, by: "Safari")
        try bring("photo.txt", to: desk.user, by: "sharingd")
        for _ in 0..<300 where arrived.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(arrived == ["photo.txt"] && watcher.isAllowed)
        // A new name is no arrival.
        try FileManager.default.moveItem(at: desk.user.appending(path: "photo.txt"), to: desk.user.appending(path: "holiday.txt"))
        try await Task.sleep(for: .milliseconds(900))
        #expect(arrived == ["photo.txt"])
        watcher.setOn(false)
        try bring("late.txt", to: desk.user, by: "sharingd")
        try await Task.sleep(for: .milliseconds(700))
        #expect(arrived == ["photo.txt"])
    }

    @Test func aFolderThatCannotBeRead() async throws {
        let watcher = ArrivalWatcher(folder: URL(filePath: "/nowhere-\(UUID().uuidString)")) { _ in }
        watcher.setOn(true)
        for _ in 0..<100 where watcher.isAllowed { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!watcher.isAllowed)
    }

    @Test func theWaveGathersBurstsAndIsGone() {
        let moments = stride(from: 0, through: WaveMoment.length, by: 1.0 / 120).map(WaveMoment.init)
        let first = moments[0], last = WaveMoment(at: WaveMoment.length)
        for end in [first, last] { #expect(end.glow == 0 && end.colour == 0 && end.milk == 0 && end.haze == 0 && end.rim == 0) }
        // Nothing white before the burst, and nearly white right after it.
        #expect(WaveMoment(at: WaveMoment.burst - 0.01).milk == 0 && WaveMoment(at: WaveMoment.burst + 0.05).milk > 0.9)
        for (one, next) in zip(moments, moments.dropFirst()) {
            #expect(next.front >= one.front - 1e-9)
            // No jolts: the rainbow turns round smoothly.
            #expect(abs(next.rainbow - one.rainbow) < 0.04 && abs(next.colour - one.colour) < 0.06 && abs(next.haze - one.haze) < 0.06)
        }
    }

    @Test func theShaderCompiles() { #expect(WaveRenderer.shared != nil) }

    /// Files that came must reach the tray, also when the next ones push their light aside.
    @Test func nothingThatCameGetsLost() async throws {
        let context = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let picture = try #require(context.makeImage()), light = ArrivalLight()
        var landed: [Int] = []
        light.play([picture], to: .zero) { landed.append(1) }
        light.play([picture], to: .zero) { landed.append(2) }
        light.close()
        #expect(landed == [1, 2])
    }
}
