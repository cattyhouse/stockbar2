import Foundation

/// 运行时交易日历持久化：`~/.config/stockbar2/calendar.json`
/// 格式：`{ "2026": ["2026-01-01", ...], "2027": [...] }`
public struct CalendarStore {
    public let fileURL: URL

    public init(fileURL: URL? = nil) throws {
        if let fileURL { self.fileURL = fileURL } else {
            self.fileURL = try PersistentLimits.configDirectory()
                .appendingPathComponent("calendar.json")
        }
    }

    public func load() -> [String: Set<String>] {
        guard let data = try? PersistentLimits.readData(at: fileURL),
              let raw = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return raw.mapValues { Set($0) }
    }

    public func save(_ years: [String: Set<String>]) throws {
        let raw = years.mapValues { Array($0).sorted() }
        let data = try JSONEncoder().encode(raw)
        try PersistentLimits.writeData(data, to: fileURL)
    }
}
