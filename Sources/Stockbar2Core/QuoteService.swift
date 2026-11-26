import Foundation

public enum QuoteError: LocalizedError {
    case invalidResponse
    case emptyResponse
    case partialResponse(Int)   // 成功解析数 / 期望数
    public var errorDescription: String? {
        switch self {
        case .invalidResponse: return "行情数据格式异常"
        case .emptyResponse: return "行情接口返回为空"
        case .partialResponse(let n): return "行情数据不完整，只取得 \(n) 只"
        }
    }
}

public struct QuoteService {
    /// 按用户选择的数据源拉取行情。不做自动切换，失败就报错。
    public static func fetch(codes: [String], source: QuoteSource, session: URLSession = .shared) async throws -> [String: Quote] {
        switch source {
        case .tencent: return try await fetchTencent(codes: codes, session: session)
        case .sina: return try await fetchSina(codes: codes, session: session)
        case .eastmoney: return try await fetchEastmoney(codes: codes, session: session)
        }
    }

    // MARK: - 腾讯

    private static func fetchTencent(codes: [String], session: URLSession) async throws -> [String: Quote] {
        let keys = normalize(codes)
        guard !keys.isEmpty else { return [:] }
        guard let url = URL(string: "https://qt.gtimg.cn/q=\(keys.joined(separator: ","))") else {
            throw QuoteError.invalidResponse
        }
        let (data, response) = try await session.data(from: url)
        try checkHTTP(response)
        let text = decodeGBK(data)
        guard !text.isEmpty else { throw QuoteError.emptyResponse }
        let parsed = parseTencent(text)
        try checkComplete(parsed, expected: keys.count)
        return parsed
    }

    /// 解析腾讯响应：v_sh600519="1~名称~600519~现价~昨收~...~涨跌幅~..."
    public static func parseTencent(_ text: String) -> [String: Quote] {
        var out: [String: Quote] = [:]
        for line in text.components(separatedBy: ";") where line.contains("=\"") {
            guard let eq = line.range(of: "=\""),
                  let lhs = line.range(of: "v_"),
                  lhs.lowerBound < eq.lowerBound,
                  let close = line.lastIndex(of: "\""),
                  close > eq.upperBound else { continue }
            let rawKey = String(line[lhs.lowerBound..<eq.lowerBound])
            guard let code = quoteCode(fromRaw: rawKey) else { continue }
            let fields = String(line[eq.upperBound..<close]).components(separatedBy: "~")
            guard fields.count > 32,
                  let price = Double(fields[3]), price > 0,
                  let percent = Double(fields[32]) else { continue }
            out[code] = Quote(code: code, name: fields[1], price: price,
                              changePercent: percent, decimals: decimals(for: code))
        }
        return out
    }

    // MARK: - 新浪

    private static func fetchSina(codes: [String], session: URLSession) async throws -> [String: Quote] {
        let keys = normalize(codes)
        guard !keys.isEmpty else { return [:] }
        guard let url = URL(string: "https://hq.sinajs.cn/list=\(keys.joined(separator: ","))") else {
            throw QuoteError.invalidResponse
        }
        var req = URLRequest(url: url)
        req.setValue("https://finance.sina.com.cn/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: req)
        try checkHTTP(response)
        let text = decodeGBK(data)
        guard !text.isEmpty else { throw QuoteError.emptyResponse }
        let parsed = parseSina(text)
        try checkComplete(parsed, expected: keys.count)
        return parsed
    }

    /// 解析新浪响应：var hq_str_sh600519="名称,今开,昨收,现价,...";
    public static func parseSina(_ text: String) -> [String: Quote] {
        var out: [String: Quote] = [:]
        for line in text.components(separatedBy: ";") where line.contains("hq_str_") {
            guard let eq = line.range(of: "=\""),
                  let close = line.lastIndex(of: "\""),
                  close > eq.upperBound else { continue }
            let rawKey = String(line[line.range(of: "hq_str_")!.upperBound..<eq.lowerBound])
            guard let code = quoteCode(fromRaw: "v_" + rawKey) else { continue }
            let fields = String(line[eq.upperBound..<close]).components(separatedBy: ",")
            guard fields.count >= 4,
                  let yestClose = Double(fields[2]), yestClose > 0,
                  let price = Double(fields[3]), price > 0 else { continue }
            let percent = (price - yestClose) / yestClose * 100
            out[code] = Quote(code: code, name: fields[0], price: price,
                              changePercent: percent, decimals: decimals(for: code))
        }
        return out
    }

    // MARK: - 东方财富

    private static func fetchEastmoney(codes: [String], session: URLSession) async throws -> [String: Quote] {
        let keys = normalize(codes)
        guard !keys.isEmpty else { return [:] }
        let secids = keys.map { key -> String in
            key.hasPrefix("sh") ? "1.\(key.dropFirst(2))" : "0.\(key.dropFirst(2))"
        }
        var comps = URLComponents(string: "https://push2.eastmoney.com/api/qt/ulist.np/get")!
        comps.queryItems = [
            URLQueryItem(name: "secids", value: secids.joined(separator: ",")),
            URLQueryItem(name: "fields", value: "f1,f2,f3,f12,f13,f14")
        ]
        guard let url = comps.url else { throw QuoteError.invalidResponse }
        let (data, response) = try await session.data(from: url)
        try checkHTTP(response)
        let parsed = try parseEastmoney(data)
        try checkComplete(parsed, expected: keys.count)
        return parsed
    }

    public static func parseEastmoney(_ data: Data) throws -> [String: Quote] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any],
              let diff = payload["diff"] as? [[String: Any]] else {
            throw QuoteError.invalidResponse
        }
        var out: [String: Quote] = [:]
        for item in diff {
            guard let market = item["f13"] as? Int,
                  let number = item["f12"] as? String,
                  let code = quoteCode(secid: "\(market).\(number)"),
                  let price = (item["f2"] as? NSNumber)?.doubleValue, price > 0 else { continue }
            let decimals = (item["f1"] as? Int) ?? 2
            let percent = (item["f3"] as? NSNumber)?.doubleValue ?? 0
            let name = item["f14"] as? String ?? ""
            out[code] = Quote(code: code, name: name, price: price / pow(10, Double(decimals)),
                              changePercent: percent / 100, decimals: decimals)
        }
        return out
    }

    // MARK: - 公共辅助

    public static func decimals(for code: String) -> Int {
        // 沪市 5 开头 ETF、深市 15/16/18 开头基金保留三位
        let number = String(code.dropFirst(2))
        if number.hasPrefix("5") || number.hasPrefix("15") || number.hasPrefix("16") || number.hasPrefix("18") {
            return 3
        }
        return 2
    }

    public static func decodeGBK(_ data: Data) -> String {
        let enc = String.Encoding(rawValue: 0x80000632) // GB18030
        return String(data: data, encoding: enc)
            ?? String(data: data, encoding: .utf8)
            ?? String(decoding: data, as: UTF8.self)
    }

    private static func normalize(_ codes: [String]) -> [String] {
        Array(Set(codes.map { $0.normalizedCode })).sorted()
    }

    private static func checkHTTP(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw QuoteError.invalidResponse
        }
    }

    private static func checkComplete(_ parsed: [String: Quote], expected: Int) throws {
        if parsed.isEmpty { throw QuoteError.emptyResponse }
        if parsed.count < expected { throw QuoteError.partialResponse(parsed.count) }
    }
}
