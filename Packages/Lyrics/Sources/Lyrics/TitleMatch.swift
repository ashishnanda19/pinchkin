import Core
import Foundation

/// Compares names from two catalogues.
enum TitleMatch {
    /// Without brackets and endings such as "- Remastered 2011" or "- From a film", which Spotify adds to many titles.
    static func bare(_ title: String) -> String {
        title.replacing(/[\(\[].*?[\)\]]/, with: " ")
            .replacing(/(?i)\s[-–]\s.*\b(remaster|version|from|feat|edit|live|mono|stereo|soundtrack|bonus)(\w*).*$/, with: "")
            .split(separator: " ").joined(separator: " ")
    }

    /// Lower case, without brackets and punctuation. Marks stay: Devanagari vowel signs are marks.
    static func normalised(_ text: String) -> String {
        let bare = bare(text.precomposedStringWithCompatibilityMapping.lowercased())
        let kept = CharacterSet.letters.union(.decimalDigits).union(.nonBaseCharacters)
        return String(String.UnicodeScalarView(bare.unicodeScalars.map { kept.contains($0) ? $0 : " " }))
            .split(separator: " ").joined(separator: " ")
    }

    /// Every artist of a credit such as "A, B & C feat. D".
    static func artists(_ credit: String) -> [String] {
        credit.replacing(/(?i)\s*(,|;|&|\/|\bfeat\.?|\bft\.?|\bwith\b|\band\b)\s*/, with: "\n")
            .split(separator: "\n").map { normalised(String($0)) }.filter { !$0.isEmpty }
    }

    /// The same title, a shared artist, and a duration within 2 seconds.
    static func fits(_ track: Track, title: String, artist: String, duration: Double?) -> Bool {
        guard let wanted = track.artist, !normalised(title).isEmpty, normalised(title) == normalised(track.title) else { return false }
        guard normalised(artist) == normalised(wanted) || !Set(artists(artist)).isDisjoint(with: artists(wanted)) else { return false }
        guard let length = track.duration else { return true }
        return duration.map { abs($0 - length) <= 2 } ?? false
    }
}
