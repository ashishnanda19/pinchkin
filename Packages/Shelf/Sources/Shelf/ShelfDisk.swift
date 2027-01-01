import Core
import CoreGraphics
import Foundation
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// All disk work of the shelf, away from the main thread: macOS may stop a file access to ask the user for permission.
/// It deletes only inside its own folder. Files of the user are never written or deleted. They are moved, renamed or put into the
/// Trash only when the user chooses exactly that, and each of these can be taken back.
actor ShelfDisk {
    struct Place: Equatable, Sendable {
        /// nil when the original is gone, in the Trash, or on a disk that is not connected.
        var url: URL?
        /// The item with a new bookmark or name, if the file was moved or renamed.
        var updated: ShelfItem?
    }

    private let list: URL
    private let folder: URL
    private var savedRevision = 0

    /// `list` remembers the items. `folder` belongs to the shelf alone and holds saved drops and thumbnails.
    init(list: URL, folder: URL) { (self.list, self.folder) = (list, folder) }

    private var files: URL { folder.appending(path: "files") }
    private var thumbnails: URL { folder.appending(path: "thumbnails") }
    /// Where other apps write promised files, before they become items.
    nonisolated var incoming: URL { folder.appending(path: "incoming") }

    private func home(of id: UUID) -> URL { files.appending(path: id.uuidString) }
    private func thumbnailFile(_ id: UUID) -> URL { thumbnails.appending(path: id.uuidString + ".png") }

    // MARK: List

    /// Also clears what an interrupted run left behind in the shelf's own folder.
    func load() -> [ShelfItem] {
        guard let data = try? Data(contentsOf: list) else { return [] }
        do {
            let items = try JSONDecoder().decode([ShelfItem].self, from: data)
            sweep(keeping: Set(items.map(\.id.uuidString)))
            return items
        } catch {
            // Kept, so nothing is lost by the next save.
            Log.shelf.error("the shelf's list is unreadable and was set aside")
            let aside = list.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: list, to: aside)
            return []
        }
    }

    /// Saves can arrive out of order; an older one is ignored.
    func save(_ items: [ShelfItem], revision: Int) {
        guard revision > savedRevision else { return }
        savedRevision = revision
        do {
            try FileManager.default.createDirectory(at: list.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: list, options: .atomic)
        } catch { Log.shelf.error("the shelf's list could not be saved: \((error as NSError).code)") }
    }

    private func sweep(keeping ids: Set<String>) {
        try? FileManager.default.removeItem(at: incoming)
        for place in [files, thumbnails] {
            for entry in (try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? []
            where !ids.contains(entry.deletingPathExtension().lastPathComponent) { try? FileManager.default.removeItem(at: entry) }
        }
    }

    // MARK: Items

    func item(forFile url: URL, now: Date) throws -> ShelfItem {
        ShelfItem(content: .file(bookmark: try url.bookmarkData()), name: url.lastPathComponent, addedAt: now)
    }

    /// Keeps dropped text or image data that has no file.
    func item(saving data: Data, name: String, now: Date) throws -> ShelfItem {
        let id = UUID()
        try FileManager.default.createDirectory(at: home(of: id), withIntermediateDirectories: true)
        try data.write(to: home(of: id).appending(path: name), options: .atomic)
        return ShelfItem(id: id, content: .saved(name: name), name: name, addedAt: now)
    }

    /// Takes over a file that another app has just written into `incoming`.
    func item(adopting url: URL, now: Date) throws -> ShelfItem {
        guard url.standardizedFileURL.path.hasPrefix(incoming.standardizedFileURL.path + "/") else { throw CocoaError(.fileWriteNoPermission) }
        let id = UUID(), name = url.lastPathComponent
        try FileManager.default.createDirectory(at: home(of: id), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: home(of: id).appending(path: name))
        return ShelfItem(id: id, content: .saved(name: name), name: name, addedAt: now)
    }

    func place(of item: ShelfItem) -> Place {
        switch item.content {
        case .link(let url): return Place(url: url)
        case .saved(let name):
            let url = home(of: item.id).appending(path: name)
            return Place(url: FileManager.default.fileExists(atPath: url.path) ? url : nil)
        case .file(let bookmark):
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale),
                  FileManager.default.fileExists(atPath: url.path), !url.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) else { return Place() }
            guard isStale || url.lastPathComponent != item.name else { return Place(url: url) }
            var new = item
            new.name = url.lastPathComponent
            if let fresh = try? url.bookmarkData() { new.content = .file(bookmark: fresh) }
            return Place(url: url, updated: new == item ? nil : new)
        }
    }

    /// Deletes the shelf's own copy and thumbnail. For a file of the user there is no copy, and the original is not touched.
    func forget(_ item: ShelfItem) {
        try? FileManager.default.removeItem(at: home(of: item.id))
        try? FileManager.default.removeItem(at: thumbnailFile(item.id))
    }

    // MARK: Files of the user

    /// A file that has changed its place. `old` is nil if only the shelf had it before.
    struct Moved: Equatable, Sendable {
        let item: ShelfItem
        let old: URL
        let new: URL
    }

    /// The same name with a number, if there is already something.
    private func free(_ name: String, in folder: URL) -> URL {
        let stem = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
        var url = folder.appending(path: name), count = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "\(stem) \(count)" + (ending.isEmpty ? "" : "." + ending))
            count += 1
        }
        return url
    }

    func move(_ item: ShelfItem, at url: URL, to folder: URL) throws -> Moved {
        guard url.deletingLastPathComponent().standardizedFileURL.path != folder.standardizedFileURL.path else { return Moved(item: item, old: url, new: url) }
        let target = free(url.lastPathComponent, in: folder)
        try FileManager.default.moveItem(at: url, to: target)
        return Moved(item: try following(item, to: target), old: url, new: target)
    }

    func rename(_ item: ShelfItem, at url: URL, to name: String) throws -> Moved {
        guard name != url.lastPathComponent else { return Moved(item: item, old: url, new: url) }
        let folder = url.deletingLastPathComponent()
        // "a.txt" to "A.txt" is the same file for macOS.
        let target = name.lowercased() == url.lastPathComponent.lowercased() ? folder.appending(path: name) : free(name, in: folder)
        try FileManager.default.moveItem(at: url, to: target)
        return Moved(item: try following(item, to: target), old: url, new: target)
    }

    /// Back to where it was. Nothing that lies there now is overwritten.
    func takeBack(_ moved: Moved) throws -> ShelfItem {
        try FileManager.default.createDirectory(at: moved.old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: moved.new, to: moved.old)
        return try following(moved.item, to: moved.old)
    }

    func trash(_ item: ShelfItem, at url: URL) throws -> Moved {
        var place: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &place)
        return Moved(item: item, old: url, new: place.map { $0 as URL } ?? url)
    }

    func copy(_ urls: [URL], to folder: URL) throws -> [URL] {
        try urls.map { url in
            let target = free(url.lastPathComponent, in: folder)
            try FileManager.default.copyItem(at: url, to: target)
            return target
        }
    }

    /// A new folder in `incoming`, with copies.
    func folder(_ name: String, with urls: [URL]) throws -> URL {
        let folder = incoming.appending(path: UUID().uuidString).appending(path: name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try copy(urls, to: folder)
        return folder
    }

    private func following(_ item: ShelfItem, to url: URL) throws -> ShelfItem {
        var new = item
        new.name = url.lastPathComponent
        // Something that only the shelf had is a file of the user once it has left the shelf's folder.
        new.content = url.standardizedFileURL.path.hasPrefix(home(of: item.id).standardizedFileURL.path + "/") ? .saved(name: url.lastPathComponent) : .file(bookmark: try url.bookmarkData())
        return new
    }

    /// Size, and for pictures width and height as they are seen.
    func facts(of url: URL) -> (bytes: Int?, pixels: [Int]?) {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentTypeKey])
        guard values?.isDirectory != true else { return (nil, nil) }
        guard values?.contentType?.conforms(to: .image) == true, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let known = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [CFString: Any],
              let width = known[kCGImagePropertyPixelWidth] as? Int, let height = known[kCGImagePropertyPixelHeight] as? Int else { return (values?.fileSize, nil) }
        return (values?.fileSize, (known[kCGImagePropertyOrientation] as? Int ?? 1) > 4 ? [height, width] : [width, height])
    }

    // MARK: Thumbnails

    /// Made once, when the item arrives. Later the stored picture is used, because reading the file again after a
    /// restart could make macOS ask for permission.
    func thumbnail(of id: UUID, url: URL?, side: CGFloat) async -> CGImage? {
        if let source = CGImageSourceCreateWithURL(thumbnailFile(id) as CFURL, nil) { return CGImageSourceCreateImageAtIndex(source, 0, nil) }
        guard let url else { return nil }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: 2, representationTypes: .all)
        // With the frame, page corner or shadow that the Finder gives this kind of file.
        request.iconMode = true
        guard let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage else { return nil }
        try? FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        if let target = CGImageDestinationCreateWithURL(thumbnailFile(id) as CFURL, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(target, image, nil)
            CGImageDestinationFinalize(target)
        }
        return image
    }
}
