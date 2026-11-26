import Foundation

@MainActor
public final class AppModel {
    let watchStore: WatchStore
    let quoteStore: QuoteStore
    let settingsStore: SettingsStore
    let session: URLSession
    /// 可注入的“当前时间”，便于测试交易时段闸门。生产用 Date.init。
    let now: () -> Date

    public private(set) var watches: [Watch] = []
    public private(set) var quotes: [String: Quote] = [:]
    public private(set) var stale = true
    public private(set) var lastError: String?
    public private(set) var source: QuoteSource = .tencent
    public private(set) var refreshInterval: Int = SettingsStore.defaultInterval

    private var onUpdate: (() -> Void)?
    private var refreshTask: Task<Void, Never>?

    public init(watchStore: WatchStore = WatchStore(), quoteStore: QuoteStore = QuoteStore(), settingsStore: SettingsStore = SettingsStore(), session: URLSession = .shared, now: @escaping () -> Date = { Date() }) {
        self.watchStore = watchStore
        self.quoteStore = quoteStore
        self.settingsStore = settingsStore
        self.session = session
        self.now = now
    }

    public func start(onUpdate: @escaping () -> Void) {
        self.onUpdate = onUpdate
        watches = watchStore.load()
        quotes = quoteStore.load()
        source = settingsStore.loadSource()
        refreshInterval = settingsStore.loadInterval()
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
        Task { await refresh(force: true) }
    }

    public func remove(code: String) {
        watches.removeAll { $0.normalizedCode == code }
        quotes[code] = nil
        persistWatches()
        persistQuotes()
        onUpdate?()
    }

    /// 设置自动刷新间隔（秒）；同时持久化并通知 UI 重建定时器。
    public func setRefreshInterval(_ seconds: Int) {
        refreshInterval = seconds
        settingsStore.saveInterval(seconds)
        onUpdate?()
    }

    /// 手动切换数据源：立即保存并重新拉取（用户主动行为，不受交易时段限制）。
    public func setSource(_ newSource: QuoteSource) {
        guard newSource != source else { return }
        source = newSource
        settingsStore.saveSource(newSource)
        Task { await refresh(force: true) }
    }

    /// 刷新行情。
    /// - force=false（自动轮询）：只在交易时段发请求。
    /// - force=true（手动刷新/用户主动操作）：任何时候都发请求。
    public func refresh(force: Bool = false) async {
        guard force || isTradingTime(now()) else {
            onUpdate?()
            return
        }
        refreshTask?.cancel()
        let task = Task {
            do {
                let fetched = try await QuoteService.fetch(codes: watches.map(\.code), source: source, session: session)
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
