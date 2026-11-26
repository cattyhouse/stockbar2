import Foundation
import Stockbar2Core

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

// 全局：注入一份日历表，避免静态状态影响交易时段相关断言
TradingCalendar.install(["2026": ["2026-01-01", "2026-01-02", "2026-02-17", "2026-10-01"]])

// 1. 状态栏格式
let up = Quote(code: "sh600519", name: "贵州茅台", price: 144, changePercent: 2.1, decimals: 2)
expect(up.compactText() == "144.00 +2.10%", "上涨状态栏格式")
let down = Quote(code: "sz000001", name: "平安银行", price: 65, changePercent: -3.2, decimals: 2)
expect(down.compactText() == "65.00 -3.20%", "下跌状态栏格式")

// 2. 代码规范化（含 BJ）
expect(Watch(code: "600519").normalizedCode == "sh600519", "沪市裸代码")
expect(Watch(code: "000001").normalizedCode == "sz000001", "深市裸代码")
expect(Watch(code: "920002").normalizedCode == "bj920002", "BJ 9 开头裸代码")
expect(Watch(code: "830001").normalizedCode == "bj830001", "BJ 8 开头裸代码")
expect(!Watch(code: "abc").isValidAStock, "非法代码被拒绝")

// 3. 数据源枚举：去掉东财，只留腾讯/新浪
expect(QuoteSource.allCases.map(\.rawValue) == ["tencent", "sina"], "两种数据源（已去掉东财）")
expect(QuoteSource.tencent.displayName == "腾讯财经", "腾讯显示名")
expect(QuoteSource.sina.displayName == "新浪财经", "新浪显示名")

// 4. 腾讯解析与边界
var fields = [String](repeating: "", count: 40)
fields[0] = "1"; fields[1] = "贵州茅台"; fields[2] = "600519"
fields[3] = "1462.10"; fields[30] = "20261126100342"; fields[32] = "-0.86"
let text = "v_sh600519=\"\(fields.joined(separator: "~"))\";"
let quotes = QuoteService.parseTencent(text)
expect(quotes["sh600519"]?.price == 1462.10, "腾讯解析现价")
expect(quotes["sh600519"]?.changePercent == -0.86, "腾讯解析涨跌幅")
var shortFields = fields; shortFields[30] = ""
expect(QuoteService.parseTencent("v_sh600519=\"\(shortFields.joined(separator: "~"))\";").isEmpty, "腾讯空时间戳拒绝")
var nanFields = fields; nanFields[32] = "NaN"
expect(QuoteService.parseTencent("v_sh600519=\"\(nanFields.joined(separator: "~"))\";").isEmpty, "腾讯 NaN 拒绝")

// 5. 新浪解析与边界
let sinaText = "var hq_str_sh600519=\"贵州茅台,1470.000,1474.840,1462.110" + String(repeating: ",0", count: 28) + "\";"
let sinaQuotes = QuoteService.parseSina(sinaText)
expect(sinaQuotes["sh600519"]?.price == 1462.11, "新浪解析现价")
expect(abs((sinaQuotes["sh600519"]?.changePercent ?? 0) - (-0.8605)) < 0.01, "新浪涨跌幅计算")
expect(QuoteService.parseSina("var hq_str_sh600519=\"贵州茅台,1,2,3\";").isEmpty, "新浪短字段拒绝")

// 6. 搜索
let searchJSON = """
{"code":0,"data":{"stock":[["sh","600519","贵州茅台","","GP-A"],["hk","00700","腾讯","","GP-HK"]]}}
"""
let results = try! SearchService.parse(searchJSON.data(using: .utf8)!)
expect(results.count == 1 && results[0].code == "sh600519", "搜索只留 A 股")
expectThrows("搜索畸形 JSON 抛错") { _ = try SearchService.parse("{}".data(using: .utf8)!) }

