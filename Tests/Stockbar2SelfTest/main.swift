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

// 1b. 菜单栏首字：取名称第一个字素簇，空名称不退回代码
let maotai = Watch(code: "sh600519", name: "贵州茅台")
expect(maotai.menuBarBadge == "贵", "中文名称首字")
expect(Watch(code: "sh600519", name: " 平安银行 ").menuBarBadge == "平", "首字去掉前后空白")
expect(Watch(code: "sh600519", name: "Apple").menuBarBadge == "A", "英文名称首字")
expect(Watch(code: "sh600519", name: "").menuBarBadge == "", "空名称不显示首字（不退回代码首字母）")
expect(Watch(code: "sh600519", name: "   ").menuBarBadge == "", "全空白名称不显示首字")
expect(Watch(code: "sh600519", name: "🇨🇳银行").menuBarBadge == "🇨🇳", "首字按字素簇取（国旗不被拆开）")
expect(Watch(code: "sh600519", name: "e\u{301}clair").menuBarBadge == "e\u{301}", "首字按字素簇取（组合音标不被拆开）")
// 与价格拼接：首字直接相邻，不加空格
expect(StatusBarText.segment(watch: maotai, quote: up) == "贵144.00 +2.10%", "有行情：首字紧贴价格")
expect(StatusBarText.segment(watch: maotai, quote: up).hasPrefix("贵144.00"), "首字在价格左侧")
// 缺行情：仍显示代码 + --，首字照旧在前
expect(StatusBarText.segment(watch: maotai, quote: Quote(code: "sh600519", name: "", price: 0, changePercent: 0, decimals: 2)) == "贵sh600519 --", "缺行情：首字 + 代码 + --")
// 名称为空时整段不得有多余空白
expect(StatusBarText.segment(watch: Watch(code: "sh600519"), quote: up) == "144.00 +2.10%", "无名称时状态栏与旧行为一致")
// ETF 三位小数保持
expect(StatusBarText.segment(watch: maotai, quote: Quote(code: "sh600519", name: "", price: 3.456, changePercent: 0, decimals: 3)) == "贵3.456 +0.00%", "价格精度不受首字影响")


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
        if CountingProtocol.hang {
            // 挂起的请求被取消时，要让 URLSession 真正结束这个 task，
            // 否则它会一直挂到 timeout（真实实现里由 task.cancel() 触发 stopLoading）。
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }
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

// 取消回归：用独立的 model + session，避免与上面的成功刷新相互干扰。
// 关键断言：取消后 refresh 必须立刻返回（旧实现要等满 URLSession 的 requestTimeout，
// 实测 10s）；且取消要真的传到 URLSessionTask（stopLoading 被调用）。
let cancelCfg = URLSessionConfiguration.ephemeral
cancelCfg.protocolClasses = [CountingProtocol.self]
cancelCfg.timeoutIntervalForRequest = 2
let cancelSession = URLSession(configuration: cancelCfg)
let cancelDir = tmpDir("cancel")
let cancelWS = try! WatchStore(fileURL: cancelDir.appendingPathComponent("stocks.json"))
try! cancelWS.save([Watch(code: "sh600519", name: "测试")])
let cancelModel = AppModel(
    watchStore: cancelWS,
    quoteStore: try! QuoteStore(fileURL: cancelDir.appendingPathComponent("quotes.json")),
    settingsStore: try! SettingsStore(fileURL: cancelDir.appendingPathComponent("settings.json")),
    calendarStore: try! CalendarStore(fileURL: cancelDir.appendingPathComponent("calendar.json")),
    session: cancelSession,
    now: { closed }
)
// 必须先 start()：否则 watches 为空，fetch 会因空列表直接返回，请求根本发不出去。
// isTrading 用恒 false 的 closed 时间即可，下面都用 force: true 强制刷新。
cancelModel.start(onQuotesChanged: {}, onSettingsChanged: {})
expect(cancelModel.watches.count == 1, "取消测试：model 已加载自选")

CountingProtocol.hang = true
CountingProtocol.count = 0
CountingProtocol.cancelled = 0
let cancelTask = Task { await cancelModel.refresh(force: true) }
// URLSession 的 URLProtocol 回调是异步投递的，用 Task.sleep 让出即可命中（实测约 20ms）。
for _ in 0..<50 where CountingProtocol.count == 0 {
    try? await Task.sleep(nanoseconds: 20_000_000)
}
expect(CountingProtocol.count == 1, "取消测试：请求已发出")
let cancelStart = Date()
cancelTask.cancel()
await cancelTask.value
let cancelElapsed = Date().timeIntervalSince(cancelStart)
expect(cancelElapsed < 1.0, "取消后立刻返回（实测 \(String(format: "%.2f", cancelElapsed))s，不应接近 timeout）")
for _ in 0..<50 where CountingProtocol.cancelled == 0 {
    try? await Task.sleep(nanoseconds: 20_000_000)
}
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

