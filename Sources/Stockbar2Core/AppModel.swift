import Foundation

@MainActor
public final class AppModel {
    public let watchStore: WatchStore
    public let quoteStore: QuoteStore
    public let settingsStore: SettingsStore
    public let calendarStore: CalendarStore
    let session: URLSession
    let now: () -> Date

    public private(set) var watches: [Watch] = []
    public private(set) var quotes: [String: Quote] = [:]
    public private(set) var stale = true
    public private(set) var lastError: String?
    public private(set) var source: QuoteSource = .tencent
    public private(set) var refreshInterval: Int = SettingsStore.defaultInterval

    /// 可注入的交易时段判断；生产用真实 isTradingTime(now())，测试可替换。
    public let isTrading: () -> Bool

    /// 状态栏符号：非交易时段显示 ⏸（自动刷新暂停），交易时段请求失败显示 ⚠。
    public var badge: StatusBadge {
        if !isTrading() { return .paused }
        return stale ? .stale : .none
    }

    /// 拆分回调（finding 5）：行情变化与设置变化分开，避免重建定时器 fan-out。
    private var onQuotesChanged: (() -> Void)?
    private var onSettingsChanged: (() -> Void)?
    private var refreshTask: Task<Void, Never>?
    /// 交易状态翻转检测：每 tick 调用；状态变化时回调 UI。
    private var lastTradingState: Bool?

    public init(
        watchStore: WatchStore,
        quoteStore: QuoteStore,
        settingsStore: SettingsStore,
        calendarStore: CalendarStore,
        session: URLSession = .shared,
        now: @escaping () -> Date = { Date() },
        isTrading: ((() -> Bool))? = nil
    ) {
        self.watchStore = watchStore
        self.quoteStore = quoteStore
        self.settingsStore = settingsStore
        self.calendarStore = calendarStore
        self.session = session
        self.now = now
        self.isTrading = isTrading ?? { isTradingTime(now()) }
    }

    /// 便利构造器：默认使用 ~/.config/stockbar2。配置目录不可用时 fatalError（启动前置条件）。
    public convenience init() {
        do {
            try self.init(
                watchStore: WatchStore(),
                quoteStore: QuoteStore(),
                settingsStore: SettingsStore(),
                calendarStore: CalendarStore()
            )
        } catch {
            fatalError("无法初始化配置目录: \(error.localizedDescription)")
        }
    }

    public func start(onQuotesChanged: @escaping () -> Void, onSettingsChanged: @escaping () -> Void) {
        self.onQuotesChanged = onQuotesChanged
        self.onSettingsChanged = onSettingsChanged
        do { watches = try watchStore.load() } catch { lastError = error.localizedDescription }
        do { quotes = try quoteStore.load() } catch { lastError = error.localizedDescription }
        do {
            source = try settingsStore.loadSource()
            refreshInterval = try settingsStore.loadInterval()
        } catch { lastError = error.localizedDescription }
        // 安装运行时交易日历。是否需要首次自动拉取由调用方（AppDelegate）决定，便于测试隔离。
        TradingCalendar.install(calendarStore.load())
        stale = !quotes.isEmpty
        lastTradingState = isTrading()
        Task { await refresh() }
    }

    /// 由独立的短周期定时器调用：只在交易状态翻转时通知 UI 重新渲染 badge。
    public func checkTradingState() {
        let current = isTrading()
        if lastTradingState != current {
            lastTradingState = current
            notifyQuotes()
        }
    }

