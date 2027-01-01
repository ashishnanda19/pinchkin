import Foundation

/// JSON that keeps the order of its keys and the spelling of its values. The settings of the coding agents belong to the
/// user and to other programs, so a change of ours must not rearrange the rest of the file.
indirect enum KeptJSON: Equatable {
    case object([(key: String, value: KeptJSON)])
    case list([KeptJSON])
    /// A string with its quotes, a number, true, false or null, exactly as it was written.
    case plain(String)

    struct Unreadable: Error {}

    static func == (a: Self, b: Self) -> Bool { a.text() == b.text() }

    static func string(_ text: String) -> Self {
        let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return .plain(data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\"")
    }

    var stringValue: String? {
        guard case .plain(let raw) = self, raw.hasPrefix("\"") else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed) as? String
    }

    var items: [KeptJSON]? { if case .list(let items) = self { items } else { nil } }

    subscript(key: String) -> KeptJSON? {
        get { if case .object(let pairs) = self { pairs.last { $0.key == key }?.value } else { nil } }
        set {
            guard case .object(var pairs) = self else { return }
            let place = pairs.lastIndex { $0.key == key }
            switch (place, newValue) {
            case (let place?, let new?): pairs[place].value = new
            case (let place?, nil): pairs.remove(at: place)
            case (nil, let new?): pairs.append((key, new))
            case (nil, nil): break
            }
            self = .object(pairs)
        }
    }

    // MARK: Reading

    init(_ data: Data) throws {
        // The system's own reader decides what is valid. Ours then only has to keep the order.
        _ = try JSONSerialization.jsonObject(with: data)
        var reader = Reader(bytes: Array(data))
        self = try reader.value()
    }

    private struct Reader {
        let bytes: [UInt8]
        var place = 0

        mutating func skip() { while place < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[place]) { place += 1 } }

        mutating func next(is wanted: Character) -> Bool {
            skip()
            guard place < bytes.count, bytes[place] == wanted.asciiValue else { return false }
            place += 1
            return true
        }

        mutating func value() throws -> KeptJSON {
            if next(is: "{") {
                var pairs: [(key: String, value: KeptJSON)] = []
                while !next(is: "}") {
                    guard let key = try raw().stringValue, next(is: ":") else { throw Unreadable() }
                    pairs.append((key, try value()))
                    _ = next(is: ",")
                }
                return .object(pairs)
            }
            if next(is: "[") {
                var items: [KeptJSON] = []
                while !next(is: "]") {
                    items.append(try value())
                    _ = next(is: ",")
                }
                return .list(items)
            }
            return try raw()
        }

        mutating func raw() throws -> KeptJSON {
            skip()
            let start = place
            guard start < bytes.count else { throw Unreadable() }
            if bytes[start] == UInt8(ascii: "\"") {
                place += 1
                while place < bytes.count, bytes[place] != UInt8(ascii: "\"") { place += bytes[place] == UInt8(ascii: "\\") ? 2 : 1 }
                place += 1
            } else {
                while place < bytes.count, !",]} \t\r\n".utf8.contains(bytes[place]) { place += 1 }
            }
            guard place > start, place <= bytes.count, let text = String(bytes: bytes[start..<place], encoding: .utf8) else { throw Unreadable() }
            return .plain(text)
        }
    }

    // MARK: Writing

    func text(indent: Int = 0) -> String {
        let inner = String(repeating: " ", count: indent + 2), outer = String(repeating: " ", count: indent)
        switch self {
        case .plain(let raw): return raw
        case .list(let items):
            return items.isEmpty ? "[]" : "[\n" + items.map { inner + $0.text(indent: indent + 2) }.joined(separator: ",\n") + "\n\(outer)]"
        case .object(let pairs):
            return pairs.isEmpty ? "{}" : "{\n" + pairs.map { "\(inner)\(KeptJSON.string($0.key).text()): \($0.value.text(indent: indent + 2))" }.joined(separator: ",\n") + "\n\(outer)}"
        }
    }
}
