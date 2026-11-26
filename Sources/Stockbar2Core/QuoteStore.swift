import Foundation

/// 持久化最近一次成功行情，用于启动时立刻显示（陈旧数据标 ⚠）。
public struct QuoteStore {
    public let fileURL: URL

    public init(fileURL: URL? = nil) throws {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = try PersistentLimits.configDirectory()
                .appendingPathComponent("quotes.json")
        }
    }

    public func load() throws -> [String: Quote] {
        let data: Data
        do {
            data = try PersistentLimits.readData(at: fileURL)
        } catch ConfigError.missing {
            return [:]
        }
        guard let quotes = try? JSONDecoder().decode([String: Quote].self, from: data) else {
            throw ConfigError.corrupt
        }
        return quotes
    }

    public func save(_ quotes: [String: Quote]) throws {
        let data = try JSONEncoder().encode(quotes)
        try PersistentLimits.writeData(data, to: fileURL)
    }
}
