import Foundation

public struct WatchStore {
    let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL { self.fileURL = fileURL } else {
            let dir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/stockbar2", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("stocks.json")
        }
    }

    public func load() -> [Watch] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([Watch].self, from: data) else { return [] }
        return list.filter { $0.isValidAStock }
    }

    public func save(_ watches: [Watch]) {
        guard let data = try? JSONEncoder().encode(watches) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
