import Core
import Foundation

struct StageWord: Equatable, Sendable {
    let text: String
    let start: TimeInterval
    /// Set for the three dots of a long gap: when the next word is due.
    var pauseEnd: TimeInterval?
}

/// Where a word is and how it looks. Lengths are fractions of the screen height, up is positive.
struct WordPose: Equatable, Sendable {
    var x = 0.0
    var y = 0.0
    var scale = 1.0
    var opacity = 1.0
    /// 0 is the sharp word, 1 its stretched blur.
    var streak = 0.0
    /// Degrees.
    var turn = 0.0
}

struct WordKey: Equatable, Sendable {
    let time: TimeInterval
    let pose: WordPose
}

enum WordTimeline {
    /// Movement starts this long before the word is due.
    static let lead: TimeInterval = 0.15
    /// How fast the first words arrive in the distance, where no earlier word sets the pace.
    static let arrivalPace: TimeInterval = 0.7
    /// Seconds per unit of `weight`, for songs with too few lines to tell. The middle of 13 songs.
    static let typicalPace = 0.11
    static let slowestLine = 1.5, lastWordShare = 1.5
    /// A word leaves after this long even if no other word follows.
    static let longestStay: TimeInterval = 2.4
    /// Words that wait in the distance behind the current one.
    static let waiting = 3

    /// Words closer together than this share one step, or they would only flicker.
    static let shortestStep: TimeInterval = 0.2
    /// A silence longer than this shows three dots.
    static let longGap: TimeInterval = 5

    /// Uses the time of each word where it is known. Otherwise a line's words share its time by their length, at the pace of the song.
    /// Only whole words move: splitting further would break scripts like Devanagari.
    static func words(from lines: [LyricLine]) -> [StageWord] {
        let sorted = lines.sorted { $0.time < $1.time }
        let pace = pace(of: sorted)
        let words = sorted.indices.flatMap { i in
            sorted[i].words.isEmpty ? estimated(sorted[i], until: sorted[safe: i + 1]?.time, pace: pace) : grouped(sorted[i].words)
        }
        return withPauses(words.sorted { $0.start < $1.start })
    }

    /// How long a word is likely to be sung, in no particular unit. Very long words are not sung as slowly as they are written.
    private static func weight(_ word: Substring) -> Double { Double(min(word.count, 9)) + 3 }

    /// Seconds per unit of weight between the lines of this song. The middle value, so breaks between verses do not count.
    static func pace(of lines: [LyricLine]) -> Double {
        let paces = zip(lines, lines.dropFirst()).compactMap { line, next -> Double? in
            let total = line.text.split(whereSeparator: \.isWhitespace).map(weight).reduce(0, +)
            return total > 0 && next.time > line.time ? (next.time - line.time) / total : nil
        }.sorted()
        return paces.count < 4 ? typicalPace : paces[paces.count / 2]
    }

    /// Spreads a line's words up to the next line. A line far slower than the song usually is has a break after its words.
    /// `slowestLine` and `lastWordShare` gave the smallest errors that rarely run ahead of the singer, on songs with known word times.
    private static func estimated(_ line: LyricLine, until next: TimeInterval?, pace: Double) -> [StageWord] {
        let parts = line.text.split(whereSeparator: \.isWhitespace)
        guard !parts.isEmpty else { return [] }
        var weights = parts.map(weight)
        let slowest = slowestLine * pace * weights.reduce(0, +)
        let length = min(next.map { ($0 - line.time) * 0.94 } ?? slowest, slowest)
        // Singers hold the last word.
        weights[weights.count - 1] *= lastWordShare
        let total = weights.reduce(0, +)
        var time = line.time
        return zip(parts, weights).map { part, weight in
            defer { time += length * weight / total }
            return StageWord(text: String(part), start: time)
        }
    }

    private static func grouped(_ words: [LyricWord]) -> [StageWord] {
        var result: [StageWord] = []
        for word in words {
            if let last = result.last, word.time - last.start < shortestStep, last.text.count + word.text.count < 14 {
                result[result.count - 1] = StageWord(text: last.text + " " + word.text, start: last.start)
            } else { result.append(StageWord(text: word.text, start: word.time)) }
        }
        return result
    }

    private static func withPauses(_ words: [StageWord]) -> [StageWord] {
        var result: [StageWord] = [], free = 0.3
        for word in words {
            if word.start - free > longGap - longestStay, word.start - (result.last?.start ?? 0) > longGap {
                result.append(StageWord(text: "•  •  •", start: free, pauseEnd: word.start))
            }
            result.append(word)
            free = word.start + longestStay
        }
        return result
    }

