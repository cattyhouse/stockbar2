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
        model.start { [weak controller] in
            Task { @MainActor in controller?.render() }
        }
        // 交易时段内每 10 秒刷新；refresh() 内部还有二次闸门。
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak model] _ in
            guard let model else { return }
            Task { @MainActor in await model.refresh() }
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
