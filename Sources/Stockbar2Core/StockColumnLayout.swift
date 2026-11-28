import Foundation

/// 涨跌方向：决定文字颜色。平盘必须中性，不能因为 "+0.00%" 的前缀被当成上涨。
public enum PriceMovement: Sendable, Equatable {
    case up
    case down
    case flat

    /// 按涨跌幅判定方向。0 视为平盘（含 +0.00% / -0.00%）。
    public init(changePercent: Double) {
        if changePercent > 0 {
            self = .up
        } else if changePercent < 0 {
            self = .down
        } else {
            self = .flat
        }
    }
}

/// 股票行的列布局：名称 / 代码 / 价格 / 涨跌幅。
///
/// 设置面板和菜单栏下拉列表共用这套列宽，保证两处同一列左对齐到同一个位置。
/// 名字叫「ColumnLayout」而不是「对齐」：这里只负责算列宽和拼可对齐的文本，
/// 具体画成 tab stop 还是分列视图由 UI 层决定。
public struct StockColumnLayout: Sendable {
    /// 列顺序固定：名称、代码、价格、涨跌幅。
    public enum Column: Int, CaseIterable, Sendable {
        case name, code, price, percent
    }

    /// 每列的最小宽度（字符数口径，单位是「宽字符数」）。
    public let minimumWidths: [Column: Int]
    /// 相邻列之间的间隔（同上口径）。
    public let gap: Int

    /// 默认：名称 8、代码 8、价格 9、涨跌幅 7，列间 2 个宽字符。
    /// 代码固定 8 位（sh600519），价格最多 9 位（如 12345.678），涨跌幅 7 位（+12.34%）。
    public init(minimumWidths: [Column: Int] = [
        .name: 8, .code: 8, .price: 9, .percent: 7,
    ], gap: Int = 2) {
        self.minimumWidths = minimumWidths
        self.gap = gap
    }

    public func minimumWidth(_ column: Column) -> Int {
        minimumWidths[column] ?? 0
    }

    /// 计算每一列的列宽：取「最小宽度」与「当前所有行里该列最宽内容」的较大者。
    /// 这样同一屏里同一列一定左对齐，且不会把长名字截断。
    ///
    /// - Parameter rows: 每行的四个字段文本（顺序为 名称、代码、价格、涨跌幅）。
    /// - Returns: 每列宽度（单位同 `minimumWidths`，即宽字符数）。
    public func widths(for rows: [[String]]) -> [Column: Int] {
        var widths = minimumWidths
        for row in rows {
            for column in Column.allCases {
                let field = row.indices.contains(column.rawValue) ? row[column.rawValue] : ""
                let measured = Self.displayWidth(field)
                let current = widths[column] ?? 0
                if measured > current { widths[column] = measured }
            }
        }
        return widths
    }

    /// 把一行的四个字段按给定列宽展开成用 tab 分隔的字符串。
    /// 用 tab + NSTextTab 让 AppKit 真正做列对齐，而不是靠空格凑宽度
    /// （中文字符与数字宽度不同，用空格凑必然错位）。
    ///
    /// - Parameters:
    ///   - fields: 名称、代码、价格、涨跌幅
    ///   - widths: `widths(for:)` 的结果
    public func tabSeparated(fields: [String], widths: [Column: Int]) -> String {
        var result: [String] = []
        for column in Column.allCases {
            let field = fields.indices.contains(column.rawValue) ? fields[column.rawValue] : ""
            result.append(field)
        }
        _ = widths   // 列宽只影响 tab stop 位置，不影响分段
        return result.joined(separator: "\t")
    }

    /// 每列 tab stop 的位置（单位：宽字符数，从 0 开始累积）。
    /// 最后一列不需要 tab stop（它是行尾），所以只返回前三列的位置。
    public func tabStopOffsets(widths: [Column: Int]) -> [Int] {
        var offsets: [Int] = []
        var cursor = 0
        for column in Column.allCases.dropLast() {
            cursor += (widths[column] ?? 0) + gap
            offsets.append(cursor)
        }
        return offsets
    }

    /// 显示宽度：CJK 等全角字符按 2 个宽度算，其余按 1。
    /// 只用于「取最大值算列宽」，不做像素级排版。
    public static func displayWidth(_ text: String) -> Int {
        text.reduce(0) { total, scalar in
            total + (isWide(scalar) ? 2 : 1)
        }
    }

    private static func isWide(_ scalar: Character) -> Bool {
        guard let value = scalar.unicodeScalars.first?.value else { return false }
        // CJK 统一表意文字、全角标点、常见中文符号区段。
        switch value {
        case 0x1100...0x115F,      // 韩文字母
             0x2E80...0x303E,      // CJK 部首、标点
             0x3041...0x33FF,      // 日文假名、CJK 兼容
             0x3400...0x4DBF,      // CJK 扩展 A
             0x4E00...0x9FFF,      // CJK 统一表意文字
             0xA000...0xA4CF,      // 彝文
             0xAC00...0xD7A3,      // 韩文音节
             0xF900...0xFAFF,      // CJK 兼容表意文字
             0xFE30...0xFE6F,      // CJK 兼容形式
             0xFF00...0xFF60,      // 全角形式
             0xFFE0...0xFFE6,
             0x20000...0x3FFFD:    // CJK 扩展 B+
            return true
        default:
            return false
        }
    }
}
