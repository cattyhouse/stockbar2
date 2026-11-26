import Foundation

/// A 股工作日休市日（法定节假日及调休休市）。
/// 唯一数据源：App 内「更新交易日历」拉取并保存、或启动时自动拉取的表。
/// 无表时按工作日判断（不臆断节假日）。
public enum TradingCalendar {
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
        // 无表：不臆断节假日，按工作日处理。
        return years[year]?.contains(key) ?? false
    }
}
