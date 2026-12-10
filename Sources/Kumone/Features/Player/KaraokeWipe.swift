import Foundation

/// The karaoke wipe's timing, shared by every lyric renderer (the SwiftUI
/// `LyricMainText`, the native `NativeKaraokeLineView`, …) so they all light
/// the same characters at the same moment.
enum KaraokeWipe {
    /// How bright a character that has not been sung yet is drawn.
    static let unsungLevel = 0.28

    /// One opacity per character of `line.text`: sung characters are bright,
    /// the current one fades in, unsung stay dim. A word's time is shared by
    /// its letters; punctuation and spaces take none and light up with the
    /// character before them (or the first one, when they open the line).
    static func alphas(for line: LyricLine, words: [LyricWord], at time: TimeInterval) -> [Double] {
        let unsung = unsungLevel
        var out: [Double] = []
        for word in words {
            let chars = Array(word.text)
            guard !chars.isEmpty else { continue }
            let letters = chars.indices.filter { chars[$0].isLetter || chars[$0].isNumber }
            let slots = letters.isEmpty ? Array(chars.indices) : letters
            // A token the service timed at nothing still ramps, over 50 ms.
            let per = max(word.duration, 0.05) / Double(slots.count)
            var lit: [Int: Double] = [:]
            for (slot, index) in slots.enumerated() {
                let frac = min(max((time - (word.start + per * Double(slot))) / per, 0), 1)
                lit[index] = unsung + (1 - unsung) * frac
            }
            let opening = lit[slots[0]] ?? unsung
            for index in chars.indices {
                out.append(lit[index] ?? out.last ?? opening)
            }
        }
        // The words' text joined is the line's text; should they ever differ,
        // keep one opacity per character of the line.
        let joined = words.map(\.text).joined()
        guard joined.count != line.text.count else { return out }
        let leading = joined.count - joined.drop(while: \.isWhitespace).count
        return Array(out.dropFirst(leading).prefix(line.text.count))
    }

    /// The wipe as one number: how far through the line's characters it has
    /// got, 0…1. The leading run of fully lit characters counts whole, the
    /// character after it counts by how far it has faded in.
    static func progress(alphas: [Double]) -> Double {
        guard !alphas.isEmpty else { return 1 }
        let unsung = unsungLevel
        var lit = 0
        while lit < alphas.count, alphas[lit] >= 0.999 { lit += 1 }
        guard lit < alphas.count else { return 1 }
        let fraction = min(max((alphas[lit] - unsung) / (1 - unsung), 0), 1)
        return (Double(lit) + fraction) / Double(alphas.count)
    }

    /// `progress(alphas:)` straight from the playback time.
    static func progress(for line: LyricLine, words: [LyricWord], at time: TimeInterval) -> Double {
        progress(alphas: alphas(for: line, words: words, at: time))
    }
}
