import Foundation

public enum QuoteError: LocalizedError {
    case invalidResponse
    case emptyResponse
    case partialResponse(Int)
    case httpStatus(Int)
    case malformedData
    case timeout
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidResponse: return "行情数据格式异常"
        case .emptyResponse: return "行情接口返回为空"
        case .partialResponse(let n): return "行情数据不完整，只取得 \(n) 只"
        case .httpStatus(let code): return "行情接口 HTTP \(code)"
        case .malformedData: return "行情数据字段异常"
        case .timeout: return "行情请求超时"
        case .cancelled: return "行情请求已取消"
        }
    }
}

/// 网络边界常量（finding 2/4/7）。
public enum QuoteLimits {
    /// 东财 push2 风控要求浏览器特征 UA。
    public static let browserUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"
    /// 单次请求总超时（秒）。行情数据 3 秒更新，10 秒足够覆盖慢网络而不会长期挂起。
    public static let requestTimeout: TimeInterval = 10
    /// 单只股票字段合理涨跌幅上限（%）；涨跌停 30% 以内，留足余量。
    public static let maxAbsChangePercent = 1000.0
    /// 单次批量请求最多代码数，避免 URL 过长（finding 7）。
    public static let batchSize = 50
}

public struct QuoteService {
    /// 按用户选择的数据源拉取行情。不做自动切换，失败就报错。
    public static func fetch(codes: [String], source: QuoteSource, session: URLSession = .shared) async throws -> [String: Quote] {
        let keys = normalize(codes)
        guard !keys.isEmpty else { return [:] }
        var result: [String: Quote] = [:]
        for batch in stride(from: 0, to: keys.count, by: QuoteLimits.batchSize) {
            let chunk = Array(keys[batch..<min(batch + QuoteLimits.batchSize, keys.count)])
            let part = try await fetchBatch(codes: chunk, source: source, session: session)
            result.merge(part) { _, new in new }
        }
        try checkComplete(result, expectedCodes: keys)
        return result
    }

    private static func fetchBatch(codes: [String], source: QuoteSource, session: URLSession) async throws -> [String: Quote] {
        switch source {
        case .tencent: return try await fetchTencent(codes: codes, session: session)
        case .sina: return try await fetchSina(codes: codes, session: session)
        case .eastmoney: return try await fetchEastmoney(codes: codes, session: session)
        }
    }

