import Core
import Foundation

/// Reads the word times in LRCLIB's `lyricsfile` (version 1.0). It is YAML, but always in the same narrow layout:
///
///     lines:
///     - text: Two words
///       start_ms: 1000
///       words:
///       - text: 'Two '
///         start_ms: 1000
///
/// Anything outside that layout gives nil, and the times per line are used instead.
enum LyricsfileParser {
    static func parse(_ text: String) -> [LyricLine]? {
        struct Piece { var text: String; var start: TimeInterval? }
        struct Line { var text: String; var start: TimeInterval?; var pieces: [Piece] = [] }
        var lines: [Line] = [], isInside = false
        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            if !raw.hasPrefix(" "), !raw.hasPrefix("- ") {
                isInside = raw == "lines:"
                continue
            }
            guard isInside else { continue }
            if let value = raw.value(after: "- text:") {
                guard let text = scalar(value) else { return nil }
                lines.append(Line(text: text))
            } else if let value = raw.value(after: "  start_ms:") {
                guard !lines.isEmpty, let ms = Double(value) else { return nil }
                lines[lines.count - 1].start = ms / 1000
            } else if let value = raw.value(after: "  - text:") {
                guard !lines.isEmpty, let text = scalar(value) else { return nil }
                lines[lines.count - 1].pieces.append(Piece(text: text))
            } else if let value = raw.value(after: "    start_ms:") {
                guard let line = lines.indices.last, let piece = lines[line].pieces.indices.last, let ms = Double(value) else { return nil }
                lines[line].pieces[piece].start = ms / 1000
            } else if raw != "  words:", raw.value(after: "  end_ms:") == nil, raw.value(after: "    end_ms:") == nil, raw != "  words: []" {
                return nil
            }
        }
        var result: [LyricLine] = []
        for line in lines {
            guard let start = line.start else { return nil }
            // Pieces can be syllables. A word ends where a piece ends with a space.
            var words: [LyricWord] = [], isOpen = false
            for piece in line.pieces {
                guard let start = piece.start else { return nil }
                let text = piece.text.trimmingCharacters(in: .whitespaces)
                if isOpen, let last = words.last, piece.text.first?.isWhitespace != true {
                    words[words.count - 1] = LyricWord(time: last.time, text: last.text + text)
                } else if !text.isEmpty { words.append(LyricWord(time: start, text: text)) }
                isOpen = !text.isEmpty && piece.text.last?.isWhitespace != true
            }
            result.append(LyricLine(time: start, text: line.text, words: words))
        }
        return result.isEmpty ? nil : result.sorted { $0.time < $1.time }
    }

    /// A YAML value on one line: plain, 'single quoted' or "double quoted".
    private static func scalar(_ value: String) -> String? {
        guard let quote = value.first, quote == "'" || quote == "\"" else {
            // `|` and `>` start text over several lines, which this layout never uses here.
            return value.first == "|" || value.first == ">" ? nil : value
        }
        guard value.count >= 2, value.last == quote else { return nil }
        if quote == "'" { return String(value.dropFirst().dropLast()).replacing("''", with: "'") }
        // YAML's double quotes allow what JSON's do, for all that appears in lyrics.
        return try? JSONDecoder().decode(String.self, from: Data(value.utf8))
    }
}

private extension Substring {
    func value(after key: String) -> String? {
        hasPrefix(key) ? dropFirst(key.count).trimmingCharacters(in: .whitespaces) : nil
    }
}
