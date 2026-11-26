import Foundation

/// 用户设置持久化。文件：~/.config/stockbar2/settings.json
public struct SettingsStore {
    public let fileURL: URL

    public static let allowedIntervals = [3, 5, 10, 30, 60]
    public static let defaultInterval = 10

    public init(fileURL: URL? = nil) throws {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = try PersistentLimits.configDirectory()
                .appendingPathComponent("settings.json")
        }
    }

    private struct Stored: Codable {
        var source: QuoteSource? = nil
        var interval: Int? = nil
    }

    private func loadStored() throws -> Stored {
        let data: Data
        do {
            data = try PersistentLimits.readData(at: fileURL)
        } catch ConfigError.missing {
            return Stored()
        }
        guard let stored = try? JSONDecoder().decode(Stored.self, from: data) else {
            throw ConfigError.corrupt
        }
        return stored
    }

    private func saveStored(_ stored: Stored) throws {
        let data = try JSONEncoder().encode(stored)
        try PersistentLimits.writeData(data, to: fileURL)
    }

    public func loadSource() throws -> QuoteSource {
        try loadStored().source ?? .tencent
    }

    public func saveSource(_ source: QuoteSource) throws {
        var stored = try loadStored()
        stored.source = source
        try saveStored(stored)
    }

    public func loadInterval() throws -> Int {
        guard let interval = try loadStored().interval,
              SettingsStore.allowedIntervals.contains(interval) else {
            return SettingsStore.defaultInterval
        }
        return interval
    }

    public func saveInterval(_ interval: Int) throws {
        var stored = try loadStored()
        stored.interval = SettingsStore.allowedIntervals.contains(interval)
            ? interval : SettingsStore.defaultInterval
        try saveStored(stored)
    }
}