    /// The whole life of one word: it waits in the distance, steps closer with every word before it,
    /// lands in front with a small bounce, then passes the viewer. `isCalm` keeps it in place and only fades it.
    static func flight(of index: Int, in words: [StageWord], isCalm: Bool = false, staysUp: Bool = false) -> [WordKey] {
        if let end = words[index].pauseEnd { return dots(from: words[index].start, to: end, isCalm: isCalm) }
        let word = words[index], side = index.isMultiple(of: 2) ? -1.0 : 1.0
        let next = index + 1 < words.count ? words[index + 1].start : .infinity
        let leaves = min(next, word.start + longestStay) - lead
        if isCalm {
            return ordered([
                WordKey(time: word.start - lead, pose: WordPose(opacity: 0)), WordKey(time: word.start, pose: WordPose()),
                WordKey(time: leaves, pose: WordPose()), WordKey(time: leaves + lead, pose: WordPose(opacity: 0)),
            ])
        }
        var keys: [WordKey] = []
        for steps in stride(from: waiting, through: 1, by: -1) {
            // Before the first word there is nothing to step with, so the waiting words arrive at an even pace.
            let due = index >= steps ? words[index - steps].start : word.start - Double(steps) * arrivalPace
            let pose = waitingPose(steps, side: side)
            if steps == waiting {
                var hidden = pose
                (hidden.opacity, hidden.scale) = (0, pose.scale * 0.8)
                keys.append(WordKey(time: due - lead, pose: hidden))
            }
            keys.append(WordKey(time: due + 0.12, pose: pose))
            keys.append(WordKey(time: (steps > 1 ? words[safe: index - steps + 1]?.start ?? due + arrivalPace : word.start) - lead,
                                pose: drifted(pose)))
        }
        let landed = WordPose(x: side * 0.012)
        var bounce = landed
        bounce.scale = 1.05
        keys.append(WordKey(time: word.start + 0.06, pose: bounce))
        keys.append(WordKey(time: word.start + 0.2, pose: landed))
        keys.append(WordKey(time: leaves, pose: drifted(landed)))
        // On the lock screen a word that flew out would cross the user's name.
        if staysUp {
            keys.append(WordKey(time: leaves + 0.1, pose: WordPose(x: side * 0.015, y: -0.005, scale: 1.1, opacity: 0.6)))
            keys.append(WordKey(time: leaves + 0.34, pose: WordPose(x: side * 0.02, y: -0.02, scale: 1.25, opacity: 0)))
            return ordered(keys)
        }
        keys.append(WordKey(time: leaves + 0.1, pose: WordPose(x: side * 0.05, y: -0.07, scale: 1.3, opacity: 0.9, streak: 0.75, turn: side * -2)))
        keys.append(WordKey(time: leaves + 0.34, pose: WordPose(x: side * 0.3, y: -0.4, scale: 2.7, opacity: 0, streak: 1, turn: side * -6)))
        return ordered(keys)
    }

    /// Fades in, breathes slowly, and is gone before the next word lands.
    private static func dots(from start: TimeInterval, to end: TimeInterval, isCalm: Bool) -> [WordKey] {
        func pose(_ opacity: Double, _ scale: Double) -> WordPose { WordPose(scale: scale, opacity: opacity) }
        let last = end - lead - 0.45
        var keys = [WordKey(time: start, pose: pose(0, 0.5)), WordKey(time: min(start + 0.6, last), pose: pose(0.5, 0.5))]
        var time = start + 2, isFull = false
        while !isCalm, time < last - 0.7 {
            keys.append(WordKey(time: time, pose: isFull ? pose(0.5, 0.5) : pose(0.22, 0.46)))
            (time, isFull) = (time + 1.4, !isFull)
        }
        return ordered(keys + [WordKey(time: last, pose: pose(isCalm ? 0.5 : 0.35, 0.48)), WordKey(time: last + 0.45, pose: pose(0, 0.44))])
    }

    /// When a word first appears in the distance.
    static func appears(_ index: Int, in words: [StageWord]) -> TimeInterval {
        min(index >= waiting ? words[index - waiting].start : words[index].start - Double(waiting) * arrivalPace, words[index].start) - lead
    }

    private static func waitingPose(_ steps: Int, side: Double) -> WordPose {
        switch steps {
        case 1: WordPose(x: side * 0.06, y: 0.135, scale: 0.5, opacity: 0.62)
        case 2: WordPose(x: side * 0.045, y: 0.215, scale: 0.32, opacity: 0.34)
        default: WordPose(x: side * 0.03, y: 0.265, scale: 0.22, opacity: 0.16)
        }
    }

    /// Nothing on the Stage stands completely still.
    private static func drifted(_ pose: WordPose) -> WordPose {
        var pose = pose
        pose.scale *= 1.03
        pose.y -= 0.004
        return pose
    }

    /// Fast words leave no room for every step. Late steps win, and times always rise.
    private static func ordered(_ keys: [WordKey]) -> [WordKey] {
        var result: [WordKey] = []
        for key in keys {
            while let last = result.last, last.time >= key.time - 0.001 { result.removeLast() }
            result.append(key)
        }
        // The first key must stay invisible, or the word would pop in.
        if let first = result.first, first.pose.opacity > 0 {
            var hidden = first.pose
            hidden.opacity = 0
            result.insert(WordKey(time: first.time - 0.1, pose: hidden), at: 0)
        }
        return result
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
