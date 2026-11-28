import AppKit
import Stockbar2Core

/// 用真实字体测量股票行各列宽度，供菜单与设置面板共用。
///
/// 为什么必须实测：菜单字体下 `sz300502` 与 `153.99` 的像素宽度并不相等，
/// 「字符数 × 固定点数」的估算会把列推离实际内容（实测代码列内容 63pt，
/// 估算却给出 160pt 的列位），既拉宽整条菜单又在右侧留下大片空白。
@MainActor
enum StockRowMetrics {
    /// 测量一组行的四列内容宽度，返回每列的最大值（点）。
    ///
    /// - Parameters:
    ///   - rows: 每行的四个字段（名称、代码、价格、涨跌幅）
    ///   - fonts: 每列使用的字体（名称/代码/价格/涨跌幅可不同）
    static func contentWidths(rows: [[String]], fonts: [StockColumnLayout.Column: NSFont]) -> [StockColumnLayout.Column: CGFloat] {
        var result: [StockColumnLayout.Column: CGFloat] = [:]
        for column in StockColumnLayout.Column.allCases {
            let font = fonts[column] ?? NSFont.menuFont(ofSize: 0)
            let widest = rows.reduce(CGFloat(0)) { best, row in
                let text = row.indices.contains(column.rawValue) ? row[column.rawValue] : ""
                return max(best, width(of: text, font: font))
            }
            result[column] = widest
        }
        return result
    }

    /// 单段文本在该字体下的排版宽度。
    static func width(of text: String, font: NSFont) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// 整行统一字体（菜单行只有一种字体）。
    static func uniformFonts(_ font: NSFont) -> [StockColumnLayout.Column: NSFont] {
        var fonts: [StockColumnLayout.Column: NSFont] = [:]
        for column in StockColumnLayout.Column.allCases { fonts[column] = font }
        return fonts
    }
}
