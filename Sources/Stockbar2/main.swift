import AppKit
import Stockbar2Core

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

final class AppDelegate: NSObject, NSApplicationDelegate {
    var timer: Timer?
    var stateTimer: Timer?
    var model: AppModel!
    var controller: StatusBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = AppModel()
        controller = StatusBarController(model: model)
        model.start(
            onQuotesChanged: { [weak self] in
                guard let self else { return }
                Task { @MainActor in self.controller?.render() }
            },
            onSettingsChanged: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    self.rebuildTimerIfNeeded()
                    self.controller?.render()
                }
            }
        )
        rebuildTimerIfNeeded()
        // 首次启动兜底：没有任何日历表时后台自动拉取一次（失败静默，保持工作日判断）。
        if !model.hasCalendarForCurrentYear() {
            Task { @MainActor in await model.updateCalendar() }
        }
        // 独立的短周期时段检查：只负责交易状态翻转时刷新 badge，
        // 不依赖行情刷新间隔，确保到点自动显示/隐藏 ⏸。
        // 必须加到 .common：菜单打开时 run loop 进入 eventTracking，.default 的 timer 会停摆。
        stateTimer = Timer(timeInterval: 2, repeats: true) { [weak model] _ in
            guard let model else { return }
            Task { @MainActor in model.checkTradingState() }
        }
        RunLoop.main.add(stateTimer!, forMode: .common)
    }

    @MainActor private func rebuildTimerIfNeeded() {
        guard let model else { return }
        let interval = TimeInterval(model.refreshInterval)
        if let timer, timer.timeInterval == interval { return }
        timer?.invalidate()
        // 加到 .common：否则菜单展开（eventTracking mode）期间价格会静止不动。
        timer = Timer(timeInterval: interval, repeats: true) { [weak model] _ in
            guard let model else { return }
            Task { @MainActor in await model.refresh(force: false) }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        stateTimer?.invalidate()
        controller?.teardown()
    }
}

let delegate = AppDelegate()
app.delegate = delegate
app.run()
