import Foundation

/// 一首歌在专辑里的位置（网易云专辑接口给出）。
struct TrackNumber: Equatable, Sendable {
    var number: Int
    /// 所在碟的歌曲数
    var total: Int?
    var disc: Int?
    /// 专辑的碟数
    var discTotal: Int?
}

/// NCM 元数据里没有曲目序号和碟号（网易云内部音频的标签也已清空），
/// 按 albumId 查网易云专辑接口得到专辑内每首歌的位置，按 musicId 索引。
/// 接口匿名可用：GET https://music.163.com/api/v1/album/{albumId} → { code, songs: [{ id, no, cd: "01", … }] }
enum TrackFetcher {
    static let timeout: TimeInterval = 15

    enum FetchError: LocalizedError {
        case httpStatus(Int)
        /// 接口返回 HTTP 200 但 code 非 200（404 = 专辑不存在或已下架）
        case apiCode(Int)
        case badResponse
        case timedOut

        var errorDescription: String? {
            switch self {
            case .httpStatus(let code): return "服务器返回 HTTP \(code)"
            case .apiCode(let code): return "网易云接口返回 code \(code)"
            case .badResponse: return "服务器返回的内容不是专辑信息"
            case .timedOut: return "连接超时"
            }
        }
    }

    /// 与 CoverFetcher 相同的专用会话：不带 cookie、不写缓存，限制单请求空闲超时和整个传输的最长时长。
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout * 2
        config.httpCookieStorage = nil
        config.urlCache = nil
        // 系统默认的 UA 会带上 App 名（molt/1 CFNetwork/…），所以显式指定一个不带 App 名的
        config.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0"]
        return URLSession(configuration: config)
    }()

    /// 异步版本，App 在转换前 await 调用。
    static func fetch(albumID: Int, timeout: TimeInterval = TrackFetcher.timeout) async throws -> [Int: TrackNumber] {
        let (data, response) = try await session.data(for: request(albumID: albumID, timeout: timeout))
        return try parse(data, response)
    }

    /// 同步版本，命令行工具用；会阻塞当前线程，不要在主线程调用。
    static func fetchSync(albumID: Int, timeout: TimeInterval = TrackFetcher.timeout) throws -> [Int: TrackNumber] {
        let done = DispatchSemaphore(value: 0)
        var result: Result<[Int: TrackNumber], Error> = .failure(FetchError.badResponse)
        let task = session.dataTask(with: request(albumID: albumID, timeout: timeout)) { data, response, error in
            defer { done.signal() }
            if let error {
                result = .failure(error)
            } else {
                result = Result { try parse(data ?? Data(), response) }
            }
        }
        task.resume()
        if done.wait(timeout: .now() + timeout + 5) == .timedOut {
            task.cancel()
            throw FetchError.timedOut
        }
        return try result.get()
    }

    private static func request(albumID: Int, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://music.163.com/api/v1/album/\(albumID)")!)
        request.timeoutInterval = timeout
        return request
    }

    private static func parse(_ data: Data, _ response: URLResponse?) throws -> [Int: TrackNumber] {
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw FetchError.httpStatus(http.statusCode)
        }
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let code = obj?["code"] as? Int, code != 200 { throw FetchError.apiCode(code) }
        guard let songs = obj?["songs"] as? [[String: Any]] else { throw FetchError.badResponse }
        func disc(_ s: [String: Any]) -> Int? { (s["cd"] as? String).flatMap(Int.init) ?? (s["cd"] as? Int) }
        func no(_ s: [String: Any]) -> Int? { s["no"] as? Int }
        var perDisc: [Int: Int] = [:]                                    // 碟号 → 歌曲数，不要求歌带序号
        var maxNo: [Int: Int] = [:]                                      // 碟号 → 最大序号
        for s in songs { if let d = disc(s) {
            perDisc[d, default: 0] += 1
            maxNo[d] = max(maxNo[d] ?? 0, no(s) ?? 0)
        } }
        let singleDisc = perDisc.isEmpty                                  // 没有任何歌带 cd：整张专辑按单碟算
        /// 碟内歌曲总数。网易云的序号有缺号，歌曲数可能比序号小，所以总数不小于序号
        func total(_ d: Int?) -> Int? {
            guard singleDisc || d != nil else { return nil }
            return max(d.map { perDisc[$0, default: 0] } ?? songs.count,
                       d.map { maxNo[$0, default: 0] } ?? (songs.compactMap(no).max() ?? 0))
        }
        var out: [Int: TrackNumber] = [:]
        for s in songs {
            guard let id = s["id"] as? Int, var number = no(s) else { continue }
            if songs.count == 1, number == 0 { number = 1 }               // 单曲专辑的 no 是 0，按 1/1 写
            // 其余没有序号的歌不写，留给音频内部原有的序号
            guard number > 0 else { continue }
            let d = disc(s)
            out[id] = TrackNumber(number: number, total: total(d),
                                  disc: d, discTotal: d == nil ? nil : perDisc.count)
        }
        return out
    }
}
