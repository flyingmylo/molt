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

        var errorDescription: String? {
            switch self {
            case .empty: return "服务器没有返回数据"
            case .httpStatus(let code): return "服务器返回 HTTP \(code)"
            case .notImage: return "返回内容不是 JPEG / PNG 图片"
            case .tooLarge(let bytes): return "图片过大（\(bytes / 1024) KB）"
            }
        }
    }

    /// 异步版本，App 在转换前 await 调用。
    static func fetch(_ url: URL, timeout: TimeInterval = CoverFetcher.timeout) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        let (data, response) = try await URLSession.shared.data(for: request)
        return try validate(data, response)
    }

    /// 同步版本，命令行工具用；会阻塞当前线程，不要在主线程调用。
    static func fetchSync(_ url: URL, timeout: TimeInterval = CoverFetcher.timeout) throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        let done = DispatchSemaphore(value: 0)
        var result: Result<Data, Error> = .failure(FetchError.empty)
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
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
            throw FetchError.empty
        }
        return try result.get()
    }

    static func isImage(_ data: Data) -> Bool {
        data.starts(with: [0xFF, 0xD8, 0xFF]) || data.starts(with: [0x89, 0x50, 0x4E, 0x47])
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
