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
/// 设置面板和菜单栏下拉列表共用这套列位，保证两处同一列左对齐到同一位置。
///
/// 关键设计：列宽来自**调用方实测的文本宽度**（UI 层用真实字体量），
/// 不用「字符数 × 固定点数」估算——菜单字体下中文、数字、字母宽度各不相同，
/// 估算会把列推得远离实际内容，既拉宽菜单又在右侧留下大片空白。
public struct StockColumnLayout: Sendable {
    /// 列顺序固定：名称、代码、价格、涨跌幅。
    public enum Column: Int, CaseIterable, Sendable {
        case name, code, price, percent
    }

    /// 相邻列之间的间隔（点）。
    public let gap: CGFloat

    /// - Parameter gap: 列间隔，默认 6pt。实测 6pt 足以区分中文与数字列；
    ///   再大（曾用 10pt）会明显拉宽整条菜单，再小（4pt）相邻列会挤在一起。
    public init(gap: CGFloat = 6) {
        self.gap = gap
    }

    /// 每列内容的最大实测宽度 → 每列应占的宽度（内容宽 + 间隔）。
    ///
    /// 间隔必须严格大于 0：tab stop 若落在当前光标位置之前会被自动推后（实测偏移 1.6pt，
    /// 整个后续列跟着错位），所以列宽一定要比内容宽出可见的距离。
    ///
    /// - Parameter contentWidths: 每列在当前所有行里的最大实测文本宽度。
    /// - Returns: 每列的占位宽度（点）。
    public func columnWidths(contentWidths: [Column: CGFloat]) -> [Column: CGFloat] {
        var result: [Column: CGFloat] = [:]
        let safeGap = max(gap, 1)
        for column in Column.allCases {
            let content = contentWidths[column] ?? 0
            // 内容为空的列（例如没有行情时留空的涨跌幅）不额外留间隔，避免尾部空白。
            result[column] = content > 0 ? content + safeGap : 0
        }
        return result
    }

    /// 每列左端相对行首的偏移（点）。名称列固定从 0 开始。
    ///
    /// - Parameter widths: `columnWidths(contentWidths:)` 的结果
    /// - Returns: 四列的起点偏移，长度 4，最后一项是涨跌幅列的起点。
    public func columnOffsets(widths: [Column: CGFloat]) -> [CGFloat] {
        var offsets: [CGFloat] = [0]
        var cursor: CGFloat = 0
        for column in Column.allCases.dropLast() {
            cursor += widths[column] ?? 0
            offsets.append(cursor)
        }
        return offsets
    }

    /// 一行的总宽度：前三列（含间隔）+ 最后一列内容宽（不含尾部间隔）。
    /// 用它来判断菜单还需要多少右侧空间，避免无谓留白。
    public func rowWidth(widths: [Column: CGFloat], lastColumnContent: CGFloat) -> CGFloat {
        var total: CGFloat = 0
        for column in Column.allCases.dropLast() {
            total += widths[column] ?? 0
        }
        return total + lastColumnContent
    }

    /// 把一行的四个字段用 tab 分隔。配合 `columnOffsets` 生成的 NSTextTab 做真实列对齐，
    /// 而不是靠空格凑宽度（中英文混排用空格必然错位）。
    public func tabSeparated(fields: [String]) -> String {
        Column.allCases.map { column in
            fields.indices.contains(column.rawValue) ? fields[column.rawValue] : ""
        }.joined(separator: "\t")
    }

    /// 显示宽度：CJK 等全角字符按 2 个宽度算，其余按 1。
    /// 仅在拿不到真实字体测量时作为后备估算，正常路径请用 `columnWidths(contentWidths:)`。
    public static func displayWidth(_ text: String) -> Int {
        text.reduce(0) { total, character in
            total + (isWide(character) ? 2 : 1)
        }
    }

    private static func isWide(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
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
