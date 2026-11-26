import Foundation

public enum CalendarError: LocalizedError {
    case httpStatus(Int)
    case malformedData
    case noTradingDays
    public var errorDescription: String? {
        switch self {
        case .httpStatus(let code): return "交易日历 HTTP \(code)"
        case .malformedData: return "交易日历返回数据异常"
        case .noTradingDays: return "交易日历无交易日数据（可能尚未发布）"
        }
    }
}

/// 交易日历拉取：从 ashareapi 取全年交易日，用「周一至周五 − 交易日」得到工作日休市日。
public enum CalendarService {
    public static func fetchClosedDays(year: Int, session: URLSession = .shared) async throws -> Set<String> {
        guard let url = URL(string: "https://api.ashareapi.com/v1/trade-calendar?year=\(year)&trading_only=true") else {
            throw CalendarError.malformedData
        }
        var req = URLRequest(url: url, timeoutInterval: QuoteLimits.requestTimeout)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let box = CalendarTaskBox()
        let (data, response): (Data, URLResponse) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                box.setContinuation(cont)
                let task = session.dataTask(with: req) { data, response, error in
                    if let error = error {
                        box.complete(with: .failure(error))
                        return
                    }
                    guard let data = data, let response = response else {
                        box.complete(with: .failure(CalendarError.malformedData))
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
        guard let http = response as? HTTPURLResponse else { throw CalendarError.malformedData }
        guard (200..<300).contains(http.statusCode) else { throw CalendarError.httpStatus(http.statusCode) }
        return try parseClosedDays(data, year: year)
    }

    /// 解析 "### ...\n| 日期 | 是否交易日 |...\n| 2026-01-05 | 是 |..." 表格。
    public static func parseClosedDays(_ data: Data, year: Int) throws -> Set<String> {
        // API 返回 JSON 信封，表格在 data 字段（字符串）；也兼容直接传表格文本。
        let text: String
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let table = json["data"] as? String {
            text = table
        } else if let raw = String(data: data, encoding: .utf8) {
            text = raw
        } else {
            throw CalendarError.malformedData
        }
        var trading: Set<String> = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            // 表格行形如 "| 2026-01-05 | 是 | ... |"；split 后日期可能在 parts[0] 或 parts[1]（取决于首尾是否带 |）。
            guard let idx = parts.firstIndex(where: { $0.hasPrefix("\(year)-") }), idx + 1 < parts.count else { continue }
            if parts[idx + 1] == "是" { trading.insert(parts[idx]) }
        }
        guard !trading.isEmpty else { throw CalendarError.noTradingDays }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        guard let start = cal.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = cal.date(from: DateComponents(year: year, month: 12, day: 31)) else {
            throw CalendarError.malformedData
        }
        var closed: Set<String> = []
        var day = start
        let fmt = DateFormatter()
        fmt.calendar = cal; fmt.timeZone = cal.timeZone; fmt.dateFormat = "yyyy-MM-dd"
        while day <= end {
            let w = cal.component(.weekday, from: day)
            if w >= 2 && w <= 6 {
                let key = fmt.string(from: day)
                if !trading.contains(key) { closed.insert(key) }
            }
            day = cal.date(byAdding: .day, value: 1, to: day)!
        }
        return closed
    }
}

private final class CalendarTaskBox: @unchecked Sendable {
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
