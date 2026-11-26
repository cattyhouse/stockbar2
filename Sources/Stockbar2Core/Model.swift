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

/// 配置/持久化错误分类（finding 3/7）。
public enum ConfigError: LocalizedError {
    case missing
    case corrupt
    case tooLarge(Int)
    case tooManyItems(Int)
    case writeFailed(String)
    case permissionDenied(String)

    public var errorDescription: String? {
        switch self {
        case .missing: return "配置文件不存在"
        case .corrupt: return "配置文件损坏"
        case .tooLarge(let n): return "配置文件过大：\(n) 字节"
        case .tooManyItems(let n): return "自选股数量超过上限：\(n)"
        case .writeFailed(let msg): return "写入失败：\(msg)"
        case .permissionDenied(let path): return "权限不足：\(path)"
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

    /// 状态栏文本：144 +2.10% / 65 -3.20%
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
    /// 把用户输入/搜索结果代码规范为行情键（sh/sz/bj + 六位代码）。
    /// 北交所代码段：9xxxxx、8xxxxx（finding 1）。
    public var normalizedCode: String {
        var c = trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let prefix = c.first, "0123456789".contains(prefix), c.count == 6 {
            let market: String
            switch prefix {
            case "9", "8": market = "bj"
            case "5", "6": market = "sh"
            default: market = "sz"
            }
            c = market + c
        }
        return c
    }
}

/// 东方财富 secid 转行情键。东财北交所用 market=0，需按代码段判定（finding 1）。
public func quoteCode(secid: String) -> String? {
    let parts = secid.split(separator: ".", maxSplits: 1)
    guard parts.count == 2, let market = Int(parts[0]) else { return nil }
    let number = String(parts[1])
    guard number.count == 6, number.allSatisfy({ $0.isNumber }) else { return nil }
    let prefix: String
    if market == 1 {
        prefix = "sh"
    } else if market == 0 {
        // 东财 push2 中北交所证券 market=0，与深市共用；按代码段区分。
        prefix = (number.hasPrefix("9") || number.hasPrefix("8")) ? "bj" : "sz"
    } else {
        return nil
    }
    return prefix + number
}

/// 行情键转东方财富 secid（finding 1）。
public func eastmoneySecid(for code: String) -> String? {
    let c = code.normalizedCode
    guard c.count == 8 else { return nil }
    let number = String(c.dropFirst(2))
    switch String(c.prefix(2)) {
    case "sh": return "1.\(number)"
    case "sz", "bj": return "0.\(number)"
    default: return nil
    }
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
