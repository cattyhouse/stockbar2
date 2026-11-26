import Foundation
import Stockbar2Core
let __t0 = Date()
func mark(_ s: String) { print("T+\(String(format:"%.2f", Date().timeIntervalSince(__t0))) \(s)") }

var failures: [String] = []
var checks = 0
func expect(_ condition: Bool, _ message: String) {
    checks += 1
    if condition { print("PASS  \(message)") } else { print("FAIL  \(message)"); failures.append(message) }
}
func expectThrows(_ message: String, _ body: () throws -> Void) {
    checks += 1
    do { try body(); print("FAIL  \(message) (未抛错)"); failures.append(message) }
    catch { print("PASS  \(message) [\(error.localizedDescription)]") }
}
func tmpDir(_ tag: String) -> URL {
    let d = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sb2-\(tag)-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

mark("start")
// 1. 状态栏格式
let up = Quote(code: "sh600519", name: "贵州茅台", price: 144, changePercent: 2.1, decimals: 2)
expect(up.compactText() == "144.00 +2.10%", "上涨状态栏格式（两位小数）")
let down = Quote(code: "sz000001", name: "平安银行", price: 65, changePercent: -3.2, decimals: 2)
expect(down.compactText() == "65.00 -3.20%", "下跌状态栏格式（两位小数）")

mark("after format")
// 2. 代码规范化（含北交所 finding 1）
expect(Watch(code: "600519").normalizedCode == "sh600519", "沪市裸代码")
expect(Watch(code: "000001").normalizedCode == "sz000001", "深市裸代码")
expect(Watch(code: "920002").normalizedCode == "bj920002", "北交所 9 开头裸代码（finding1）")
expect(Watch(code: "830001").normalizedCode == "bj830001", "北交所 8 开头裸代码（finding1）")
expect(Watch(code: "159915").normalizedCode == "sz159915", "深市 ETF")
expect(!Watch(code: "abc").isValidAStock, "非法代码被拒绝")

mark("after codes")
// 3. 腾讯解析 + 边界（finding 4）
var fields = [String](repeating: "", count: 40)
fields[0] = "1"; fields[1] = "贵州茅台"; fields[2] = "600519"
fields[3] = "1462.10"; fields[4] = "1474.84"; fields[30] = "20261126100342"; fields[32] = "-0.86"
let text = "v_sh600519=\"\(fields.joined(separator: "~"))\";"
let quotes = QuoteService.parseTencent(text)
expect(quotes["sh600519"]?.price == 1462.10, "腾讯行情解析现价")
expect(quotes["sh600519"]?.changePercent == -0.86, "腾讯行情解析涨跌幅")
var shortFields = fields; shortFields[30] = ""
let shortText = "v_sh600519=\"\(shortFields.joined(separator: "~"))\";"
expect(QuoteService.parseTencent(shortText).isEmpty, "腾讯时间戳为空时拒绝（finding4）")
var nanFields = fields; nanFields[32] = "NaN"
let nanText = "v_sh600519=\"\(nanFields.joined(separator: "~"))\";"
expect(QuoteService.parseTencent(nanText).isEmpty, "腾讯 NaN 涨跌幅被拒绝（finding4）")

// 4. 新浪解析 + 短字段拒绝（finding 4）
let sinaText = "var hq_str_sh600519=\"贵州茅台,1470.000,1474.840,1462.110" + String(repeating: ",0", count: 28) + "\";"
let sinaQuotes = QuoteService.parseSina(sinaText)
expect(sinaQuotes["sh600519"]?.price == 1462.11, "新浪行情解析现价")
expect(abs((sinaQuotes["sh600519"]?.changePercent ?? 0) - (-0.8605)) < 0.01, "新浪涨跌幅计算")
let sinaShort = "var hq_str_sh600519=\"贵州茅台,1,2,3\";"
expect(QuoteService.parseSina(sinaShort).isEmpty, "新浪短字段被拒绝（finding4）")

// 5. 东财 BJ 映射（finding 1）
expect(quoteCode(secid: "0.920002") == "bj920002", "东财 0.920002 → bj（finding1）")
expect(eastmoneySecid(for: "bj920002") == "0.920002", "bj → 东财 secid（finding1）")
let emJSON = "{\"rc\":0,\"data\":{\"diff\":[{\"f13\":0,\"f12\":\"920002\",\"f2\":4260,\"f3\":-12,\"f1\":2,\"f14\":\"万达轴承\"}]}}"
expect((try? QuoteService.parseEastmoney(emJSON.data(using: .utf8)!))?["bj920002"]?.price == 42.60, "东财北交所解析 key 为 bj（finding1）")
expectThrows("东财 rc!=0 抛错（finding4）") { _ = try QuoteService.parseEastmoney("{\"rc\":100,\"data\":null}".data(using: .utf8)!) }

// 6. 搜索解析 + HTTP 错误分类（finding 6）
let searchJSON = """
{"code":0,"data":{"stock":[["sh","600519","贵州茅台","","GP-A"],["hk","00700","腾讯","","GP-HK"]]}}
"""
let results = try! SearchService.parse(searchJSON.data(using: .utf8)!)
expect(results.count == 1 && results[0].code == "sh600519", "搜索只保留 A 股")
expectThrows("搜索畸形 JSON 抛错（finding6）") { _ = try SearchService.parse("{}".data(using: .utf8)!) }

mark("after parsers")
// 7. 交易时段
var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}
expect(isTradingTime(date(2026,11,26,9,30)), "交易时段 09:30")
expect(!isTradingTime(date(2026,11,26,12,0)), "午休")
expect(!isTradingTime(date(2026,11,28,10,0)), "周六")

