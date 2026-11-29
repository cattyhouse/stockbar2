import Foundation

/// 状态栏右侧的状态符号（finding: 用户需要看出自动刷新是否暂停）。
public enum StatusBadge: String {
    case none       // 交易时段、行情正常
    case paused     // 非交易时段，自动刷新已停止（正常）
    case stale      // 交易时段但行情陈旧/请求失败（异常）

    public var symbol: String {
        switch self {
        case .none: return ""
        case .paused: return " ⏸"
        case .stale: return " ⚠"
        }
    }
}

/// 手动选择的行情数据源（不做自动切换，由用户决定）。
public enum QuoteSource: String, Codable, CaseIterable, Sendable {
    case tencent
    case sina

    public var displayName: String {
        switch self {
        case .tencent: return "腾讯财经"
        case .sina: return "新浪财经"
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
    /// 是否在菜单栏显示（默认 true）
    public var showInMenuBar: Bool

    public init(code: String, name: String = "", showInMenuBar: Bool = true) {
        self.code = code
        self.name = name
        self.showInMenuBar = showInMenuBar
    }

    enum CodingKeys: String, CodingKey { case code, name, showInMenuBar }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        name = try c.decode(String.self, forKey: .name)
        // 旧配置缺字段时默认显示，保证升级后行为不变
        showInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showInMenuBar) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(code, forKey: .code)
        try c.encode(name, forKey: .name)
        try c.encode(showInMenuBar, forKey: .showInMenuBar)
    }

    public var normalizedCode: String { code.normalizedCode }
    public var searchQuery: String { normalizedCode }
    public var displayName: String { name.isEmpty ? code : name }

    /// 菜单栏里用来区分股票的名称首字（无则为空串）。
    ///
    /// 取名称的**第一个字素簇**而不是第一个 `unicodeScalar`：
    /// 「🇨🇳银行」「é」这类组合字符若按标量切会得到半个字符，菜单栏显示乱码。
    ///
    /// 名称为空（或全空白）时返回空串，**不**退回代码首字母：
    /// `sh600519` 会得到 `s`，与价格连在一起变成 `s144.00`，反而更难辨认。
    /// 去掉首尾空白是必要的：手工编辑 `stocks.json` 时很容易带入前后空格。
    public var menuBarBadge: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "" }
        return String(first)
    }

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