// 12e. 拖动调整顺序：move 语义 + 持久化 + 菜单/状态栏顺序联动
let orderDir = tmpDir("order")
let orderWS = try! WatchStore(fileURL: orderDir.appendingPathComponent("stocks.json"))
let orderQS = try! QuoteStore(fileURL: orderDir.appendingPathComponent("q.json"))
let orderSS = try! SettingsStore(fileURL: orderDir.appendingPathComponent("set.json"))
try! orderWS.save([
    Watch(code: "sh600519", name: "茅台"),
    Watch(code: "sz000001", name: "平安"),
    Watch(code: "sz000002", name: "万科"),
])
var orderRenders = 0
let orderModel = AppModel(watchStore: orderWS, quoteStore: orderQS, settingsStore: orderSS,
                          calendarStore: calStore, session: mockSession, now: { closed })
orderModel.start(onQuotesChanged: { orderRenders += 1 }, onSettingsChanged: {})
@MainActor func orderCodes() -> [String] { orderModel.watches.map(\.normalizedCode) }
expect(orderCodes() == ["sh600519", "sz000001", "sz000002"], "启动按 stocks.json 顺序")

// 下移：第 0 行放到第 1 行之后
let beforeMove = orderRenders
orderModel.move(from: 0, to: 1)
expect(orderCodes() == ["sz000001", "sh600519", "sz000002"], "move(0→1) 下移一位")
expect(orderRenders > beforeMove, "移动后触发 UI 重绘")
expect(orderModel.menuQuotes().map { $0.0.normalizedCode } == orderCodes(), "菜单顺序跟随 watches")
expect(orderModel.statusBarQuotes().map { $0.0.normalizedCode } == orderCodes(), "状态栏顺序跟随 watches")
expect(try! orderWS.load().map(\.normalizedCode) == orderCodes(), "移动后立即持久化")

// 上移：第 2 行放到第 0 行（原第 2 位）
orderModel.move(from: 2, to: 0)
expect(orderCodes() == ["sz000002", "sz000001", "sh600519"], "move(2→0) 拖到首位")

// 首尾互换
orderModel.move(from: 0, to: 2)
expect(orderCodes() == ["sz000001", "sh600519", "sz000002"], "move(0→2) 拖到末位")

// 非法入参不改顺序、不重绘、不写盘
let guardRenders = orderRenders
orderModel.move(from: 1, to: 1)
expect(orderCodes() == ["sz000001", "sh600519", "sz000002"], "move 同行无副作用")
orderModel.move(from: -1, to: 0)
orderModel.move(from: 0, to: 3)
orderModel.move(from: 3, to: 0)
expect(orderCodes() == ["sz000001", "sh600519", "sz000002"], "move 越界被忽略")
expect(orderRenders == guardRenders, "无变化的 move 不触发重绘")

// 隐藏的股票不参与？参与：顺序与 showInMenuBar 正交
orderModel.setShowInMenuBar(code: "sh600519", show: false)
orderModel.move(from: 2, to: 0)
expect(orderCodes() == ["sz000002", "sz000001", "sh600519"], "隐藏股票同样可移动")
expect(orderModel.statusBarQuotes().map { $0.0.normalizedCode } == ["sz000002", "sz000001"], "状态栏顺序仍跟随（过滤隐藏）")
expect(try! orderWS.load()[2].showInMenuBar == false, "移动不影响显示开关")

// 只有一只股票时 move 安全
let singleDir = tmpDir("single")
let singleWS = try! WatchStore(fileURL: singleDir.appendingPathComponent("stocks.json"))
try! singleWS.save([Watch(code: "sh600519", name: "茅台")])
let singleModel = AppModel(watchStore: singleWS, quoteStore: orderQS, settingsStore: orderSS,
                           calendarStore: calStore, session: mockSession, now: { closed })
singleModel.start(onQuotesChanged: {}, onSettingsChanged: {})
singleModel.move(from: 0, to: 0)
expect(singleModel.watches.count == 1, "单只股票 move 不崩溃")


