import Foundation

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
        guard let url = comps.url else { return [] }
        let (data, _) = try await session.data(from: url)
        return try parse(data)
    }

    public static func parse(_ data: Data) throws -> [SearchResult] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any],
              let list = payload["stock"] as? [[Any]] else {
            return []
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
