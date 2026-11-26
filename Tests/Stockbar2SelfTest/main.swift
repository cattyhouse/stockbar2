import Foundation
import Stockbar2Core

var failures: [String] = []
func expect(_ condition: Bool, _ message: String) {
    if condition { print("PASS  \(message)") } else { print("FAIL  \(message)"); failures.append(message) }
}

// 1. 状态栏格式
let up = Quote(code: "sh600519", name: "贵州茅台", price: 144, changePercent: 2.1, decimals: 2)
expect(up.compactText() == "144.00 +2.1%", "上涨股票状态栏格式")
let down = Quote(code: "sz000001", name: "平安银行", price: 65, changePercent: -3.2, decimals: 2)
expect(down.compactText() == "65.00 -3.2%", "下跌股票状态栏格式")

// 2. 代码规范化
expect(Watch(code: "600519").normalizedCode == "sh600519", "沪市六位代码自动加 sh")
expect(Watch(code: "000001").normalizedCode == "sz000001", "深市六位代码自动加 sz")
expect(Watch(code: " sz300750 ").normalizedCode == "sz300750", "带前缀和空格的代码规范化")
expect(!Watch(code: "abc").isValidAStock, "非法代码被拒绝")

// 3. 腾讯行情解析（含 GBK 名称此处用 UTF-8 模拟）
var fields = [String](repeating: "", count: 40)
fields[0] = "1"; fields[1] = "贵州茅台"; fields[2] = "600519"
fields[3] = "1462.10"; fields[4] = "1474.84"; fields[32] = "-0.86"
let text = "v_sh600519=\"\(fields.joined(separator: "~"))\";"
let quotes = QuoteService.parseTencent(text)
expect(quotes["sh600519"]?.price == 1462.10, "腾讯行情解析现价")
expect(quotes["sh600519"]?.changePercent == -0.86, "腾讯行情解析涨跌幅")
expect(quotes["sh600519"]?.name == "贵州茅台", "腾讯行情解析名称")

// 4. 搜索结果解析
let searchJSON = """
{"code":0,"data":{"stock":[["sh","600519","贵州茅台","","GP-A"],["hk","00700","腾讯","","GP-HK"]]}}
"""
let results = try! SearchService.parse(searchJSON.data(using: .utf8)!)
expect(results.count == 1 && results[0].code == "sh600519", "搜索结果只保留 A 股")

// 5. 交易时段闸门
var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}
expect(isTradingTime(date(2026, 11, 26, 9, 30)), "交易时段：09:30")
expect(isTradingTime(date(2026, 11, 26, 11, 30)), "交易时段：11:30 边界")
expect(isTradingTime(date(2026, 11, 26, 13, 0)), "交易时段：13:00")
expect(!isTradingTime(date(2026, 11, 26, 12, 0)), "非交易时段：午休")
expect(!isTradingTime(date(2026, 11, 26, 15, 1)), "非交易时段：收盘后")
expect(!isTradingTime(date(2026, 11, 26, 9, 29)), "非交易时段：开盘前")
expect(!isTradingTime(date(2026, 11, 28, 10, 0)), "非交易时段：周六")

if failures.isEmpty {
    print("ALL PASS")
} else {
    print("FAILED: \(failures.count)")
    exit(1)
}