// 12f. 拖动落点换算：DropOn 改写、插入位 → 目标下标
let gapCalc = ReorderDropCalculator()
// 把第 0 行往下拖到第 2 行上半区：row=2 => 目标下标 1
expect(gapCalc.targetIndex(from: 0, dropRow: 2, rowCount: 3) == 1, "拖到 row=2 上方 => 下标 1")
// 把第 2 行往上拖到第 0 行上方
expect(gapCalc.targetIndex(from: 2, dropRow: 0, rowCount: 3) == 0, "拖到 row=0 上方 => 下标 0")
// 落在原位置或其后一位：等价于不动
expect(gapCalc.targetIndex(from: 1, dropRow: 1, rowCount: 3) == nil, "落在自己上方 => 不动")
expect(gapCalc.targetIndex(from: 1, dropRow: 2, rowCount: 3) == nil, "落在自己下方 => 不动")
// DropOn 改写：拖到下方行中间 => 该行之后
expect(gapCalc.aboveIndex(from: 0, proposedRow: 1, dropOperation: .on) == 2, "DropOn 向下改写为 row+1")
expect(gapCalc.aboveIndex(from: 2, proposedRow: 1, dropOperation: .on) == 1, "DropOn 向上改写为 row")
expect(gapCalc.aboveIndex(from: 0, proposedRow: 2, dropOperation: .above) == 2, "DropAbove 不改写")
// 越界与非法来源
expect(gapCalc.targetIndex(from: -1, dropRow: 0, rowCount: 3) == nil, "非法来源忽略")
expect(gapCalc.targetIndex(from: 5, dropRow: 0, rowCount: 3) == nil, "来源越界忽略")
expect(gapCalc.targetIndex(from: 0, dropRow: 9, rowCount: 3) == nil, "落点越界忽略")
// 空表与首尾完整拖动
expect(gapCalc.targetIndex(from: 0, dropRow: 0, rowCount: 0) == nil, "空表忽略拖动")
expect(gapCalc.targetIndex(from: 0, dropRow: 3, rowCount: 3) == 2, "拖到最末尾 => 下标 2")
expect(gapCalc.targetIndex(from: 2, dropRow: 0, rowCount: 3) == 0, "拖到最前 => 下标 0")


// 12g. 列布局：名称/代码/价格/涨跌幅 各自左对齐，靠 tab stop 而不是空格凑
let layout = StockColumnLayout(gap: 10)   // 测试用显式 gap，不受实现默认值变更影响
// displayWidth 仅作后备估算：中文按 2，ASCII 按 1
expect(StockColumnLayout.displayWidth("茅台") == 4, "中文按 2 宽计算")
expect(StockColumnLayout.displayWidth("sh600519") == 8, "代码按 1 宽计算")

// 列起点 = 前一列起点 + 前一列「实际内容宽」+ gap。
// 回归：曾用「内容宽 + gap」累加，各列内容长短不同时会把多余宽度堆到某一处，
// 实测出现 25.4 / 3.4 / 6.4 这种忽宽忽窄的列间距。
let content: [StockColumnLayout.Column: CGFloat] = [.name: 52, .code: 63, .price: 41, .percent: 47]
let offsets = layout.columnOffsets(contentWidths: content)
expect(offsets.count == 4, "四列各有一个起点")
expect(offsets[0] == 0, "名称列起点为 0")
expect(offsets[1] == 62, "代码列起点 = 52+10 = 62，实测 \(offsets[1])")
expect(offsets[2] == 135, "价格列起点 = 62+63+10 = 135，实测 \(offsets[2])")
expect(offsets[3] == 186, "涨跌幅列起点 = 135+41+10 = 186，实测 \(offsets[3])")

// 关键：每两列之间的空隙必须严格等于 gap（不因内容长短而变）
var gaps: [CGFloat] = []
for index in 0..<3 {
    let column = StockColumnLayout.Column.allCases[index]
    let columnEnd = offsets[index] + (content[column] ?? 0)
    gaps.append(offsets[index + 1] - columnEnd)
}
expect(gaps == [10, 10, 10], "三处列间空隙都等于 gap=10，实测 \(gaps)")

// 列占位宽（含 gap）仍用于需要"占位"语义的场合
let widths = layout.columnWidths(contentWidths: content)
expect(widths[.name] == 62, "名称列占位宽 = 内容 52 + 间隔 10")
expect(widths[.percent] == 57, "涨跌幅列占位宽 = 内容 47 + 间隔 10")

// 行宽 = 列起点(末列) + 末列内容宽，不含末列之后的间隔
let rowW = layout.rowWidth(widths: widths, lastColumnContent: 47)
expect(rowW == 233, "行宽 = 前三列占位(62+73+51) + 末列内容 47 = 233，实测 \(rowW)")

// 空列不留间隔，避免尾部空出无意义宽度
let emptyLast = layout.columnWidths(contentWidths: [.name: 52, .percent: 0])
expect(emptyLast[.percent] == 0, "无涨跌幅时该列不占宽度")

