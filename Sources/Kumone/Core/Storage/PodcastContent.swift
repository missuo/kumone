import Combine
import Foundation

/// 我的播客: the podcasts the signed-in listener subscribes to, a page at a
/// time (#133). Signed out, `load` reports 需要登录.
@MainActor
final class MyPodcastsModel: PagedListModel<PodcastRadio> {
    typealias Loader = (_ limit: Int, _ offset: Int) async throws -> MusicAPI.RadioListResponse

    private let loader: Loader

    init(pageSize: Int = 30,
         loader: @escaping Loader = { try await MusicAPI.subscribedRadios(limit: $0, offset: $1) }) {
        self.loader = loader
        super.init(pageSize: pageSize)
    }

    var radios: [PodcastRadio] { items }

    override func fetchPage(limit: Int, offset: Int) async throws -> PagedListPage<PodcastRadio> {
        let response = try await loader(limit, offset)
        return PagedListPage(items: response.djRadios, hasMore: response.hasMore, total: response.count)
    }
}

/// A podcast's page: its detail and its episodes, a page at a time, newest
/// or oldest first (#133). `tracks` are the playable episodes, ready for
/// `PlayerService.play(tracks:source:)`.
@MainActor
final class PodcastRadioModel: PagedListModel<PodcastProgram> {
    typealias DetailLoader = (_ radioID: Int) async throws -> PodcastRadio
    typealias ProgramsLoader = (_ radioID: Int, _ ascending: Bool,
                                _ limit: Int, _ offset: Int) async throws -> MusicAPI.RadioProgramsResponse

    let radioID: Int
    /// The podcast, once its detail has arrived; `seed` until then.
    @Published private(set) var radio: PodcastRadio?
    /// Oldest episode first. The service's own order is newest first.
    @Published private(set) var ascending: Bool
    private let detailLoader: DetailLoader
    private let programsLoader: ProgramsLoader

    /// - Parameter seed: the podcast as a list showed it, shown until the
    ///   detail arrives.
    init(radioID: Int, seed: PodcastRadio? = nil, ascending: Bool = false, pageSize: Int = 30,
         detailLoader: @escaping DetailLoader = { try await MusicAPI.radioDetail(id: $0) },
         programsLoader: @escaping ProgramsLoader = {
             try await MusicAPI.radioPrograms(radioID: $0, ascending: $1, limit: $2, offset: $3)
         }) {
        self.radioID = radioID
        self.radio = seed
        self.ascending = ascending
        self.detailLoader = detailLoader
        self.programsLoader = programsLoader
        super.init(pageSize: pageSize)
    }

    var programs: [PodcastProgram] { items }
    /// The episodes that can play, in the listed order.
    var tracks: [Track] { items.tracks }

    /// Fetches the detail and the first page of episodes together. A
    /// failed detail is reported only when there is no podcast to show.
    override func load() async {
        let detail = Task { try await detailLoader(radioID) }
        await super.load()
        do {
            radio = try await detail.value
        } catch {
            if radio == nil { report(error) }
        }
    }

    /// Lists the episodes in the other order from the first page; nothing
    /// happens if that is the order already shown.
    func setAscending(_ ascending: Bool) async {
        guard ascending != self.ascending else { return }
        self.ascending = ascending
        reset()
        await super.load()
    }

    override func fetchPage(limit: Int, offset: Int) async throws -> PagedListPage<PodcastProgram> {
        let response = try await programsLoader(radioID, ascending, limit, offset)
        return PagedListPage(items: response.programs, hasMore: response.more, total: response.count)
    }
}
