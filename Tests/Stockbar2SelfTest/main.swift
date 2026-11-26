import Foundation
import Stockbar2Core

var failures: [String] = []
func expect(_ condition: Bool, _ message: String) {
    if condition { print("PASS  \(message)") } else { print("FAIL  \(message)"); failures.append(message) }
}

// 1. 状态栏格式
let up = Quote(code: "sh600519", name: "贵州茅台", price: 144, changePercent: 2.1, decimals: 2)
expect(up.compactText() == "144.00 +2.10%", "上涨股票状态栏格式（涨跌幅两位小数）")
let down = Quote(code: "sz000001", name: "平安银行", price: 65, changePercent: -3.2, decimals: 2)
expect(down.compactText() == "65.00 -3.20%", "下跌股票状态栏格式（涨跌幅两位小数）")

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

// 6. 手动数据源：枚举与显示名
expect(QuoteSource.allCases.map(\.rawValue) == ["tencent", "sina", "eastmoney"], "三种数据源可选")
expect(QuoteSource.tencent.displayName == "腾讯财经", "腾讯显示名")
expect(QuoteSource.sina.displayName == "新浪财经", "新浪显示名")
expect(QuoteSource.eastmoney.displayName == "东方财富", "东财显示名")

// 7. 新浪行情解析：var hq_str_sh600519="名称,今开,昨收,现价,...";
let sinaText = "var hq_str_sh600519=\"贵州茅台,1470.000,1474.840,1462.110,1470.000,1462.010,1462.000,1462.100,249310,365647507.000,2026-11-26,10:03:30,00,\";"
let sinaQuotes = QuoteService.parseSina(sinaText)
expect(sinaQuotes["sh600519"]?.price == 1462.11, "新浪行情解析现价")
expect(abs((sinaQuotes["sh600519"]?.changePercent ?? 0) - (-0.8605)) < 0.01, "新浪行情解析涨跌幅")
expect(sinaQuotes["sh600519"]?.name == "贵州茅台", "新浪行情解析名称")

// 8. 东财行情解析
expect(quotes["sh600519"]?.decimals == 2, "股票保留两位小数")
let etfDecimals = QuoteService.decimals(for: "sz159915")
expect(etfDecimals == 3, "ETF 保留三位小数")

// 9. 设置持久化：数据源可保存/读取，默认腾讯
let tmpSettings = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("stockbar2-settings-\(UUID().uuidString).json")
let settings = SettingsStore(fileURL: tmpSettings)
expect(settings.loadSource() == .tencent, "默认数据源为腾讯")
settings.saveSource(.sina)
expect(settings.loadSource() == .sina, "数据源设置可持久化")
// 自动刷新间隔：默认 10 秒，支持 3/5/10/30/60（3 秒为行情数据最小更新周期）
expect(settings.loadInterval() == 10, "默认刷新间隔 10 秒")
expect(SettingsStore.allowedIntervals == [3, 5, 10, 30, 60], "可选间隔含 3 秒最小值与默认 10 秒")
for interval in [3, 5, 10, 30, 60] {
    settings.saveInterval(interval)
    expect(settings.loadInterval() == interval, "刷新间隔可设为 \(interval) 秒")
}
settings.saveInterval(2) // 低于数据更新周期，无意义，应回落
expect(settings.loadInterval() == 10, "低于 3 秒的间隔回落到默认 10 秒")
settings.saveInterval(999) // 非法值应回落到默认
expect(settings.loadInterval() == 10, "非法间隔回落到 10 秒")
// 数据源与间隔共存于同一文件
expect(settings.loadSource() == .sina, "间隔设置不影响数据源")
try? FileManager.default.removeItem(at: tmpSettings)

// 10. 自选股的增删持久化
let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("stockbar2-store-\(UUID().uuidString)", isDirectory: true)
try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
let tmpWatchStore = WatchStore(fileURL: tmpDir.appendingPathComponent("stocks.json"))
tmpWatchStore.save([Watch(code: "sh600519", name: "贵州茅台"), Watch(code: "sz000001", name: "平安银行")])
let loaded = tmpWatchStore.load()
expect(loaded.count == 2, "自选股可保存并读取")
tmpWatchStore.save(loaded.filter { $0.normalizedCode != "sz000001" })
expect(tmpWatchStore.load().map(\.normalizedCode) == ["sh600519"], "删除自选股后持久化")
try? FileManager.default.removeItem(at: tmpDir)

// 11. 手动刷新不受交易时段限制（用 mock URLSession 统计请求次数）
final class CountingProtocol: URLProtocol {
    static var count = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        CountingProtocol.count += 1
        // 返回一只股票的合法腾讯格式响应
        var fields = [String](repeating: "", count: 40)
        fields[1] = "测试"; fields[2] = "600519"; fields[3] = "100.0"; fields[32] = "1.5"
        let body = "v_sh600519=\"\(fields.joined(separator: "~"))\";".data(using: .utf8)!
        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
let config = URLSessionConfiguration.ephemeral
config.protocolClasses = [CountingProtocol.self]
let mockSession = URLSession(configuration: config)

let modelTmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sb2-force2-\(UUID().uuidString)", isDirectory: true)
try? FileManager.default.createDirectory(at: modelTmp, withIntermediateDirectories: true)
let ws2 = WatchStore(fileURL: modelTmp.appendingPathComponent("stocks.json"))
let qs2 = QuoteStore(fileURL: modelTmp.appendingPathComponent("quotes.json"))
let ss2 = SettingsStore(fileURL: modelTmp.appendingPathComponent("settings.json"))
ws2.save([Watch(code: "sh600519", name: "测试")])

let closedDate = date(2026, 11, 26, 20, 0) // 盘后
let mClosed = AppModel(watchStore: ws2, quoteStore: qs2, settingsStore: ss2, session: mockSession, now: { closedDate })
mClosed.setOnUpdate {}
// 通过 start 加载 watches；start 内部会 refresh()（非交易时段应不发请求）
CountingProtocol.count = 0
mClosed.start {}
try? await Task.sleep(nanoseconds: 200_000_000)
expect(CountingProtocol.count == 0, "非交易时段：自动刷新不发请求")

CountingProtocol.count = 0
await mClosed.refresh(force: true)
expect(CountingProtocol.count == 1, "非交易时段：手动刷新仍发请求")
expect(mClosed.quotes["sh600519"]?.price == 100.0, "手动刷新成功更新行情")
try? FileManager.default.removeItem(at: modelTmp)

if failures.isEmpty {
    print("ALL PASS")
} else {
    print("FAILED: \(failures.count)")
    exit(1)
}
