import Foundation

/// 持久化最近一次成功行情，用于启动时立刻显示（陈旧数据标 ⚠）。
public struct QuoteStore {
    let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL { self.fileURL = fileURL } else {
            let dir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/stockbar2", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("quotes.json")
        }
    }

    public func load() -> [String: Quote] {
        guard let data = try? Data(contentsOf: fileURL),
              let quotes = try? JSONDecoder().decode([String: Quote].self, from: data) else { return [:] }
        return quotes
    }

    public func save(_ quotes: [String: Quote]) {
        guard let data = try? JSONEncoder().encode(quotes) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
