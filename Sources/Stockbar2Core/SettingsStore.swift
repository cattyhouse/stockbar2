import Foundation

/// 用户设置持久化。文件：~/.config/stockbar2/settings.json
public struct SettingsStore {
    let fileURL: URL

    /// 允许的自动刷新间隔（秒）。最小 5 秒。
    public static let allowedIntervals = [5, 30, 60]
    public static let defaultInterval = 10

    public init(fileURL: URL? = nil) {
        if let fileURL { self.fileURL = fileURL } else {
            let dir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/stockbar2", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("settings.json")
        }
    }

    private struct Stored: Codable {
        var source: QuoteSource = .tencent
        var interval: Int? = nil
    }

    private func load() -> Stored {
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return Stored() }
        return stored
    }

    private func save(_ stored: Stored) {
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    public func loadSource() -> QuoteSource { load().source }

    public func saveSource(_ source: QuoteSource) {
        var stored = load()
        stored.source = source
        save(stored)
    }

    /// 读取自动刷新间隔。合法值：5/30/60 或默认 10；其他值回落到 10。
    public func loadInterval() -> Int {
        guard let interval = load().interval,
              interval == SettingsStore.defaultInterval || SettingsStore.allowedIntervals.contains(interval) else {
            return SettingsStore.defaultInterval
        }
        return interval
    }

    /// 保存自动刷新间隔；非法值回落到默认 10。
    public func saveInterval(_ interval: Int) {
        var stored = load()
        stored.interval = (interval == SettingsStore.defaultInterval || SettingsStore.allowedIntervals.contains(interval))
            ? interval : SettingsStore.defaultInterval
        save(stored)
    }
}
