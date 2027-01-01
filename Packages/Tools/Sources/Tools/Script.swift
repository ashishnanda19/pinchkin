import AppKit

/// A text for the prompter, broken into lines that fit, with a time for every word.
struct Script: Equatable {
    struct Line: Equatable {
        let words: [String]
        /// Number of its first word in the whole text.
        let first: Int
    }

    let lines: [Line]
    /// Seconds from the start to the beginning of each word, and to the end.
    let starts: [Double]

    var wordCount: Int { starts.count - 1 }
    var duration: Double { starts.last ?? 0 }

    /// `measure` gives the width of a text in the prompter's font.
    init(_ text: String, speed: Int, width: CGFloat, measure: (String) -> CGFloat) {
        var lines: [Line] = [], weights: [Double] = []
        for paragraph in text.split(whereSeparator: \.isNewline) {
            var line: [String] = []
            for word in paragraph.split(whereSeparator: \.isWhitespace).map(String.init) {
                if !line.isEmpty, measure((line + [word]).joined(separator: " ")) > width {
                    lines.append(Line(words: line, first: weights.count - line.count))
                    line = []
                }
                line.append(word)
                // A long word takes longer, and a speaker breathes after a sentence.
                let pause = word.last.map { ".!?…".contains($0) ? 5.0 : ",;:".contains($0) ? 2.0 : 0 } ?? 0
                weights.append(Double(word.count) + 2.5 + pause)
            }
            if !line.isEmpty { lines.append(Line(words: line, first: weights.count - line.count)) }
        }
        self.lines = lines
        // Spread over the time that this many words take at this speed.
        let total = Double(weights.count) * 60 / Double(max(speed, 1)), sum = max(weights.reduce(0, +), 1)
        var starts = [0.0]
        for weight in weights { starts.append((starts.last ?? 0) + weight / sum * total) }
        self.starts = starts
    }

    func word(at time: Double) -> Int {
        guard wordCount > 0 else { return 0 }
        return max((starts.firstIndex { $0 > time } ?? starts.count) - 1, 0)
    }

    func line(ofWord word: Int) -> Int { max((lines.firstIndex { $0.first > word } ?? lines.count) - 1, 0) }
}
