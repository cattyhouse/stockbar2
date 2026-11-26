import Foundation

/// A 股交易时段（Asia/Shanghai，周一至周五），边界包含：
/// - 09:15–09:25 开盘集合竞价
/// - 09:30–11:30 早盘连续竞价
/// - 13:00–15:00 午盘（13:00–14:57 连续竞价 + 14:57–15:00 收盘集合竞价，行情均有效）
/// 注意 09:25–09:30 不交易。
public func isTradingTime(_ date: Date = Date()) -> Bool {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let weekday = calendar.component(.weekday, from: date)
    guard weekday >= 2 && weekday <= 6 else { return false }
    // 法定节假日休市（内置年度表）
    guard !TradingCalendar.isClosed(date) else { return false }
    let minutes = calendar.component(.hour, from: date) * 60
        + calendar.component(.minute, from: date)
    // 开盘集合竞价 09:15–09:25（555–565）
    if minutes >= 555 && minutes <= 565 { return true }
    // 连续竞价 09:30–11:30（570–690）
    if minutes >= 570 && minutes <= 690 { return true }
    // 午盘 13:00–15:00（780–900），含 14:57–15:00 收盘集合竞价
    if minutes >= 780 && minutes <= 900 { return true }
    return false
}
