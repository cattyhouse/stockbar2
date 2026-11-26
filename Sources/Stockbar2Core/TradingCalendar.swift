import Foundation

/// A 股工作日休市日（法定节假日及调休休市）。
/// 优先级：App 内「更新交易日历」拉取并保存的运行时表 > 内置表。
public enum TradingCalendar {
    /// 2026 年内置休市日（共 19 天），作为未更新时的兜底。
    /// 数据源：api.ashareapi.com `/v1/trade-calendar?year=2026&trading_only=true`，
    /// 并与 fund.2morning.com `/api/v1/calendar/is-trading` 交叉核对。
    public static let builtin2026: Set<String> = [
        "2026-01-01", "2026-01-02",
        "2026-02-16", "2026-02-17", "2026-02-18", "2026-02-19", "2026-02-20", "2026-02-23",
        "2026-04-06",
        "2026-05-01", "2026-05-04", "2026-05-05",
        "2026-06-19",
        "2026-09-25",
        "2026-10-01", "2026-10-02", "2026-10-05", "2026-10-06", "2026-10-07"
    ]

    /// 运行时表：由 AppModel 从 CalendarStore 加载后注入；只读快照，线程安全。
    private static let lock = NSLock()
    private static var runtime: [String: Set<String>] = [:]

    public static func install(_ years: [String: Set<String>]) {
        lock.lock(); runtime = years; lock.unlock()
    }

    /// 返回某天是否为已知休市日。格式 yyyy-MM-dd（Asia/Shanghai）。
    public static func isClosed(_ date: Date) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let fmt = DateFormatter()
        fmt.calendar = cal; fmt.timeZone = cal.timeZone; fmt.dateFormat = "yyyy-MM-dd"
        let key = fmt.string(from: date)

        lock.lock()
        let years = runtime
        lock.unlock()

        let year = String(key.prefix(4))
        if let table = years[year] { return table.contains(key) }
        if year == "2026" { return builtin2026.contains(key) }
        // 未知年份：没有表时不臆断，按工作日处理。
        return false
    }
}
