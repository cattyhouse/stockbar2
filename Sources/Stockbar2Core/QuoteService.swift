import Foundation

public enum QuoteError: LocalizedError {
    case invalidResponse
    case emptyResponse
    public var errorDescription: String? {
        switch self {
        case .invalidResponse: return "行情数据格式异常"
        case .emptyResponse: return "行情接口返回为空"
        }
    }
}

public struct QuoteService {
    /// 腾讯公开行情，批量返回 A 股现价/涨跌幅。GBK 编码，需解码。
    public static func fetch(codes: [String], session: URLSession = .shared) async throws -> [String: Quote] {
        let keys = Array(Set(codes.map { $0.normalizedCode })).sorted()
        guard !keys.isEmpty else { return [:] }
        guard let url = URL(string: "https://qt.gtimg.cn/q=\(keys.joined(separator: ","))") else {
            throw QuoteError.invalidResponse
        }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw QuoteError.invalidResponse
        }
        let text = decodeGBK(data)
        guard !text.isEmpty else { throw QuoteError.emptyResponse }
        return parseTencent(text)
    }

    /// 解析腾讯响应。格式：v_sh600519="1~名称~600519~现价~昨收~...~涨跌幅~..."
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
            let name = fields[1]
            let decimals = code.hasPrefix("sh") && fields[2].hasPrefix("5") ? 3 : 2
            out[code] = Quote(code: code, name: name, price: price,
                              changePercent: percent, decimals: decimals)
        }
        return out
    }

    /// 东方财富批量报价（预留，目前主行情用腾讯）。
    public static func fetchEastmoney(codes: [String], session: URLSession = .shared) async throws -> [String: Quote] {
        let keys = Array(Set(codes.map { $0.normalizedCode })).sorted()
        guard !keys.isEmpty else { return [:] }
        let secids = keys.map { key -> String in
            if key.hasPrefix("sh") { return "1.\(key.dropFirst(2))" }
            return "0.\(key.dropFirst(2))"
        }
        var comps = URLComponents(string: "https://push2.eastmoney.com/api/qt/ulist.np/get")!
        comps.queryItems = [
            URLQueryItem(name: "secids", value: secids.joined(separator: ",")),
            URLQueryItem(name: "fields", value: "f1,f2,f3,f12,f13,f14")
        ]
        guard let url = comps.url else { throw QuoteError.invalidResponse }
        let (data, _) = try await session.data(from: url)
        return try parseEastmoney(data)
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

    public static func decodeGBK(_ data: Data) -> String {
        let enc = String.Encoding(rawValue: 0x80000632) // GB18030
        return String(data: data, encoding: enc)
            ?? String(data: data, encoding: .utf8)
            ?? String(decoding: data, as: UTF8.self)
    }
}
