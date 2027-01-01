#if DEBUG
import Core
import Foundation

/// Invented lines for the invented tracks of `MockNowPlayingProvider`. One word is far wider than its place.
public enum SampleLyrics {
    private static let english = [
        "Every window holds a little evening", "and the street begins to hum", "I was counting all the lanterns",
        "you were counting down to one", "Hold the light, hold the light", "till the morning finds us here",
        "Low tide, slow ride", "carry me home",
    ]
    private static let hindi = [
        "शाम की रोशनी में", "धीरे धीरे चलते हैं", "तेरे साथ हर रास्ता", "घर जैसा लगता है", "रुक जा ज़रा", "सुन ले हवा",
        "नीलगगनतलविहारिमेघमालिकासुन्दरसन्ध्यादीपप्रकाश",
    ]

    /// One line every 2.8 seconds, repeated until the track ends. A track without a duration has no lyrics.
    public static func lines(for track: Track) -> [LyricLine] {
        guard track.sourceBundleID == "mock", let duration = track.duration else { return [] }
        let isHindi = track.title.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
        let text = isHindi ? hindi : english
        return stride(from: 1.5, to: duration - 4, by: 2.8).enumerated().map { LyricLine(time: $1, text: text[$0 % text.count]) }
    }
}
#endif
