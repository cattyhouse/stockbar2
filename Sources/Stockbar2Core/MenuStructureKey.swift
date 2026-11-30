import Foundation

/// 下拉菜单的「结构」标识：只描述菜单项集合/顺序是否变化，不含行情数值。
///
/// AppKit 对已经展开的 NSMenu 不会显示替换后的新菜单对象，
/// 所以只有结构变化才允许重建 NSMenu；行情变化必须就地更新已有 NSMenuItem 的标题。
/// 这段逻辑放在 Core，便于自检覆盖「行情跳动不得触发重建」这一回归。
public enum MenuStructureKey {
    /// - Parameters:
    ///   - watches: 当前自选列表（顺序即菜单行顺序）
    ///   - source: 行情源（结构变化后会重建菜单；当前菜单已无子菜单，但保留在 key 中防止未来回归）
    ///   - interval: 自动刷新间隔（同上）
    public static func make(watches: [Watch], source: QuoteSource, interval: Int) -> String {
        let body = watches.map { watch -> String in
            // 仅用代码/名称/显示开关作为结构标识；绝不使用价格/涨跌幅。
            let shown = watch.showInMenuBar ? "1" : "0"
            return "\(watch.normalizedCode)|\(watch.name)|\(shown)"
        }.joined(separator: ",")
        return body + "#\(source.rawValue)#\(interval)"
    }
}
