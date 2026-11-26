import AppKit
import Stockbar2Core

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

/// 不用 @MainActor 标注类，避免顶层同步初始化触发 Swift 6 并发检查。
/// 所有 UI/模型操作都在 applicationDidFinishLaunching（AppKit 主线程）中进行。
final class AppDelegate: NSObject, NSApplicationDelegate {
    var timer: Timer?
    var model: AppModel!
    var controller: StatusBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = AppModel()
        controller = StatusBarController(model: model)
        model.start { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                self.controller?.render()
                self.rebuildTimerIfNeeded()
            }
        }
        rebuildTimerIfNeeded()
    }

    /// 按当前 model.refreshInterval 重建定时器。只有间隔变化时才重建，避免每次刷新都重置计时。
    @MainActor private func rebuildTimerIfNeeded() {
        guard let model else { return }
        let interval = TimeInterval(model.refreshInterval)
        if let timer, timer.timeInterval == interval { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak model] _ in
            guard let model else { return }
            // 自动轮询走交易时段闸门；手动刷新才 force。
            Task { @MainActor in await model.refresh(force: false) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        controller?.teardown()
    }
}

let delegate = AppDelegate()
app.delegate = delegate
app.run()
