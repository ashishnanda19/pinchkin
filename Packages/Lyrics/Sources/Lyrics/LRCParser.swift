import Core
import Foundation

/// Reads LRC, the common format for lyrics with a time per line.
enum LRCParser {
    /// Lines in order of time. An empty text marks an instrumental gap. Metadata tags such as `[ar:...]` are skipped.
    static func parse(_ text: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = raw[...], times: [TimeInterval] = []
            while let first = rest.first {
                if first.isWhitespace { rest = rest.dropFirst(); continue }
                guard first == "[", let end = rest.firstIndex(of: "]"), let time = time(rest[rest.index(after: rest.startIndex)..<end]) else { break }
                times.append(time)
                rest = rest[rest.index(after: end)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            lines += times.map { LyricLine(time: $0, text: words) }
        }
        return lines.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
    }

    /// `mm:ss`, `mm:ss.xx` or `mm:ss:xx`.
    private static func time(_ stamp: Substring) -> TimeInterval? {
        guard let colon = stamp.firstIndex(of: ":") else { return nil }
        let minutes = stamp[..<colon], seconds = stamp[stamp.index(after: colon)...].replacing(":", with: ".")
        guard !minutes.isEmpty, (minutes + seconds).allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              let m = Double(minutes), let s = Double(seconds) else { return nil }
        return m * 60 + s
    }
}
