import Foundation

/// 菜单栏单只股票文字段的拼接规则（纯逻辑，可自检）。
///
/// 为什么放在 Core 而不是 UI 层：「取哪个字」「要不要留空格」「缺行情怎么显示」
/// 都是行为约定，必须能被 `make test` 覆盖；AppKit 层只负责按涨跌上色。
public enum StatusBarText {
    /// 单只股票在菜单栏里的文字段：`首字 + 价格涨跌幅`，例如 `茅144.00 +2.10%`。
    ///
    /// - 首字与正文**直接相连**，不加空格：菜单栏宽度寸土寸金，
    ///   且「首字在价格左侧」本身就是位置区分，不需要额外间隔来分隔。
    /// - 缺行情（价格为 0）时正文沿用 `代码 --`，首字照旧在前。
    /// - 名称为空时没有首字，整段与旧版本完全一致（不退回代码首字母，避免出现 `s144.00`）。
    public static func segment(watch: Watch, quote: Quote) -> String {
        let body = quote.price > 0 ? quote.compactText() : "\(watch.code) --"
        return watch.menuBarBadge + body
    }
}