    /// 当前年份是否已有日历表（AppDelegate 据此决定首次启动是否自动拉取）。
    public func hasCalendarForCurrentYear() -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let year = String(cal.component(.year, from: now()))
        return calendarStore.load()[year] != nil
    }

    /// 一键更新交易日历：拉取当前年 + 下一年，保存并立即生效。失败保留旧表并报错。
    public func updateCalendar() async {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let currentYear = cal.component(.year, from: now())
        var years = calendarStore.load()
        var succeeded = 0
        for year in [currentYear, currentYear + 1] {
            do {
                let closed = try await CalendarService.fetchClosedDays(year: year, session: session)
                years[String(year)] = closed
                succeeded += 1
            } catch {
                // 下一年数据尚未发布属正常；当前年失败要报错。
                if year == currentYear { lastError = error.localizedDescription }
            }
        }
        guard succeeded > 0 else { notifyQuotes(); return }
        do {
            try calendarStore.save(years)
            TradingCalendar.install(years)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        notifyQuotes()
    }

    public func add(_ result: SearchResult) {
        guard !watches.contains(where: { $0.normalizedCode == result.code }) else { return }
        guard watches.count < PersistentLimits.maxWatches else {
            lastError = ConfigError.tooManyItems(watches.count + 1).localizedDescription
            notifyQuotes()
            return
        }
        watches.append(Watch(code: result.code, name: result.name))
        do { try watchStore.save(watches) } catch { lastError = error.localizedDescription }
        Task { await refresh(force: true) }
    }

    public func remove(code: String) {
        watches.removeAll { $0.normalizedCode == code }
        quotes[code] = nil
        do {
            try watchStore.save(watches)
            try quoteStore.save(quotes)
        } catch { lastError = error.localizedDescription }
        notifyQuotes()
    }

    public func setRefreshInterval(_ seconds: Int) {
        guard SettingsStore.allowedIntervals.contains(seconds) else { return }
        refreshInterval = seconds
        do { try settingsStore.saveInterval(seconds) } catch { lastError = error.localizedDescription }
        onSettingsChanged?()
    }

    public func setSource(_ newSource: QuoteSource) {
        guard newSource != source else { return }
        source = newSource
        do { try settingsStore.saveSource(newSource) } catch { lastError = error.localizedDescription }
        onSettingsChanged?()
        Task { await refresh(force: true) }
    }

    /// force=false：交易时段内自动轮询；force=true：用户主动操作，不受时段限制。
    ///
    /// 取消语义：调用方（或 refreshTask?.cancel()）一旦取消，本方法必须**立刻**返回。
    /// URLSession 在 task.cancel() 之后并不会马上回调 completion，而是拖到 requestTimeout
    /// 才报错（实测 cancel 后仍等满 10s），所以这里用 CancelSignal 与取数任务竞争，
    /// 取消时直接返回，不等网络层。
    public func refresh(force: Bool = false) async {
        guard force || isTrading() else { notifyQuotes(); return }
        refreshTask?.cancel()
        let cancelSignal = CancelSignal()

        let task = Task {
            await withTaskCancellationHandler {
                do {
                    let fetched = try await QuoteService.fetch(codes: watches.map(\.code), source: source, session: session)
                    guard !Task.isCancelled, !cancelSignal.isCancelled else { return }
                    quotes = fetched
                    stale = false
                    lastError = nil
                    do { try quoteStore.save(fetched) } catch { lastError = error.localizedDescription }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, !cancelSignal.isCancelled else { return }
                    if let qe = error as? QuoteError, case .cancelled = qe { return }
                    stale = !quotes.isEmpty
                    lastError = error.localizedDescription
                }
                notifyQuotes()
            } onCancel: {
                cancelSignal.cancel()
            }
            cancelSignal.finish()   // 正常结束也唤醒等待者
        }
        refreshTask = task

        let wasCancelled = await withTaskCancellationHandler {
            await cancelSignal.wait()
        } onCancel: {
            cancelSignal.cancel()   // 调用方取消 => 立刻唤醒下面的 wait
        }
        if wasCancelled || cancelSignal.isCancelled {
            // 必须显式取消取数任务，否则它内部的 URLSessionTask 不会被 cancel，
            // 底层请求会挂到 requestTimeout 才结束（排查实测：不 cancel 就收不到 stopLoading）。
            task.cancel()
        }
    }

    public func menuQuotes() -> [(Watch, Quote)] {
        let unknown = Quote(code: "", name: "", price: 0, changePercent: 0, decimals: 2)
        return watches.map { watch in (watch, quotes[watch.normalizedCode] ?? unknown) }
    }

    /// 状态栏只显示勾选的股票
    public func statusBarQuotes() -> [(Watch, Quote)] {
        menuQuotes().filter { $0.0.showInMenuBar }
    }

    /// 切换某只股票是否在菜单栏显示，并持久化
    public func setShowInMenuBar(code: String, show: Bool) {
        guard let idx = watches.firstIndex(where: { $0.normalizedCode == code }) else { return }
        watches[idx].showInMenuBar = show
        do { try watchStore.save(watches) } catch { lastError = error.localizedDescription }
        notifyQuotes()
    }

    /// 拖动调整自选顺序：把 from 位置的股票移动到 to 位置（其余元素顺延）。
    /// 顺序的唯一真相是 watches/stocks.json，菜单列表与菜单栏文字都按此顺序输出。
    /// 越界或原地移动直接忽略，避免无意义的写盘与重绘。
    public func move(from: Int, to: Int) {
        guard watches.indices.contains(from), watches.indices.contains(to), from != to else { return }
        let watch = watches.remove(at: from)
        watches.insert(watch, at: to)
        do { try watchStore.save(watches) } catch { lastError = error.localizedDescription }
        notifyQuotes()
    }

    private func notifyQuotes() { onQuotesChanged?() }
}

/// 取数结束信号：区分「完成」与「被取消」，并让等待者立刻醒来。
final class CancelSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var finished = false
    private var waiters: [CheckedContinuation<Bool, Never>] = []

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    private func wake() {
        lock.lock()
        let pending = waiters
        waiters.removeAll()
        let wasCancelled = cancelled
        lock.unlock()
        for c in pending { c.resume(returning: wasCancelled) }
    }

    func cancel() {
        lock.lock()
        guard !cancelled else { lock.unlock(); return }
        cancelled = true
        lock.unlock()
        wake()
    }

    func finish() {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        lock.unlock()
        wake()
    }

    /// 返回 true 表示被取消，false 表示取数任务正常结束。
    func wait() async -> Bool {
        await withCheckedContinuation { c in
            lock.lock()
            let done = cancelled || finished
            if done { lock.unlock(); c.resume(returning: cancelled); return }
            waiters.append(c)
            lock.unlock()
        }
    }
}