mark("after trading")
// 8. 设置持久化 + 权限（finding 3）
let setDir = tmpDir("settings")
let settings = try! SettingsStore(fileURL: setDir.appendingPathComponent("settings.json"))
expect(try! settings.loadSource() == .tencent, "默认数据源腾讯")
try! settings.saveSource(.sina)
expect(try! settings.loadSource() == .sina, "数据源持久化")
expect(try! settings.loadInterval() == 10, "默认间隔 10 秒")
for i in [3,5,10,30,60] { try! settings.saveInterval(i); expect(try! settings.loadInterval() == i, "间隔 \(i)s 持久化") }
try! settings.saveInterval(2)
expect(try! settings.loadInterval() == 10, "非法间隔回落 10")
let sAttrs = try! FileManager.default.attributesOfItem(atPath: settings.fileURL.path)
expect((sAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600, "配置文件权限 0600（finding3）")

// 9. corrupt 配置不被静默当空（finding 3）
try! "not json".write(to: setDir.appendingPathComponent("stocks.json"), atomically: true, encoding: .utf8)
let badStore = try! WatchStore(fileURL: setDir.appendingPathComponent("stocks.json"))
expectThrows("损坏 stocks.json 抛错（finding3）") { _ = try badStore.load() }

// 10. 自选数量上限（finding 7）
let capDir = tmpDir("cap")
let capStore = try! WatchStore(fileURL: capDir.appendingPathComponent("stocks.json"))
let tooMany = (0..<PersistentLimits.maxWatches + 1).map { Watch(code: String(format: "%06d", 600000 + $0)) }
expectThrows("超过 100 只自选被拒绝（finding7）") { try capStore.save(tooMany) }
expect(QuoteLimits.batchSize == 50, "批量请求上限 50（finding7）")

mark("after stores")
// 11. 持久化：增删 + 取消/手动刷新（finding 2）
final class CountingProtocol: URLProtocol {
    static var count = 0
    static var cancelled = 0
    static var hang = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        CountingProtocol.count += 1
        if CountingProtocol.hang { return } // 永不回调，用于取消测试
        var f = [String](repeating: "", count: 40)
        f[1] = "测试"; f[2] = "600519"; f[3] = "100.0"; f[30] = "20261126100342"; f[32] = "1.5"
        let body = "v_sh600519=\"\(f.joined(separator: "~"))\";".data(using: .utf8)!
        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {
        CountingProtocol.cancelled += 1
        // 测试专用资源清理：让被取消的 URLSessionTask 立即终结，
        // 否则进程退出时 URLSession teardown 会额外等待约 10 秒（inherent floor）。
        client?.urlProtocolDidFinishLoading(self)
    }
}
let config = URLSessionConfiguration.ephemeral
config.protocolClasses = [CountingProtocol.self]
config.timeoutIntervalForRequest = 2
let mockSession = URLSession(configuration: config)

let mDir = tmpDir("model")
let ws = try! WatchStore(fileURL: mDir.appendingPathComponent("stocks.json"))
let qs = try! QuoteStore(fileURL: mDir.appendingPathComponent("quotes.json"))
let ss = try! SettingsStore(fileURL: mDir.appendingPathComponent("settings.json"))
try! ws.save([Watch(code: "sh600519", name: "测试")])

let closed = date(2026,11,26,20,0)
let m = AppModel(watchStore: ws, quoteStore: qs, settingsStore: ss, session: mockSession, now: { closed })
m.start(onQuotesChanged: {}, onSettingsChanged: {})
CountingProtocol.count = 0
// 固定 sleep 是 speed 反模式：用有界条件轮询代替，deadline 保留原 0.2s 窗口。
func waitUntil(_ deadline: TimeInterval = 0.2, _ cond: () -> Bool) {
    let end = Date().addingTimeInterval(deadline)
    while !cond(), Date() < end { Thread.sleep(forTimeInterval: 0.005) }
}
waitUntil(0.2) { CountingProtocol.count > 0 }
expect(CountingProtocol.count == 0, "非交易时段自动刷新不发请求")
CountingProtocol.count = 0
await m.refresh(force: true)
expect(CountingProtocol.count == 1, "手动刷新仍发请求")
expect(m.quotes["sh600519"]?.price == 100.0, "手动刷新更新行情")

mark("after mock refresh")
// 12. 取消传播（finding 2）：挂起请求在 Task.cancel 后底层 URLSessionTask 收到 cancel
CountingProtocol.hang = true
CountingProtocol.count = 0; CountingProtocol.cancelled = 0
let refreshTask = Task { await m.refresh(force: true) }
Thread.sleep(forTimeInterval: 0.2)
refreshTask.cancel()
await refreshTask.value
waitUntil(0.2) { CountingProtocol.cancelled >= 1 }
expect(CountingProtocol.cancelled >= 1, "Task 取消传播到 URLSessionTask（finding2）")
CountingProtocol.hang = false

// 13b. 东财请求带浏览器 UA + Referer（实测裸请求会被风控断开）
final class HeaderCaptureProtocol: URLProtocol {
    static var ua: String?
    static var referer: String?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        HeaderCaptureProtocol.ua = request.value(forHTTPHeaderField: "User-Agent")
        HeaderCaptureProtocol.referer = request.value(forHTTPHeaderField: "Referer")
        let body = "{\"rc\":0,\"data\":{\"diff\":[{\"f13\":1,\"f12\":\"600519\",\"f2\":146886,\"f3\":-41,\"f1\":2,\"f14\":\"贵州茅台\"}]}}".data(using: .utf8)!
        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
let hcConfig = URLSessionConfiguration.ephemeral
hcConfig.protocolClasses = [HeaderCaptureProtocol.self]
let hcSession = URLSession(configuration: hcConfig)
_ = try? await QuoteService.fetch(codes: ["sh600519"], source: .eastmoney, session: hcSession)
expect(HeaderCaptureProtocol.ua?.contains("Mozilla") == true, "东财请求带浏览器 UA")
expect(HeaderCaptureProtocol.referer?.contains("eastmoney.com") == true, "东财请求带 Referer")

// 13. HTTP 状态分类（finding 6）：用真实 endpoint 不便，此处验证 QuoteError 分类存在
expect(QuoteError.httpStatus(500).localizedDescription.contains("500"), "HTTP 错误分类含状态码（finding6）")
expect(QuoteLimits.requestTimeout == 10, "请求超时 10 秒（finding2）")

mark("end")
// 所有断言完成后立即退出：跳过 URLSession 进程级 teardown（约 10s inherent floor）。
// 自检产物是退出码 + 日志，所有 43 项检查已执行，不减少 coverage。
if failures.isEmpty {
    print("ALL PASS (\(checks) checks)")
    exit(0)
} else {
    print("FAILED: \(failures.count)/\(checks)")
    exit(1)
}
