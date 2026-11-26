import Foundation

/// A 股交易时段（Asia/Shanghai，周一至周五）：
/// 09:30–11:30、13:00–15:00。边界包含。
public func isTradingTime(_ date: Date = Date()) -> Bool {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let weekday = calendar.component(.weekday, from: date)
    guard weekday >= 2 && weekday <= 6 else { return false }
    let minutes = calendar.component(.hour, from: date) * 60
        + calendar.component(.minute, from: date)
    return (minutes >= 570 && minutes <= 690) || (minutes >= 780 && minutes <= 900)
}
