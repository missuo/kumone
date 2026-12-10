import Combine
import Foundation

/// One page a `PagedListModel` asked for.
struct PagedListPage<Item> {
    let items: [Item]
    /// The service says there is more after this page.
    let hasMore: Bool
    /// Every item across all pages, when the service says.
    let total: Int?

    init(items: [Item], hasMore: Bool, total: Int? = nil) {
        self.items = items
        self.hasMore = hasMore
        self.total = total
    }
}

/// An offset-paged list a page binds to: `load` fetches the first page,
/// `loadMore` the next one while `hasMore`. Subclasses supply `fetchPage`.
///
/// Items repeating an earlier id are dropped, and a page of only repeats ends
/// the list: some endpoints keep claiming more without advancing. A reply
/// that arrives after a newer `load` or `reset` is ignored.
@MainActor
class PagedListModel<Item: Identifiable>: ObservableObject {
    @Published private(set) var items: [Item] = []
    @Published private(set) var hasMore = false
    @Published private(set) var total: Int?
    /// The first page is on its way. Items from before a refresh stay listed.
    @Published private(set) var isLoading = false
    /// A further page is on its way.
    @Published private(set) var isLoadingMore = false
    /// Why the last request failed; cleared by the next one. A failed
    /// `loadMore` leaves `hasMore` set, so it can be retried.
    @Published private(set) var errorMessage: String?
    /// The first page has arrived since the last `reset`.
    @Published private(set) var hasLoaded = false

    let pageSize: Int
    private var generation = 0
    private var nextOffset = 0
    private var seen: Set<Item.ID> = []

    init(pageSize: Int) {
        self.pageSize = max(1, pageSize)
    }

    /// Overridden by every subclass.
    func fetchPage(limit: Int, offset: Int) async throws -> PagedListPage<Item> {
        preconditionFailure("\(type(of: self)) must override fetchPage(limit:offset:)")
    }

    /// Fetches the first page, replacing what is listed once it arrives.
    func load() async {
        generation += 1
        let generation = generation
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        defer { if generation == self.generation { isLoading = false } }
        do {
            let page = try await fetchPage(limit: pageSize, offset: 0)
            guard generation == self.generation, !Task.isCancelled else { return }
            var seen: Set<Item.ID> = []
            items = page.items.filter { seen.insert($0.id).inserted }
            self.seen = seen
            nextOffset = page.items.count
            total = page.total
            hasMore = page.hasMore && !items.isEmpty
            hasLoaded = true
        } catch {
            guard generation == self.generation else { return }
            report(error)
        }
    }

    /// Fetches the page after the last one, if there is one and nothing else
    /// is loading.
    func loadMore() async {
        guard hasLoaded, hasMore, !isLoading, !isLoadingMore else { return }
        let generation = generation
        isLoadingMore = true
        errorMessage = nil
        defer { if generation == self.generation { isLoadingMore = false } }
        do {
            let page = try await fetchPage(limit: pageSize, offset: nextOffset)
            guard generation == self.generation, !Task.isCancelled else { return }
            let fresh = page.items.filter { seen.insert($0.id).inserted }
            items += fresh
            nextOffset += page.items.count
            total = page.total ?? total
            hasMore = page.hasMore && !fresh.isEmpty
        } catch {
            guard generation == self.generation else { return }
            report(error)
        }
    }

    /// Empties the list and drops any reply still on its way, for a change
    /// that makes what is listed wrong, such as another sort order.
    func reset() {
        generation += 1
        items = []
        seen = []
        nextOffset = 0
        total = nil
        hasMore = false
        hasLoaded = false
        isLoading = false
        isLoadingMore = false
        errorMessage = nil
    }

    /// Shows `error` unless it is a cancellation, which is no failure.
    func report(_ error: Error) {
        guard !(error is CancellationError), !Task.isCancelled else { return }
        if let urlError = error as? URLError, urlError.code == .cancelled { return }
        errorMessage = error.localizedDescription
    }
}

/// Every song by an artist, a page at a time, in either order (#208). The
/// artist page's 热门单曲 stop at 50; this is the 全部歌曲 list behind them.
@MainActor
final class ArtistSongsModel: PagedListModel<Track> {
    typealias Loader = (_ artistID: Int, _ order: MusicAPI.ArtistSongOrder,
                        _ limit: Int, _ offset: Int) async throws -> MusicAPI.ArtistSongsResponse

    let artistID: Int
    @Published private(set) var order: MusicAPI.ArtistSongOrder
    private let loader: Loader

    init(artistID: Int, order: MusicAPI.ArtistSongOrder = .hot, pageSize: Int = 50,
         loader: @escaping Loader = { try await MusicAPI.artistSongs(id: $0, order: $1, limit: $2, offset: $3) }) {
        self.artistID = artistID
        self.order = order
        self.loader = loader
        super.init(pageSize: pageSize)
    }

    var tracks: [Track] { items }

    /// Lists the songs in `order` from the first page; nothing happens if
    /// that is the order already shown.
    func setOrder(_ order: MusicAPI.ArtistSongOrder) async {
        guard order != self.order else { return }
        self.order = order
        reset()
        await load()
    }

    override func fetchPage(limit: Int, offset: Int) async throws -> PagedListPage<Track> {
        let response = try await loader(artistID, order, limit, offset)
        return PagedListPage(items: response.songs.filter { $0.id > 0 }, hasMore: response.more,
                             total: response.total)
    }
}
