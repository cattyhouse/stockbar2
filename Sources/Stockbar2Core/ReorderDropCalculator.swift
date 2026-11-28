import Foundation

/// 拖动排序的落点换算（纯逻辑，可自检；AppKit 部分只负责把事件转成这里的入参）。
///
/// NSTableView 的落点语义是「插入到第 row 行之前」，而模型需要的是「最终下标」，
/// 从原位置往下拖时要减 1。这里把两处容易写错的换算集中起来：
/// 1. `aboveIndex`：把默认的 DropOn（落在某行正中间）改写成落到相邻边界；
/// 2. `targetIndex`：插入位 → 目标下标，并判定「拖回原位」为不动。
public struct ReorderDropCalculator: Sendable {
    public enum DropOperation: Sendable {
        /// 落在某一行正上方（默认，需要改写才能显示插入位置）
        case on
        /// 落在两行之间
        case above
    }

    public init() {}

    /// DropOn 时把落点改写到边界：往下拖写成「该行之后」，往上拖写成「该行之前」。
    /// 这样拖到行中间也能得到明确的落点，而不是被 tableView 拒绝。
    public func aboveIndex(from: Int, proposedRow row: Int, dropOperation: DropOperation) -> Int {
        guard dropOperation == .on else { return row }
        return row > from ? row + 1 : row
    }

    /// 插入位 → 目标下标；返回 nil 表示这次拖动应当被忽略（不动或入参非法）。
    /// - Parameters:
    ///   - from: 被拖动行在旧顺序中的下标
    ///   - dropRow: NSTableView 给出的插入位（"插入到第 dropRow 行之前"，可以为 rowCount）
    ///   - rowCount: 当前行数，用于越界校验
    public func targetIndex(from: Int, dropRow: Int, rowCount: Int) -> Int? {
        guard rowCount > 0 else { return nil }
        guard from >= 0, from < rowCount, dropRow >= 0, dropRow <= rowCount else { return nil }
        // 插入在自己之前或紧跟自己之后，都等于没动。
        guard dropRow != from, dropRow != from + 1 else { return nil }
        let target = dropRow > from ? dropRow - 1 : dropRow
        guard target != from else { return nil }
        return target
    }
}