// 7. 交易时段
var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}
expect(isTradingTime(date(2026,11,26,9,30)), "交易时段 09:30")
expect(isTradingTime(date(2026,11,26,9,15)), "开盘集合竞价 09:15")
expect(isTradingTime(date(2026,11,26,9,25)), "开盘集合竞价 09:25")
expect(!isTradingTime(date(2026,11,26,9,26)), "9:25–9:30 不交易")
expect(!isTradingTime(date(2026,11,26,9,14)), "开盘前 09:14")
expect(isTradingTime(date(2026,11,26,14,58)), "收盘集合竞价 14:58")
expect(isTradingTime(date(2026,11,26,15,0)), "收盘 15:00 边界")
expect(!isTradingTime(date(2026,11,26,15,1)), "收盘后 15:01")
expect(!isTradingTime(date(2026,11,26,12,0)), "午休")
expect(!isTradingTime(date(2026,11,28,10,0)), "周六")
// 法定节假日休市
expect(!isTradingTime(date(2026,10,1,10,0)), "国庆 10-01 休市")
expect(!isTradingTime(date(2026,2,17,10,0)), "春节 02-17 休市")
expect(!isTradingTime(date(2026,1,2,10,0)), "元旦 01-02 休市")
expect(isTradingTime(date(2026,12,31,10,0)), "12-31 正常交易日")

// 8. 设置持久化 + 权限
let setDir = tmpDir("settings")
let settings = try! SettingsStore(fileURL: setDir.appendingPathComponent("settings.json"))
expect(try! settings.loadSource() == .tencent, "默认数据源腾讯")
try! settings.saveSource(.sina)
expect(try! settings.loadSource() == .sina, "数据源持久化")
expect(try! settings.loadInterval() == 10, "默认间隔 10")
for i in [3,5,10,30,60] { try! settings.saveInterval(i); expect(try! settings.loadInterval() == i, "间隔 \(i)s") }
try! settings.saveInterval(2)
expect(try! settings.loadInterval() == 10, "非法间隔回落 10")
let attrs = try! FileManager.default.attributesOfItem(atPath: settings.fileURL.path)
expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600, "配置权限 0600")

// 9. corrupt 分类
try! "not json".write(to: setDir.appendingPathComponent("stocks.json"), atomically: true, encoding: .utf8)
let badStore = try! WatchStore(fileURL: setDir.appendingPathComponent("stocks.json"))
expectThrows("损坏配置抛错") { _ = try badStore.load() }

// 10. 数量上限
let capDir = tmpDir("cap")
let capStore = try! WatchStore(fileURL: capDir.appendingPathComponent("stocks.json"))
let tooMany = (0..<PersistentLimits.maxWatches + 1).map { Watch(code: String(format: "%06d", 600000 + $0)) }
expectThrows("超过 100 只拒绝") { try capStore.save(tooMany) }
expect(QuoteLimits.batchSize == 50, "批量上限 50")

