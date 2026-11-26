import Foundation

@MainActor
public final class AppModel {
    let watchStore: WatchStore
    let quoteStore: QuoteStore

    public private(set) var watches: [Watch] = []
    public private(set) var quotes: [String: Quote] = [:]
    public private(set) var stale = true
    public private(set) var lastError: String?

    private var onUpdate: (() -> Void)?
    private var refreshTask: Task<Void, Never>?

    public init(watchStore: WatchStore = WatchStore(), quoteStore: QuoteStore = QuoteStore()) {
        self.watchStore = watchStore
        self.quoteStore = quoteStore
    }

    public func start(onUpdate: @escaping () -> Void) {
        self.onUpdate = onUpdate
        watches = watchStore.load()
        quotes = quoteStore.load()
        stale = !quotes.isEmpty   // 启动展示缓存；若缓存存在则标记旧数据
        Task { await refresh() } // 内部会检查交易时段
    }

    public func setOnUpdate(_ callback: @escaping () -> Void) {
        onUpdate = callback
    }

    public func add(_ result: SearchResult) {
        guard !watches.contains(where: { $0.normalizedCode == result.code }) else { return }
        watches.append(Watch(code: result.code, name: result.name))
        persistWatches()
        Task { await refresh() }
    }

    public func remove(code: String) {
        watches.removeAll { $0.normalizedCode == code }
        quotes[code] = nil
        persistWatches()
        persistQuotes()
        onUpdate?()
    }

    /// 所有行情请求都经过交易时段闸门：非交易时段（周末、午休、盘后）一律不发请求。
    public func refresh() async {
        guard isTradingTime() else {
            onUpdate?()
            return
        }
        refreshTask?.cancel()
        let task = Task {
            do {
                let fetched = try await QuoteService.fetch(codes: watches.map(\.code))
                guard !Task.isCancelled else { return }
                quotes = fetched
                stale = false
                lastError = nil
                quoteStore.save(fetched)
            } catch {
                guard !Task.isCancelled else { return }
                stale = !quotes.isEmpty
                lastError = error.localizedDescription
            }
            onUpdate?()
        }
        refreshTask = task
        await task.value
    }

    public func menuQuotes() -> [(Watch, Quote)] {
        let unknown = Quote(code: "", name: "", price: 0, changePercent: 0, decimals: 2)
        return watches.map { watch in
            (watch, quotes[watch.normalizedCode] ?? unknown)
        }
    }

    private func persistWatches() { watchStore.save(watches) }
    private func persistQuotes() { quoteStore.save(quotes) }
}
