import Foundation

/// Whether the service's lyrics have arrived, so a saved copy that turns up
/// later does not replace them (`loadLyrics` races the two).
@MainActor
final class LyricsRace {
    var done = false
}
