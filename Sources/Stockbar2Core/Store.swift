import Foundation

public struct WatchStore {
    public let fileURL: URL

    public init(fileURL: URL? = nil) throws {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = try PersistentLimits.configDirectory()
                .appendingPathComponent("stocks.json")
        }
    }

    /// 区分 missing/corrupt/tooMany，不把错误伪装成空列表。
    public func load() throws -> [Watch] {
        let data: Data
        do {
            data = try PersistentLimits.readData(at: fileURL)
        } catch ConfigError.missing {
            return []
        }
        guard let list = try? JSONDecoder().decode([Watch].self, from: data) else {
            throw ConfigError.corrupt
        }
        let valid = list.filter { $0.isValidAStock }
        if valid.count > PersistentLimits.maxWatches {
            throw ConfigError.tooManyItems(valid.count)
        }
        return valid
    }

    public func save(_ watches: [Watch]) throws {
        if watches.count > PersistentLimits.maxWatches {
            throw ConfigError.tooManyItems(watches.count)
        }
        let data = try JSONEncoder().encode(watches)
        try PersistentLimits.writeData(data, to: fileURL)
    }
}