    /// 带 deadline + 取消传播的 data(for:)（finding 2）。
    private static func dataWithDeadline(for request: URLRequest, session: URLSession) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        let box = TaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                box.setContinuation(cont)
                let task = session.dataTask(with: request) { data, response, error in
                    if let error = error {
                        let urlError = error as? URLError
                        box.complete(with: .failure(urlError?.code == .cancelled ? QuoteError.cancelled : error))
                        return
                    }
                    guard let data = data, let response = response else {
                        box.complete(with: .failure(QuoteError.invalidResponse))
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
    }

    // MARK: - 腾讯

    private static func fetchTencent(codes: [String], session: URLSession) async throws -> [String: Quote] {
        let keys = normalize(codes)
        guard !keys.isEmpty else { return [:] }
        guard let url = URL(string: "https://qt.gtimg.cn/q=\(keys.joined(separator: ","))") else {
            throw QuoteError.invalidResponse
        }
        var req = URLRequest(url: url, timeoutInterval: QuoteLimits.requestTimeout)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await dataWithDeadline(for: req, session: session)
        try checkHTTP(response)
        let text = decodeGBK(data)
        guard !text.isEmpty else { throw QuoteError.emptyResponse }
        return try parseTencentChecked(text, expected: Set(keys))
    }

    /// 解析腾讯响应：v_sh600519="1~名称~600519~现价~昨收~...~涨跌幅~..."
    public static func parseTencent(_ text: String) -> [String: Quote] {
        (try? parseTencentChecked(text, expected: nil)) ?? [:]
    }

    private static func parseTencentChecked(_ text: String, expected: Set<String>?) throws -> [String: Quote] {
        var out: [String: Quote] = [:]
        for line in text.components(separatedBy: ";") where line.contains("=\"") {
            guard let eq = line.range(of: "=\""),
                  let lhs = line.range(of: "v_"),
                  lhs.lowerBound < eq.lowerBound,
                  let close = line.lastIndex(of: "\""),
                  close > eq.upperBound else { continue }
            let rawKey = String(line[lhs.lowerBound..<eq.lowerBound])
            guard let code = quoteCode(fromRaw: rawKey) else { continue }
            if let expected, !expected.contains(code) { continue }
            let fields = String(line[eq.upperBound..<close]).components(separatedBy: "~")
            // 字段数 >32；字段 2 必须与代码数字一致；字段 30 时间戳非空；数值有限（finding 4）。
            guard fields.count > 32,
                  fields[2] == String(code.dropFirst(2)),
                  !fields[30].isEmpty,
                  let price = Double(fields[3]), price.isFinite, price > 0,
                  let percent = Double(fields[32]), percent.isFinite,
                  abs(percent) <= QuoteLimits.maxAbsChangePercent else { continue }
            out[code] = Quote(code: code, name: fields[1], price: price,
                              changePercent: percent, decimals: decimals(for: code))
        }
        guard !out.isEmpty else { throw QuoteError.malformedData }
        return out
    }

    // MARK: - 新浪

    private static func fetchSina(codes: [String], session: URLSession) async throws -> [String: Quote] {
        let keys = normalize(codes)
        guard !keys.isEmpty else { return [:] }
        guard let url = URL(string: "https://hq.sinajs.cn/list=\(keys.joined(separator: ","))") else {
            throw QuoteError.invalidResponse
        }
        var req = URLRequest(url: url, timeoutInterval: QuoteLimits.requestTimeout)
        req.setValue("https://finance.sina.com.cn/", forHTTPHeaderField: "Referer")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await dataWithDeadline(for: req, session: session)
        try checkHTTP(response)
        let text = decodeGBK(data)
        guard !text.isEmpty else { throw QuoteError.emptyResponse }
        return try parseSinaChecked(text, expected: Set(keys))
    }

    public static func parseSina(_ text: String) -> [String: Quote] {
        (try? parseSinaChecked(text, expected: nil)) ?? [:]
    }

    /// 新浪 A 股快照：名称,今开,昨收,现价,...,日期,时间,...（finding 4：要求至少 32 字段）
    private static func parseSinaChecked(_ text: String, expected: Set<String>?) throws -> [String: Quote] {
        var out: [String: Quote] = [:]
        for line in text.components(separatedBy: ";") where line.contains("hq_str_") {
            guard let hdr = line.range(of: "hq_str_"),
                  let eq = line.range(of: "=\""),
                  let close = line.lastIndex(of: "\""),
                  close > eq.upperBound, hdr.upperBound <= eq.lowerBound else { continue }
            let rawKey = String(line[hdr.upperBound..<eq.lowerBound])
            guard let code = quoteCode(fromRaw: "v_" + rawKey) else { continue }
            if let expected, !expected.contains(code) { continue }
            let fields = String(line[eq.upperBound..<close]).components(separatedBy: ",")
            guard fields.count >= 32,
                  let yestClose = Double(fields[2]), yestClose.isFinite, yestClose > 0,
                  let price = Double(fields[3]), price.isFinite, price > 0 else { continue }
            let percent = (price - yestClose) / yestClose * 100
            guard percent.isFinite, abs(percent) <= QuoteLimits.maxAbsChangePercent else { continue }
            out[code] = Quote(code: code, name: fields[0], price: price,
                              changePercent: percent, decimals: decimals(for: code))
        }
        guard !out.isEmpty else { throw QuoteError.malformedData }
        return out
    }

    // MARK: - 东方财富

    private static func fetchEastmoney(codes: [String], session: URLSession) async throws -> [String: Quote] {
        let keys = normalize(codes)
        guard !keys.isEmpty else { return [:] }
        let secids = keys.compactMap { eastmoneySecid(for: $0) }
        var comps = URLComponents(string: "https://push2.eastmoney.com/api/qt/ulist.np/get")!
        comps.queryItems = [
            URLQueryItem(name: "secids", value: secids.joined(separator: ",")),
            URLQueryItem(name: "fields", value: "f1,f2,f3,f12,f13,f14")
        ]
        guard let url = comps.url else { throw QuoteError.invalidResponse }
        var req = URLRequest(url: url, timeoutInterval: QuoteLimits.requestTimeout)
        // push2 对无浏览器特征的请求会直接断开连接（实测裸 curl 连续 5 次空回复，
        // 加 UA + Referer 后立即 200），必须带正常请求头。
        req.setValue(QuoteLimits.browserUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://quote.eastmoney.com/", forHTTPHeaderField: "Referer")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await dataWithDeadline(for: req, session: session)
        try checkHTTP(response)
        return try parseEastmoneyChecked(data, expected: Set(keys))
    }

    public static func parseEastmoney(_ data: Data) throws -> [String: Quote] {
        try parseEastmoneyChecked(data, expected: nil)
    }

    private static func parseEastmoneyChecked(_ data: Data, expected: Set<String>?) throws -> [String: Quote] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rc = json["rc"] as? Int, rc == 0,
              let payload = json["data"] as? [String: Any],
              let diff = payload["diff"] as? [[String: Any]] else {
            throw QuoteError.invalidResponse
        }
        var out: [String: Quote] = [:]
        for item in diff {
            guard let market = item["f13"] as? Int,
                  let number = item["f12"] as? String,
                  let code = quoteCode(secid: "\(market).\(number)"),
                  expected?.contains(code) ?? true,
                  let price = (item["f2"] as? NSNumber)?.doubleValue, price.isFinite, price > 0 else { continue }
            let decimals = (item["f1"] as? Int) ?? 2
            guard (0...4).contains(decimals) else { continue }
            let percent = (item["f3"] as? NSNumber)?.doubleValue ?? 0
            guard percent.isFinite, abs(percent) <= QuoteLimits.maxAbsChangePercent else { continue }
            let name = item["f14"] as? String ?? ""
            out[code] = Quote(code: code, name: name, price: price / pow(10, Double(decimals)),
                              changePercent: percent / 100, decimals: decimals)
        }
        guard !out.isEmpty else { throw QuoteError.malformedData }
        return out
    }

    // MARK: - 公共辅助

    public static func decimals(for code: String) -> Int {
        let number = String(code.dropFirst(2))
        if number.hasPrefix("5") || number.hasPrefix("15") || number.hasPrefix("16") || number.hasPrefix("18") {
            return 3
        }
        return 2
    }

    public static func decodeGBK(_ data: Data) -> String {
        let enc = String.Encoding(rawValue: 0x80000632)
        return String(data: data, encoding: enc)
            ?? String(data: data, encoding: .utf8)
            ?? String(decoding: data, as: UTF8.self)
    }

    private static func normalize(_ codes: [String]) -> [String] {
        Array(Set(codes.map { $0.normalizedCode })).sorted()
    }

    private static func checkHTTP(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw QuoteError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw QuoteError.httpStatus(http.statusCode) }
    }

    private static func checkComplete(_ parsed: [String: Quote], expectedCodes: [String]) throws {
        if parsed.isEmpty { throw QuoteError.emptyResponse }
        let expected = Set(expectedCodes)
        let missing = expected.subtracting(parsed.keys)
        if !missing.isEmpty { throw QuoteError.partialResponse(parsed.count) }
    }
}

/// 用锁保护的 URLSessionTask 持有者：onCancel 与 continuation 建立可能并发发生（finding 2）。
/// cancel 必须同时 resume continuation，否则 Swift 侧会等到 URLSession 超时才返回（speed 规则 7）。
private final class TaskBox {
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

    /// 原子取出 continuation：回调与 cancel 只有一个能拿到并 resume。
    private func takeContinuation() -> CheckedContinuation<(Data, URLResponse), Error>? {
        lock.lock(); defer { lock.unlock() }
        let c = continuation
        continuation = nil
        return c
    }

    /// URLSession 回调路径：直接完整 resume（成功或错误）。
    func complete(with result: Result<(Data, URLResponse), Error>) {
        takeContinuation()?.resume(with: result)
    }

    func cancel() {
        lock.lock()
        cancelled = true
        task?.cancel()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(throwing: QuoteError.cancelled)
    }
}
