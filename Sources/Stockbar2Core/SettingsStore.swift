import Foundation

/// 用户设置持久化（目前只有数据源选择）。文件：~/.config/stockbar2/settings.json
public struct SettingsStore {
    let fileURL: URL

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
    }

    public func loadSource() -> QuoteSource {
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return .tencent }
        return stored.source
    }

    public func saveSource(_ source: QuoteSource) {
        let stored = Stored(source: source)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
