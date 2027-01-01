import Core
import Foundation

/// One thing on the shelf. A file stays where it is: only a bookmark to it is kept.
struct ShelfItem: Identifiable, Codable, Equatable, Sendable {
    enum Content: Codable, Equatable, Sendable {
        case file(bookmark: Data)
        /// Something that was dropped without a file. It lives in the shelf's own folder under this name.
        case saved(name: String)
        case link(URL)
    }

    let id: UUID
    var content: Content
    var name: String
    var addedAt: Date
    /// Read once when the item arrives. Asking the file again later could make macOS ask for permission.
    var bytes: Int?
    var pixels: [Int]?

    init(id: UUID = UUID(), content: Content, name: String, addedAt: Date) {
        (self.id, self.content, self.name, self.addedAt) = (id, content, name, addedAt)
    }

    /// "309 KB · 1280 × 853"
    var detail: String {
        if isLink { return "Link" }
        return [size, dimensions ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var size: String { isLink ? "Link" : bytes.map { ShelfRules.size($0) } ?? "" }
    var dimensions: String? { pixels.flatMap { $0.count == 2 ? "\($0[0]) × \($0[1])" : nil } }

    var isLink: Bool { if case .link = content { true } else { false } }
}

enum ShelfRules {
    static let limit = 50

    static func size(_ bytes: Int) -> String { Int64(bytes).formatted(.byteCount(style: .file, spellsOutZero: false)) }

    /// What the user typed, as a name. The ending stays if it was left out. nil if nothing is left.
    static func newName(_ typed: String, for old: String) -> String? {
        let name = typed.replacing(/[\/:\x00-\x1F]/, with: "-").trimmingCharacters(in: .whitespacesAndNewlines), ending = (old as NSString).pathExtension
        guard !name.isEmpty, !name.hasPrefix(".") else { return nil }
        return ending.isEmpty || (name as NSString).pathExtension.lowercased() == ending.lowercased() ? name : name + "." + ending
    }

    static func isExpired(_ item: ShelfItem, expiry: ShelfExpiry, now: Date) -> Bool {
        guard let life = expiry.seconds else { return false }
        return now.timeIntervalSince(item.addedAt) >= life
    }

    /// When the next item is due to leave.
    static func nextExpiry(of items: [ShelfItem], expiry: ShelfExpiry) -> Date? {
        guard let life = expiry.seconds else { return nil }
        return items.map(\.addedAt).min()?.addingTimeInterval(life)
    }

    /// A name that is safe as a file name, made from the start of a text.
    static func fileName(from text: String, extension ending: String, fallback: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace).prefix(8).joined(separator: " ")
        let safe = words.replacing(/[\/:\\\x00-\x1F]/, with: "-").trimmingPrefix(while: { $0 == "." }).prefix(40).trimmingCharacters(in: .whitespaces)
        return (safe.isEmpty ? fallback : safe) + "." + ending
    }
}
