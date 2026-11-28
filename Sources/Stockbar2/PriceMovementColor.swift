import AppKit
import Stockbar2Core

/// 涨跌方向 → 文字颜色。价格与涨跌幅两列共用同一套映射，避免两处各写一份而判错。
///
/// Core 只负责判定方向（`PriceMovement`，纯 Foundation、可自检），
/// 具体颜色属于 AppKit，因此放在 UI 层。
extension PriceMovement {
    /// 涨红跌绿，平盘用中性色（不冒充涨也不冒充跌）。
    var textColor: NSColor {
        switch self {
        case .up: return .systemRed
        case .down: return .systemGreen
        case .flat: return .labelColor
        }
    }
}
