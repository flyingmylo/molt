import Foundation

/// NCM 内没有封面时，按元数据里的 albumPic 地址从网易服务器下载封面。
/// （网易云 3.x 部分版本下载的 ncm 不再内嵌封面，只剩这个地址。）
enum CoverFetcher {
    /// FLAC 单个元数据块最大 16 MiB，留出块头余量
    static let maxBytes = 15 << 20
    static let timeout: TimeInterval = 15

    enum FetchError: LocalizedError {
        case empty
        case httpStatus(Int)
        case notImage
        case tooLarge(Int)
        case timedOut
        /// 地址不是 http / https（地址来自 NCM 元数据，文件可控，不能让它指向 file:// 或本机服务）
        case unsupportedURL

        var errorDescription: String? {
            switch self {
            case .empty: return "服务器没有返回数据"
            case .httpStatus(let code): return "服务器返回 HTTP \(code)"
            case .notImage: return "返回内容不是 JPEG / PNG 图片"
            case .tooLarge(let bytes): return "图片过大（\(bytes / 1024) KB）"
            case .timedOut: return "连接超时"
            case .unsupportedURL: return "封面地址不是 http / https"
            }
        }
    }

    /// 专用会话：不带 cookie、不写缓存；除每个请求的空闲超时外，还限制整个传输的
    /// 最长时长，避免慢速服务器把一次转换拖住几分钟（URLSession.shared 对资源总时长
    /// 默认是 7 天）。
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
    static func fetch(_ url: URL, timeout: TimeInterval = CoverFetcher.timeout) async throws -> Data {
        let (data, response) = try await session.data(for: request(url, timeout: timeout))
        return try validate(data, response)
    }

    /// 同步版本，命令行工具用；会阻塞当前线程，不要在主线程调用。
    static func fetchSync(_ url: URL, timeout: TimeInterval = CoverFetcher.timeout) throws -> Data {
        let req = try request(url, timeout: timeout)
        let done = DispatchSemaphore(value: 0)
        var result: Result<Data, Error> = .failure(FetchError.empty)
        let task = session.dataTask(with: req) { data, response, error in
            defer { done.signal() }
            if let error {
                result = .failure(error)
            } else {
                result = Result { try validate(data ?? Data(), response) }
            }
        }
        task.resume()
        // 请求自身有超时，这里只是兜底防止 URLSession 永远不回调
        if done.wait(timeout: .now() + timeout + 5) == .timedOut {
            task.cancel()
            throw FetchError.timedOut
        }
        return try result.get()
    }

    static func isImage(_ data: Data) -> Bool {
        data.starts(with: [0xFF, 0xD8, 0xFF]) || data.starts(with: [0x89, 0x50, 0x4E, 0x47])
    }

    private static func request(_ url: URL, timeout: TimeInterval) throws -> URLRequest {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw FetchError.unsupportedURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        return request
    }

    private static func validate(_ data: Data, _ response: URLResponse?) throws -> Data {
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw FetchError.httpStatus(http.statusCode)
        }
        guard !data.isEmpty else { throw FetchError.empty }
        guard data.count <= maxBytes else { throw FetchError.tooLarge(data.count) }
        guard isImage(data) else { throw FetchError.notImage }
        return data
    }
}
