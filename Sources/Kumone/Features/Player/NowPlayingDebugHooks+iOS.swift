#if os(iOS) && DEBUG
import UIKit

/// DEBUG-only launch hooks for screenshotting Now Playing without taps
/// (simulator runs: `SIMCTL_CHILD_KUMONE_DEBUG_PLAY=album:32311 xcrun simctl launch …`).
///
/// - `KUMONE_DEBUG_PLAY=<playlist|album|artist>:<id>` starts that list.
/// - `KUMONE_DEBUG_NOWPLAYING=1` opens Now Playing once a track is loaded.
/// - `KUMONE_DEBUG_NP_PAGE=lyrics|queue|cover` picks the page's content.
/// - `KUMONE_DEBUG_NP_SHEET=effects|queue|volume` opens that over the page.
/// - `KUMONE_DEBUG_NP_COMMENTS=1` turns the lyrics pager to the comments.
/// - `KUMONE_DEBUG_PAUSE=<seconds>` pauses after that long (a stable wipe).
/// - `KUMONE_DEBUG_PANEL=lyrics|queue` opens the iPad side panel.
/// - `KUMONE_DEBUG_SEEK=<seconds>` seeks there once the lyrics are in and
///   holds the karaoke wipe at that time (the simulator may have no audio
///   output, so the engine clock never moves).
@MainActor
enum NowPlayingDebugHooks {
    private static var didRun = false
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static func runIfRequested() {
        guard !didRun else { return }
        didRun = true
        let player = PlayerService.shared
        if let spec = environment["KUMONE_DEBUG_PLAY"] {
            let parts = spec.split(separator: ":")
            if parts.count == 2, let id = Int(parts[1]) {
                switch parts[0] {
                case "playlist": player.play(context: .playlist(id: id, name: ""))
                case "album": player.play(context: .album(id: id, name: ""))
                case "artist": player.play(context: .artist(id: id, name: ""))
                default: break
                }
            }
        }
        Task { @MainActor in
            for _ in 0..<60 where player.currentTrack == nil {
                try? await Task.sleep(for: .milliseconds(500))
            }
            if environment["KUMONE_DEBUG_NOWPLAYING"] == "1" { player.showNowPlaying = true }
            if let seconds = environment["KUMONE_DEBUG_SEEK"].flatMap(Double.init) {
                for _ in 0..<40 where player.lyrics == nil {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                frozenTime = seconds
                // Paused, the failed engine stops reporting its 0 position.
                if player.isPlaying { player.togglePlayPause() }
                player.seek(to: seconds)
                // The failed engine keeps reporting 0; hold the clock and
                // the cursor where the hook put them.
                // Once playback resumes (a tour pressed play) the real clock
                // leads again: pinning on would make the cursor jump between
                // the two lines four times a second.
                Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { timer in
                    MainActor.assumeIsolated {
                        guard let time = frozenTime else { return }
                        if player.isPlaying {
                            frozenTime = nil
                            timer.invalidate()
                            return
                        }
                        if player.clock.progress != time { player.clock.progress = time }
                        let index = player.lyrics?.activeIndex(at: time + 0.2)
                        if player.lyricsCursor.activeIndex != index { player.lyricsCursor.activeIndex = index }
                    }
                }
            }
            switch environment["KUMONE_DEBUG_PANEL"] {
            case "lyrics": player.activePanel = .lyrics
            case "queue": player.activePanel = .queue
            default: break
            }
            if let seconds = environment["KUMONE_DEBUG_PAUSE"].flatMap(Double.init) {
                try? await Task.sleep(for: .seconds(seconds))
                if player.isPlaying { player.togglePlayPause() }
            }
        }
    }

    /// The playback time the karaoke wipe reads instead of the engine's.
    static var frozenTime: TimeInterval?

    /// The page the hook asked for, applied when the page appears.
    static var requestedPage: (lyrics: Bool, queue: Bool)? {
        switch environment["KUMONE_DEBUG_NP_PAGE"] {
        case "lyrics": return (true, false)
        case "queue": return (false, true)
        case "cover": return (false, false)
        default: return nil
        }
    }
}
#endif
