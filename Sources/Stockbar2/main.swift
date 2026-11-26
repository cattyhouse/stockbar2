import AppKit
import Stockbar2Core

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

final class AppDelegate: NSObject, NSApplicationDelegate {
    var timer: Timer?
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
    }

    @MainActor private func rebuildTimerIfNeeded() {
        guard let model else { return }
        let interval = TimeInterval(model.refreshInterval)
        if let timer, timer.timeInterval == interval { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak model] _ in
            guard let model else { return }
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
