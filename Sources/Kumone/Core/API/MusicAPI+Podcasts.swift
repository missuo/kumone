import Foundation

// MARK: - Podcasts (#133)

extension MusicAPI {
    struct RadioListResponse: Decodable {
        let djRadios: [PodcastRadio]
        let hasMore: Bool
        /// Every radio across all pages, when the reply says.
        let count: Int?

        private enum CodingKeys: String, CodingKey {
            case djRadios, hasMore, count
        }

        init(djRadios: [PodcastRadio], hasMore: Bool, count: Int? = nil) {
            self.djRadios = djRadios
            self.hasMore = hasMore
            self.count = count
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            djRadios = try c.decodeIfPresent([PodcastRadio].self, forKey: .djRadios) ?? []
            hasMore = (try? c.decode(Bool.self, forKey: .hasMore)) ?? false
            count = try? c.decode(Int.self, forKey: .count)
        }
    }

    /// A page of the podcasts the signed-in listener subscribes to (我的播客).
    /// The service answers an anonymous request with an empty list rather
    /// than an error, so this refuses one up front.
    static func subscribedRadios(limit: Int = 30, offset: Int = 0,
                                 using client: MusicClient = .shared) async throws -> RadioListResponse {
        guard client.isLoggedIn else { throw MusicAPIError.needLogin }
        let data = try await client.eapi("/djradio/get/subed", ["limit": limit, "offset": offset, "total": true])
        return try client.decoded(RadioListResponse.self, from: data)
    }

    struct RadioDetailResponse: Decodable {
        let data: PodcastRadio
    }

    static func radioDetail(id: Int, using client: MusicClient = .shared) async throws -> PodcastRadio {
        let data = try await client.eapi("/djradio/v2/get", ["id": id])
        return try client.decoded(RadioDetailResponse.self, from: data).data
    }

    struct RadioProgramsResponse: Decodable {
        let programs: [PodcastProgram]
        let more: Bool
        /// Every episode of the podcast.
        let count: Int?

        private enum CodingKeys: String, CodingKey {
            case programs, more, count
        }

        init(programs: [PodcastProgram], more: Bool, count: Int? = nil) {
            self.programs = programs
            self.more = more
            self.count = count
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            programs = try c.decodeIfPresent([PodcastProgram].self, forKey: .programs) ?? []
            more = (try? c.decode(Bool.self, forKey: .more)) ?? false
            count = try? c.decode(Int.self, forKey: .count)
        }
    }

    /// A page of a podcast's episodes, newest first unless `ascending`.
    static func radioPrograms(radioID: Int, ascending: Bool = false, limit: Int = 30, offset: Int = 0,
                              using client: MusicClient = .shared) async throws -> RadioProgramsResponse {
        let data = try await client.eapi("/dj/program/byradio",
                                         ["radioId": radioID, "limit": limit, "offset": offset, "asc": ascending])
        return try client.decoded(RadioProgramsResponse.self, from: data)
    }

    struct ProgramDetailResponse: Decodable {
        let program: PodcastProgram
    }

    static func programDetail(id: Int, using client: MusicClient = .shared) async throws -> PodcastProgram {
        let data = try await client.eapi("/dj/program/detail", ["id": id])
        return try client.decoded(ProgramDetailResponse.self, from: data).program
    }

    /// A page of the popular podcasts (热门播客).
    static func hotRadios(limit: Int = 30, offset: Int = 0,
                          using client: MusicClient = .shared) async throws -> RadioListResponse {
        let data = try await client.eapi("/djradio/hot/v1", ["limit": limit, "offset": offset])
        return try client.decoded(RadioListResponse.self, from: data)
    }

    /// The recommended podcasts (精选播客); signed in or not.
    static func recommendedRadios(using client: MusicClient = .shared) async throws -> [PodcastRadio] {
        let data = try await client.eapi("/djradio/recommend/v1")
        return try client.decoded(RadioListResponse.self, from: data).djRadios
    }

    /// Subscribes to a podcast, or stops. Not yet tried signed in: signed
    /// out, the service answers 301 (sign in), so the path is the right one.
    static func subscribeRadio(id: Int, subscribe: Bool, using client: MusicClient = .shared) async throws {
        guard client.isLoggedIn else { throw MusicAPIError.needLogin }
        let data = try await client.eapi(subscribe ? "/djradio/sub" : "/djradio/unsub", ["id": id])
        _ = try client.decoded(CodeOnly.self, from: data)
    }

    /// Podcasts matching `keywords` (search type 1009).
    static func searchRadios(_ keywords: String, limit: Int = 30, offset: Int = 0,
                             using client: MusicClient = .shared) async throws -> (radios: [PodcastRadio], total: Int?) {
        let result = try await search(keywords, type: .radios, limit: limit, offset: offset, using: client)
        return (result.djRadios ?? [], result.djRadiosCount)
    }
}
