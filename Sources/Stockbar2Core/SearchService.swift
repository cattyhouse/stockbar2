import Foundation

public enum SearchError: LocalizedError {
    case httpStatus(Int)
    case malformedData
    case timeout
    public var errorDescription: String? {
        switch self {
        case .httpStatus(let code): return "搜索服务 HTTP \(code)"
        case .malformedData: return "搜索返回数据异常"
        case .timeout: return "搜索请求超时"
        }
    }
}

public struct SearchResult: Equatable {
    public let code: String
    public let name: String

    public init(code: String, name: String) {
        self.code = code; self.name = name
    }
}

public struct SearchService {
    /// 腾讯 smartbox 搜索：输入代码或名称，返回候选列表。
    public static func search(keyword: String, session: URLSession = .shared) async throws -> [SearchResult] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var comps = URLComponents(string: "https://proxy.finance.qq.com/ifzqgtimg/appstock/smartbox/search/get")!
        comps.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        guard let url = comps.url else { throw SearchError.malformedData }
        var req = URLRequest(url: url, timeoutInterval: QuoteLimits.requestTimeout)
        req.cachePolicy = .reloadIgnoringLocalCacheData

        try Task.checkCancellation()
        let box = SearchTaskBox()
        let (data, response): (Data, URLResponse) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                box.setContinuation(cont)
                let task = session.dataTask(with: req) { data, response, error in
                    if let error = error {
                        let urlError = error as? URLError
                        box.complete(with: .failure(urlError?.code == .timedOut ? SearchError.timeout : error))
                        return
                    }
                    guard let data = data, let response = response else {
                        box.complete(with: .failure(SearchError.malformedData))
                        return
                    }
                    box.complete(with: .success((data, response)))
                }
                box.store(task)
                if Task.isCancelled { task.cancel() } else { task.resume() }
            }
        } onCancel: {
            box.cancel()
        }
        guard let http = response as? HTTPURLResponse else { throw SearchError.malformedData }
        guard (200..<300).contains(http.statusCode) else { throw SearchError.httpStatus(http.statusCode) }
        return try parse(data)
    }

    public static func parse(_ data: Data) throws -> [SearchResult] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any],
              let list = payload["stock"] as? [[Any]] else {
            throw SearchError.malformedData
        }
        var out: [SearchResult] = []
        for fields in list {
            guard fields.count >= 3,
                  let market = fields[0] as? String,
                  let number = fields[1] as? String,
                  let name = fields[2] as? String else { continue }
            let watch = Watch(code: market + number)
            guard watch.isValidAStock else { continue }
            let entry = SearchResult(code: watch.normalizedCode, name: name)
            if !out.contains(entry) { out.append(entry) }
        }
        return out
    }
}

/// 所有可变状态均在 lock 下访问，可安全跨并发域传递。
private final class SearchTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
    private var cancelled = false

    func setContinuation(_ c: CheckedContinuation<(Data, URLResponse), Error>) {
        lock.lock(); defer { lock.unlock() }
        if cancelled { c.resume(throwing: QuoteError.cancelled) } else { continuation = c }
    }
    func store(_ task: URLSessionTask) {
        lock.lock(); defer { lock.unlock() }
        self.task = task
        if cancelled { task.cancel() }
    }
    private func take() -> CheckedContinuation<(Data, URLResponse), Error>? {
        lock.lock(); defer { lock.unlock() }
        let c = continuation; continuation = nil; return c
    }
    func complete(with result: Result<(Data, URLResponse), Error>) { take()?.resume(with: result) }
    func cancel() {
        lock.lock()
        cancelled = true
        task?.cancel()
        let c = continuation; continuation = nil
        lock.unlock()
        c?.resume(throwing: QuoteError.cancelled)
    }
}
