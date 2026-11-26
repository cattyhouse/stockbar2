import Foundation

/// A 股工作日休市日（法定节假日及调休休市），按年内置。
/// 更新方法见 README「更新交易日历」：从交易所/公开交易日历 API 拉取当年交易日，
/// 用「周一至周五 - 交易日」得到下表，再替换本数组。
public enum TradingCalendar {
    /// 2026 年 A 股工作日休市日（共 19 天）。
    /// 数据源：api.ashareapi.com `/v1/trade-calendar?year=2026&trading_only=true`，
    /// 并与 fund.2morning.com `/api/v1/calendar/is-trading` 交叉核对。
    public static let closedDays2026: Set<String> = [
        "2026-01-01", "2026-01-02",
        "2026-02-16", "2026-02-17", "2026-02-18", "2026-02-19", "2026-02-20", "2026-02-23",
        "2026-04-06",
        "2026-05-01", "2026-05-04", "2026-05-05",
        "2026-06-19",
        "2026-09-25",
        "2026-10-01", "2026-10-02", "2026-10-05", "2026-10-06", "2026-10-07"
    ]

    /// 返回某天是否为已知休市日。格式 yyyy-MM-dd（Asia/Shanghai）。
    public static func isClosed(_ date: Date) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let fmt = DateFormatter()
        fmt.calendar = cal
        fmt.timeZone = cal.timeZone
        fmt.dateFormat = "yyyy-MM-dd"
        let key = fmt.string(from: date)
        if key.hasPrefix("2026-") { return closedDays2026.contains(key) }
        // 未知年份：没有内置表时不臆断，按工作日处理（保持旧行为）。
        return false
    }
}
