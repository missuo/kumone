import Foundation

/// The pure half of the Siri intents: turning what was said into a search
/// keyword, picking the song to play out of the search results, and finding
/// one of the account's playlists by name. No network, no player — tested on
/// its own in `IntentMediaMatcherTests`.
enum IntentMediaMatcher {

    // MARK: - Query cleanup

    /// Leading filler Siri passes through when the user answers "which song?"
    /// with a whole sentence. Single characters such as 听 or 放 are left
    /// alone on purpose: they begin real titles (听妈妈的话, 放生).
    private static let fillerPrefixes = [
        "我想听一首", "我要听一首", "我想听", "我要听", "播放一首", "来一首", "放一首", "播放",
        "play the song ", "play song ", "play ",
    ]
    private static let fillerSuffixes = ["这首歌", "这首歌曲"]

    /// The keyword sent to the search API. Strips filler and turns
    /// "Title by Artist" into "Title Artist", which the search ranks better.
    static func searchKeyword(for spoken: String) -> String {
        var text = spoken.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        for prefix in fillerPrefixes where text.lowercased().hasPrefix(prefix) && text.count > prefix.count {
            text = String(text.dropFirst(prefix.count))
            break
        }
        for suffix in fillerSuffixes where text.hasSuffix(suffix) && text.count > suffix.count {
            text = String(text.dropLast(suffix.count))
            break
        }
        text = text.replacingOccurrences(of: " by ", with: " ", options: .caseInsensitive)
        return text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    /// Case, width and diacritic folded, with whitespace, punctuation and
    /// symbols removed: "Café (Live)" and "cafe live" compare equal, as do
    /// 晴天 and 晴天 typed with a full-width space.
    static func normalized(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                  locale: nil)
        let dropped = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: folded.unicodeScalars.filter { !dropped.contains($0) })
        return String(scalars)
    }

    // MARK: - Songs

    enum SongPick: Equatable {
        /// The song to play.
        case play(Track)
        /// The search found songs, but none this account can play (VIP only,
        /// no copyright, …). Carries the best-matching one for the message.
        case unavailable(Track)
        case notFound
    }

    /// Picks the result to play. The search API already orders by relevance,
    /// so the order is kept as the tie-breaker, but a result whose title (or
    /// title plus artist) is exactly what was said wins over one that only
    /// contains it — "晴天" plays 晴天, not 晴天 (Live) or a cover listed above
    /// it. Results the account cannot play are skipped.
    static func bestSong(for query: String, in candidates: [Track],
                         isPlayable: (Track) -> Bool) -> SongPick {
        let spoken = normalized(searchKeyword(for: query))
        guard !candidates.isEmpty else { return .notFound }
        guard !spoken.isEmpty else {
            return candidates.first(where: isPlayable).map(SongPick.play) ?? .unavailable(candidates[0])
        }

        var best: (track: Track, score: Int)?
        var bestUnplayable: (track: Track, score: Int)?
        for track in candidates {
            let score = matchScore(spoken: spoken, track: track)
            if isPlayable(track) {
                if best == nil || score > best!.score { best = (track, score) }
            } else if bestUnplayable == nil || score > bestUnplayable!.score {
                bestUnplayable = (track, score)
            }
        }
        // An unplayable exact hit is still reported when the only playable
        // results are unrelated: playing something else for "晴天" because
        // the original is VIP-only would be worse than saying so.
        if let best, best.score > 0 || bestUnplayable.map({ $0.score == 0 }) ?? true {
            return .play(best.track)
        }
        if let bestUnplayable { return .unavailable(bestUnplayable.track) }
        return best.map { .play($0.track) } ?? .notFound
    }

    /// 4: the title, or title with an artist, is exactly what was said.
    /// 3: what was said holds both the title and one of the artists.
    /// 2: the title starts with what was said (晴天 → 晴天 (Live)).
    /// 1: the title contains what was said. 0: anything else.
    static func matchScore(spoken: String, track: Track) -> Int {
        let titles = ([track.name] + track.alias + track.transNames).map(normalized).filter { !$0.isEmpty }
        let artists = track.artists.map { normalized($0.name) }.filter { !$0.isEmpty }
        if titles.contains(spoken) { return 4 }
        for title in titles {
            for artist in artists where [title + artist, artist + title, artist + "的" + title].contains(spoken) {
                return 4
            }
        }
        if titles.contains(where: spoken.contains), artists.contains(where: spoken.contains) { return 3 }
        if titles.contains(where: { $0.hasPrefix(spoken) }) { return 2 }
        if titles.contains(where: { $0.contains(spoken) }) { return 1 }
        return 0
    }

    // MARK: - Playlists

    /// What "我喜欢的音乐" / "liked songs" names, whatever the account calls
    /// its own liked-songs playlist ("某某喜欢的音乐").
    private static let likedSongsNames = ["我喜欢的音乐", "喜欢的音乐", "我喜欢", "我的收藏",
                                          "likedsongs", "mylikedsongs", "myfavorites", "favorites"]
        .map(normalized)

    /// The playlists whose name matches `query`, best first: an exact name,
    /// then names starting with it, then names containing it (or contained in
    /// it, for "播放歌单晨跑" against 晨跑). The account's own order breaks
    /// ties. An empty query matches everything.
    static func playlists(_ playlists: [PlaylistSummary], matching query: String) -> [PlaylistSummary] {
        var spoken = normalized(query)
        for filler in ["歌单", "playlist"].map(normalized) where spoken.count > filler.count {
            if spoken.hasPrefix(filler) { spoken.removeFirst(filler.count) }
            if spoken.hasSuffix(filler) { spoken.removeLast(filler.count) }
        }
        guard !spoken.isEmpty else { return playlists }
        let asksForLiked = likedSongsNames.contains(spoken)

        let ranked: [(index: Int, rank: Int, playlist: PlaylistSummary)] = playlists.enumerated().compactMap { index, playlist in
            let name = normalized(playlist.name)
            let rank: Int
            if name == spoken || (asksForLiked && playlist.isLikedSongsList) { rank = 0 }
            else if name.hasPrefix(spoken) { rank = 1 }
            else if name.contains(spoken) { rank = 2 }
            else if !name.isEmpty, spoken.contains(name) { rank = 3 }
            else { return nil }
            return (index, rank, playlist)
        }
        return ranked.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }.map(\.playlist)
    }

    /// The order playlists are offered in: liked songs, then the account's
    /// own, then the ones it subscribed to.
    static func suggestionOrder(_ playlists: [PlaylistSummary], ownerID: Int?) -> [PlaylistSummary] {
        func group(_ playlist: PlaylistSummary) -> Int {
            if playlist.isLikedSongsList { return 0 }
            return playlist.creator?.userId == ownerID && ownerID != nil ? 1 : 2
        }
        return playlists.enumerated()
            .sorted { (group($0.element), $0.offset) < (group($1.element), $1.offset) }
            .map(\.element)
    }
}