// 11. 刷新 + 取消（mock）
final class CountingProtocol: URLProtocol {
    static var count = 0
    static var cancelled = 0
    static var hang = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        CountingProtocol.count += 1
        if CountingProtocol.hang { return }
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
let calStore = try! CalendarStore(fileURL: mDir.appendingPathComponent("calendar.json"))
let m = AppModel(watchStore: ws, quoteStore: qs, settingsStore: ss, calendarStore: calStore, session: mockSession, now: { closed })
m.start(onQuotesChanged: {}, onSettingsChanged: {})
func waitUntil(_ deadline: TimeInterval = 0.2, _ cond: () -> Bool) {
    let end = Date().addingTimeInterval(deadline)
    while !cond(), Date() < end { Thread.sleep(forTimeInterval: 0.005) }
}
CountingProtocol.count = 0
waitUntil(0.2) { CountingProtocol.count > 0 }
expect(CountingProtocol.count == 0, "非交易时段自动刷新不发请求")
CountingProtocol.count = 0
await m.refresh(force: true)
expect(CountingProtocol.count == 1, "手动刷新发请求")
expect(m.quotes["sh600519"]?.price == 100.0, "手动刷新更新行情")

CountingProtocol.hang = true
CountingProtocol.count = 0; CountingProtocol.cancelled = 0
let t = Task { await m.refresh(force: true) }
waitUntil(0.2) { CountingProtocol.count > 0 }
t.cancel()
await t.value
waitUntil(0.2) { CountingProtocol.cancelled >= 1 }
expect(CountingProtocol.cancelled >= 1, "取消传播到 URLSessionTask")
CountingProtocol.hang = false

// 12. 状态栏符号：非交易时段 ⏸ / 交易时段异常 ⚠
expect(StatusBadge.paused.symbol == " ⏸", "暂停符号")
expect(StatusBadge.stale.symbol == " ⚠", "陈旧符号")
expect(StatusBadge.none.symbol.isEmpty, "正常无符号")
// 非交易时段（m）必须是 paused；交易时段行情正常时 none
let mClosedModel = AppModel(watchStore: ws, quoteStore: qs, settingsStore: ss, calendarStore: calStore, session: mockSession, now: { closed })
mClosedModel.start(onQuotesChanged: {}, onSettingsChanged: {})
expect(mClosedModel.badge == .paused, "非交易时段 badge=paused")

// 12b. 端到端：交易时段翻转 → 自动显示/隐藏 ⏸ 且真的暂停/恢复请求
final class StateCaptureProtocol: URLProtocol {
    static var count = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        StateCaptureProtocol.count += 1
        var f = [String](repeating: "", count: 40)
        f[1]="测试"; f[2]="600519"; f[3]="100.0"; f[30]="20261126100342"; f[32]="1.5"
        let body = "v_sh600519=\"\(f.joined(separator: "~"))\";".data(using: .utf8)!
        let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
let scConfig = URLSessionConfiguration.ephemeral
scConfig.protocolClasses = [StateCaptureProtocol.self]
let scSession = URLSession(configuration: scConfig)
let scDir = tmpDir("state")
let scWS = try! WatchStore(fileURL: scDir.appendingPathComponent("s.json"))
let scQS = try! QuoteStore(fileURL: scDir.appendingPathComponent("q.json"))
let scSS = try! SettingsStore(fileURL: scDir.appendingPathComponent("set.json"))
try! scWS.save([Watch(code:"sh600519", name:"测试")])
var trading = true                       // 可注入的时段开关
var renderCalls = 0
let scCalStore = try! CalendarStore(fileURL: scDir.appendingPathComponent("calendar.json"))
let scModel = AppModel(watchStore: scWS, quoteStore: scQS, settingsStore: scSS,
                       calendarStore: scCalStore, session: scSession, isTrading: { trading })
scModel.start(onQuotesChanged: { renderCalls += 1 }, onSettingsChanged: {})
// start() 内部会异步 refresh（@MainActor）；必须用异步等待，不能用 Thread.sleep 阻塞主线程。
for _ in 0..<50 where StateCaptureProtocol.count == 0 { try? await Task.sleep(nanoseconds: 20_000_000) }
expect(scModel.badge == .none, "交易时段：无暂停图标")
expect(StateCaptureProtocol.count >= 1, "交易时段：发出了请求")

// 到点：切到非交易时段，模拟状态检查 tick
trading = false
StateCaptureProtocol.count = 0
let before = renderCalls
scModel.checkTradingState()
expect(scModel.badge == .paused, "到点：自动显示暂停图标 ⏸")
expect(renderCalls > before, "到点：自动触发 UI 重绘")
await scModel.refresh(force: false)
expect(StateCaptureProtocol.count == 0, "非交易时段：真的停止发请求")

// 回到交易时段
trading = true
StateCaptureProtocol.count = 0
let before2 = renderCalls
scModel.checkTradingState()
expect(scModel.badge != .paused, "恢复交易：暂停图标自动消失")
expect(renderCalls > before2, "恢复交易：自动触发 UI 重绘")
await scModel.refresh(force: false)
expect(StateCaptureProtocol.count == 1, "恢复交易：请求恢复")

// 13a. 交易日历：解析 / 持久化 / 运行时表覆盖内置表
let calText = """
### A股交易日历（2026-01-01 ~ 2026-12-31）

| 日期 | 是否交易日 | 本周最后交易日 |
| --- | --- | --- |
| 2026-01-01 | 否 | 否 |
| 2026-01-02 | 否 | 否 |
| 2026-01-05 | 是 | 是 |
| 2026-01-06 | 是 | 否 |
"""
let parsedCal = try! CalendarService.parseClosedDays(calText.data(using: .utf8)!, year: 2026)
expect(parsedCal.contains("2026-01-01") && parsedCal.contains("2026-01-02"), "交易日历解析出休市日")
expect(!parsedCal.contains("2026-01-05"), "交易日不进休市表")
// 真实 API 的 JSON 信封格式（data 是转义字符串）
let envelope = "{\"ok\":true,\"data\":\"| 2026-01-05 | 是 | 否 |\\n| 2026-01-01 | 否 | 否 |\"}".data(using: .utf8)!
let fromEnvelope = try! CalendarService.parseClosedDays(envelope, year: 2026)
expect(fromEnvelope.contains("2026-01-01") && !fromEnvelope.contains("2026-01-05"), "JSON 信封格式解析")
expectThrows("空交易日数据抛错") { _ = try CalendarService.parseClosedDays("no data".data(using: .utf8)!, year: 2026) }
let csDir = tmpDir("calstore")
let cs = try! CalendarStore(fileURL: csDir.appendingPathComponent("calendar.json"))
try! cs.save(["2026": ["2026-01-01", "2026-10-01"]])
expect(cs.load()["2026"]?.contains("2026-10-01") == true, "交易日历持久化")
// 无运行时表时不臆断节假日（按工作日），10-01 会被当交易日
TradingCalendar.install([:])
expect(isTradingTime(date(2026,10,1,10,0)), "无表时按工作日判断（不臆断节假日）")
TradingCalendar.install(["2026": ["2026-10-01"]])
expect(!isTradingTime(date(2026,10,1,10,0)), "有表时 10-01 休市")

// 12c. 首次启动兜底：hasCalendarForCurrentYear 判断
let autoDir = tmpDir("auto")
let autoCS = try! CalendarStore(fileURL: autoDir.appendingPathComponent("calendar.json"))
let autoWS = try! WatchStore(fileURL: autoDir.appendingPathComponent("s.json"))
let autoQS = try! QuoteStore(fileURL: autoDir.appendingPathComponent("q.json"))
let autoSS = try! SettingsStore(fileURL: autoDir.appendingPathComponent("set.json"))
let autoNow = date(2026,11,26,10,0)
let autoModel = AppModel(watchStore: autoWS, quoteStore: autoQS, settingsStore: autoSS,
                         calendarStore: autoCS, session: mockSession, now: { autoNow })
autoModel.start(onQuotesChanged: {}, onSettingsChanged: {})
expect(!autoModel.hasCalendarForCurrentYear(), "无日历文件时需自动拉取")
try! autoCS.save(["2026": ["2026-10-01"]])
expect(autoModel.hasCalendarForCurrentYear(), "有当年日历时无需拉取")

// 12d. 状态栏显示选择：默认显示、可隐藏、持久化、旧配置兼容
let defaultWatch = Watch(code: "600519", name: "茅台")
expect(defaultWatch.showInMenuBar, "新股票默认显示")
let legacyJSON = "[{\"code\":\"sh600519\",\"name\":\"茅台\"}]".data(using: .utf8)!
let legacy = try! JSONDecoder().decode([Watch].self, from: legacyJSON)
expect(legacy.first?.showInMenuBar == true, "旧配置缺字段默认显示")
let visibilityDir = tmpDir("visibility")
let visStore = try! WatchStore(fileURL: visibilityDir.appendingPathComponent("stocks.json"))
try! visStore.save([Watch(code:"sh600519", name:"茅台"), Watch(code:"sz000001", name:"平安", showInMenuBar:false)])
let visLoaded = try! visStore.load()
expect(visLoaded.count == 2 && visLoaded[1].showInMenuBar == false, "显示状态持久化")
// statusBarQuotes 只返回勾选的股票（用 model 验证）
let visModel = AppModel(watchStore: visStore, quoteStore: qs, settingsStore: ss, calendarStore: calStore,
                        session: mockSession, now: { closed })
visModel.start(onQuotesChanged: {}, onSettingsChanged: {})
expect(visModel.statusBarQuotes().count == 1, "状态栏只显示勾选的股票")
visModel.setShowInMenuBar(code: "sz000001", show: true)
expect(visModel.statusBarQuotes().count == 2, "切换显示后状态栏包含全部")
visModel.setShowInMenuBar(code: "sh600519", show: false)
expect(visModel.statusBarQuotes().first?.0.normalizedCode == "sz000001", "单独隐藏生效")

// 13. 错误分类 + 常量
expect(QuoteError.httpStatus(500).localizedDescription.contains("500"), "HTTP 错误分类")
expect(QuoteLimits.requestTimeout == 10, "请求超时 10s")

if failures.isEmpty {
    print("ALL PASS (\(checks) checks)")
    exit(0)
} else {
    print("FAILED: \(failures.count)/\(checks)")
    exit(1)
}
