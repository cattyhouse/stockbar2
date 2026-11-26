import Foundation

/// 手动选择的行情数据源（不做自动切换，由用户决定）。
public enum QuoteSource: String, Codable, CaseIterable, Sendable {
    case tencent
    case sina
    case eastmoney

    public var displayName: String {
        switch self {
        case .tencent: return "腾讯财经"
        case .sina: return "新浪财经"
        case .eastmoney: return "东方财富"
        }
    }
}

public struct Quote: Codable, Equatable {
    public let code: String
    public var name: String
    public var price: Double
    public var changePercent: Double
    public var decimals: Int

    public init(code: String, name: String, price: Double, changePercent: Double, decimals: Int) {
        self.code = code
        self.name = name
        self.price = price
        self.changePercent = changePercent
        self.decimals = decimals
    }

    public var displayName: String { name.isEmpty ? code : name }

    /// 状态栏文本：144 +2.1% / 65 -3.2%
    public func compactText() -> String {
        "\(formatPrice(price)) \(formatPercent(changePercent))"
    }

    public func formatPrice(_ value: Double) -> String {
        String(format: "%.\(decimals)f", value)
    }

    public func formatPercent(_ value: Double) -> String {
        String(format: "%+.2f%%", value)
    }
}

public struct Watch: Codable, Equatable {
    public var code: String
    public var name: String

    public init(code: String, name: String = "") {
        self.code = code
        self.name = name
    }

    public var normalizedCode: String { code.normalizedCode }
    public var searchQuery: String { normalizedCode }
    public var displayName: String { name.isEmpty ? code : name }

    public var isValidAStock: Bool {
        let c = normalizedCode
        guard c.count == 8, ["sh", "sz", "bj"].contains(String(c.prefix(2))) else { return false }
        return c.dropFirst(2).allSatisfy { $0.isNumber }
    }
}

extension String {
    /// 把用户输入/搜索结果代码规范为行情键（sh/sz/bj + 六位代码）
    public var normalizedCode: String {
        var c = trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let prefix = c.first, "0123456789".contains(prefix), c.count == 6 {
            c = (prefix >= "5" ? "sh" : "sz") + c
        }
        return c
    }
}

/// 把东方财富 secid 转成行情键（sh/sz/bj + 六位代码）
public func quoteCode(secid: String) -> String? {
    let parts = secid.split(separator: ".", maxSplits: 1)
    guard parts.count == 2, let market = Int(parts[0]) else { return nil }
    let prefix: String
    switch market {
    case 1: prefix = "sh"
    case 0: prefix = "sz"
    default: return nil
    }
    return prefix + parts[1]
}

/// 新浪 hq_str_sh600519 / 腾讯 v_sh600519 共用的代码解析
public func quoteCode(fromRaw raw: String) -> String? {
    let lower = raw.lowercased()
    for prefix in ["hq_str_", "v_r_", "v_"] {
        if lower.hasPrefix(prefix) {
            let c = String(lower.dropFirst(prefix.count))
            if ["sh", "sz", "bj"].contains(String(c.prefix(2))) { return c }
        }
    }
    return nil
}