// 行内用 tab 分列，不用空格凑
let line = layout.tabSeparated(fields: ["贵州茅台", "sh600519", "1462.10", "-0.86%"])
expect(line == "贵州茅台\tsh600519\t1462.10\t-0.86%", "行文本用 tab 分列，不用空格凑")
expect(!line.contains("  "), "不存在连续空格凑对齐")
expect(layout.tabSeparated(fields: []) == "\t\t\t", "空字段保持四列结构")

// gap 可调：只影响列间宽松程度
let tight = StockColumnLayout(gap: 4)
let tightOffsets = tight.columnOffsets(contentWidths: content)
expect(tightOffsets[1] == 56, "gap=4 时代码列起点 = 56（间隔可缩小）")
expect(tightOffsets[1] < offsets[1], "更小的 gap 得到更靠左的列起点")
// 默认 gap 必须足够宽松：回归，避免又回到拥挤的 6pt
expect(StockColumnLayout().gap == 14, "默认列间隔为 14pt（列间不拥挤）")
// 列起点必须比前一列内容末端至少多出 gap（回归：紧贴内容会被 NSTextField 判为放不下而省略）
let span = StockColumnLayout(gap: 14).columnOffsets(contentWidths: [.name: 51.6, .code: 63, .price: 55, .percent: 55])
expect(abs((span[1] - 51.6) - 14) < 0.001, "第二列起点距名称内容末端正好是 gap，不会紧贴")
// 列起点必须严格大于内容末端：tab stop 落在光标之前会被系统推后
let zeroGap = StockColumnLayout(gap: 0).columnOffsets(contentWidths: [.name: 52])
expect(zeroGap[1] > 52, "gap=0 时列起点仍须大于内容宽（否则 tab stop 被推后）")

// 12h. 涨跌方向判定：平盘必须中性（回归：曾把 +0.00% 判成上涨而染红）
expect(PriceMovement(changePercent: 2.45) == .up, "上涨 => up")
expect(PriceMovement(changePercent: -0.86) == .down, "下跌 => down")
expect(PriceMovement(changePercent: 0) == .flat, "0 涨跌幅 => 平盘")
expect(PriceMovement(changePercent: 0.0) == .flat, "+0.00% 也是平盘")
expect(PriceMovement(changePercent: -0.0) == .flat, "-0.00% 也是平盘")
expect(PriceMovement(changePercent: 0.004) == .up, "极小正值仍是上涨")
expect(PriceMovement(changePercent: -0.004) == .down, "极小负值仍是下跌")

// 13. 下拉菜单结构 key：行情变化不得触发 NSMenu 重建（v0.12.1 回归）
// 背景：AppKit 对已展开的 NSMenu 不会显示替换后的新对象；旧实现把价格/涨跌幅
// 放进 key，导致每轮行情刷新都 rebuildMenu()，菜单展开时价格看上去永远不变。
let keyWatches = [Watch(code: "sh600519", name: "贵州茅台"), Watch(code: "sz000001", name: "平安银行")]
let keyBase = MenuStructureKey.make(watches: keyWatches, source: .tencent, interval: 3)
let keySameQuotes = MenuStructureKey.make(watches: keyWatches, source: .tencent, interval: 3)
expect(keyBase == keySameQuotes, "结构 key 对同一结构稳定")
expect(!keyBase.contains("144") && !keyBase.contains("2.1"), "结构 key 不含价格/涨跌幅数值")

// 顺序变化必须触发重建
let keyReordered = MenuStructureKey.make(watches: keyWatches.reversed(), source: .tencent, interval: 3)
expect(keyReordered != keyBase, "自选顺序变化触发菜单重建")

// 显示开关变化必须触发重建（菜单行数会变）
var hiddenWatches = keyWatches
hiddenWatches[0].showInMenuBar = false
let keyHidden = MenuStructureKey.make(watches: hiddenWatches, source: .tencent, interval: 3)
expect(keyHidden != keyBase, "显示开关变化触发菜单重建")

// 数据源/间隔变化必须触发重建（设置项仍是菜单的一部分）
expect(MenuStructureKey.make(watches: keyWatches, source: .sina, interval: 3) != keyBase, "数据源变化触发菜单重建")
expect(MenuStructureKey.make(watches: keyWatches, source: .tencent, interval: 5) != keyBase, "刷新间隔变化触发菜单重建")

// 14. 错误分类 + 常量
expect(QuoteError.httpStatus(500).localizedDescription.contains("500"), "HTTP 错误分类")
expect(QuoteLimits.requestTimeout == 10, "请求超时 10s")

if failures.isEmpty {
    print("ALL PASS (\(checks) checks)")
    exit(0)
} else {
    print("FAILED: \(failures.count)/\(checks)")
    exit(1)
}
