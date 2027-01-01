import AppKit
import UniformTypeIdentifiers

/// What a drag carries, read item by item.
enum ShelfDrop {
    enum Piece {
        case file(URL)
        /// A file that the other app writes only when asked, such as an attachment in Mail.
        case promise(NSFilePromiseReceiver)
        case image(Data, UTType)
        case link(URL)
        case text(String)
    }

    @MainActor static let types: [NSPasteboard.PasteboardType] =
        [.fileURL, .URL, .string, .png, .tiff] + [UTType.jpeg, .gif, .heic, .webP].map { .init($0.identifier) }
        + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }

    /// Takes the most complete form of each item: a file before a promise, then image data, a link, and plain text.
    @MainActor
    static func pieces(on pasteboard: NSPasteboard) -> [Piece] {
        let promiseTypes = Set(NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        var promises = (pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? [])[...]
        var pieces: [Piece] = []
        for item in pasteboard.pasteboardItems ?? [] {
            // Taken in step with the items, also for an item that turns out to have a real file.
            let promise = promiseTypes.isDisjoint(with: item.types) ? nil : promises.popFirst()
            if let url = item.string(forType: .fileURL).flatMap(URL.init(string:)), url.isFileURL {
                pieces.append(.file(url.standardizedFileURL))
            } else if let promise {
                pieces.append(.promise(promise))
            } else if let type = item.types.compactMap({ UTType($0.rawValue) }).first(where: { $0.conforms(to: .image) }), let data = item.data(forType: .init(type.identifier)) {
                pieces.append(.image(data, type))
            } else if let url = (item.string(forType: .URL) ?? item.string(forType: .string)).flatMap(link) {
                pieces.append(.link(url))
            } else if let text = item.string(forType: .string), !text.allSatisfy(\.isWhitespace) {
                pieces.append(.text(text))
            }
        }
        return pieces
    }

    /// Only complete web addresses count as links. Other text stays text.
    static func link(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil else { return nil }
        return url
    }
}
