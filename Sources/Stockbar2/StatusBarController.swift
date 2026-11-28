import AppKit
import Stockbar2Core

@MainActor
final class StatusBarController: NSObject {
    private let item: NSStatusItem
    private let model: AppModel
    private var searchObserver: NSObjectProtocol?
    /// 强引用持有，否则窗口控制器会被释放、面板消失。
    private var reorderWindow: ReorderWindowController?

    init(model: AppModel) {
        self.model = model
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        item.button?.target = self
        item.button?.action = #selector(toggleMenu)
        item.menu = NSMenu()
        item.menu?.delegate = self
        render()
    }

    func teardown() {
        if let obs = searchObserver { NotificationCenter.default.removeObserver(obs) }
        NSStatusBar.system.removeStatusItem(item)
    }

    @objc private func toggleMenu() {
        guard let button = item.button, let menu = item.menu else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    /// 菜单结构只在自选/设置变化时重建；行情更新只改每行标题，
    /// 这样菜单展开期间价格也能实时刷新（重建 NSMenu 对已展开菜单无效）。
    private var menuStructureKey: String = ""
    private var rowItems: [String: NSMenuItem] = [:]

    func render() {
        item.button?.attributedTitle = statusTitle(pairs: model.statusBarQuotes(), badge: model.badge)
        let pairs = model.menuQuotes()
        let key = pairs.map { "\($0.0.normalizedCode)|\($0.0.name)|\($0.0.showInMenuBar)" }.joined(separator: ",")
            + "#\(model.source.rawValue)#\(model.refreshInterval)"
        if key != menuStructureKey {
            menuStructureKey = key
            rebuildMenu(pairs: pairs)
        } else {
            updateRowTitles(pairs: pairs)
        }
        // 面板可能和菜单同时开着（floating），增删股票后要让它的列表同步。
        reorderWindow?.refresh()
    }

    /// 只更新已建菜单行的标题（保持菜单对象不变，已展开的菜单会立即重绘）。
    private func updateRowTitles(pairs: [(Watch, Quote)]) {
        for (watch, quote) in pairs {
            guard let row = rowItems[watch.normalizedCode] else { continue }
            row.title = quote.price > 0
                ? "\(watch.displayName)  \(quote.formatPrice(quote.price))  \(percentText(quote.changePercent))"
                : "\(watch.displayName)  --"
            row.submenu?.items.first?.title = watch.showInMenuBar
                ? "隐藏 \(watch.displayName)" : "显示 \(watch.displayName)"
        }
    }

    /// 状态栏文字：多只用 "|" 分隔，颜色与背景相反。
    func statusTitle(pairs: [(Watch, Quote)], badge: StatusBadge) -> NSAttributedString {
        let parts = pairs.map { watch, quote -> NSAttributedString in
            let text = quote.price > 0 ? quote.compactText() : "\(watch.code) --"
            let color: NSColor = quote.changePercent > 0 ? .systemRed : quote.changePercent < 0 ? .systemGreen : .labelColor
            return NSAttributedString(string: text, attributes: [.foregroundColor: color])
        }
        let result = NSMutableAttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 {
                result.append(NSAttributedString(string: " | ", attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
            }
            result.append(part)
        }
        let suffix = badge.symbol
        if !suffix.isEmpty {
            result.append(NSAttributedString(string: suffix, attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
        }
        return result
    }

    private func rebuildMenu(pairs: [(Watch, Quote)]) {
        let menu = NSMenu()
        menu.delegate = self
        rowItems.removeAll()

        if pairs.isEmpty {
            let empty = NSMenuItem(title: "尚未添加股票 — 点此添加", action: #selector(addStock), keyEquivalent: "")
            empty.target = self
            menu.addItem(empty)
        } else {
            for (watch, quote) in pairs {
                let title: String
                if quote.price > 0 {
                    title = "\(watch.displayName)  \(quote.formatPrice(quote.price))  \(percentText(quote.changePercent))"
                } else {
                    title = "\(watch.displayName)  --"
                }
                let row = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                // 子菜单：删除该股票
                let rowMenu = NSMenu()
                let toggle = NSMenuItem(title: watch.showInMenuBar ? "隐藏 \(watch.displayName)" : "显示 \(watch.displayName)", action: #selector(toggleVisibility(_:)), keyEquivalent: "")
                toggle.target = self
                toggle.representedObject = watch.normalizedCode
                rowMenu.addItem(toggle)
                let delete = NSMenuItem(title: "删除 \(watch.displayName)", action: #selector(removeStock(_:)), keyEquivalent: "")
                delete.target = self
                delete.representedObject = watch.normalizedCode
                rowMenu.addItem(delete)
                row.submenu = rowMenu
                rowItems[watch.normalizedCode] = row
                menu.addItem(row)
            }
            menu.addItem(NSMenuItem.separator())
            let reorder = NSMenuItem(title: "调整顺序…", action: #selector(reorderStocks), keyEquivalent: "")
            reorder.target = self
            menu.addItem(reorder)
            let refresh = NSMenuItem(title: "立即刷新", action: #selector(refreshNow), keyEquivalent: "r")
            refresh.target = self
            menu.addItem(refresh)
        }
        let add = NSMenuItem(title: "添加股票…", action: #selector(addStock), keyEquivalent: "a")
        add.target = self
        menu.addItem(add)

        // 数据源子菜单：手动选择，不做自动切换
        let sourceMenu = NSMenu()
        for source in QuoteSource.allCases {
            let item = NSMenuItem(title: source.displayName, action: #selector(selectSource(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = source.rawValue
            item.state = (source == model.source) ? .on : .off
            sourceMenu.addItem(item)
        }
        let sourceItem = NSMenuItem(title: "行情接口: \(model.source.displayName)", action: nil, keyEquivalent: "")
        sourceItem.submenu = sourceMenu
        menu.addItem(sourceItem)

        // 自动刷新间隔子菜单：3s（数据最小更新周期）/ 5s / 10s（默认）/ 30s / 60s
        let intervalMenu = NSMenu()
        for seconds in SettingsStore.allowedIntervals {
            let item = NSMenuItem(title: "\(seconds) 秒", action: #selector(selectInterval(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = seconds
            item.state = (seconds == model.refreshInterval) ? .on : .off
            intervalMenu.addItem(item)
        }
        let intervalItem = NSMenuItem(title: "自动刷新: \(model.refreshInterval)s", action: nil, keyEquivalent: "")
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)

        let updateCal = NSMenuItem(title: "更新交易日历…", action: #selector(updateCalendar), keyEquivalent: "")
        updateCal.target = self
        menu.addItem(updateCal)

        menu.addItem(NSMenuItem.separator())
        let quit = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
    }

    private func percentText(_ value: Double) -> String {
        String(format: "%+.2f%%", value)
    }

    @objc private func reorderStocks() {
        if reorderWindow == nil { reorderWindow = ReorderWindowController(model: model) }
        reorderWindow?.show()
    }

    @objc private func refreshNow() {
        // 手动刷新：绕过交易时段限制，任何时候都发请求。
        Task { await model.refresh(force: true) }
    }

    @objc private func updateCalendar() {
        Task {
            await model.updateCalendar()
            await MainActor.run {
                let alert = NSAlert()
                if let error = model.lastError {
                    alert.messageText = "交易日历更新失败"
                    alert.informativeText = error
                } else {
                    alert.messageText = "交易日历已更新"
                    alert.informativeText = "已拉取当前及下一年交易日；已保存到 ~/.config/stockbar2/calendar.json 并立即生效。"
                }
                alert.addButton(withTitle: "好")
                alert.runModal()
            }
        }
    }

    @objc private func selectInterval(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? Int else { return }
        model.setRefreshInterval(seconds)
        render()
    }

    @objc private func toggleVisibility(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String,
              let watch = model.watches.first(where: { $0.normalizedCode == code }) else { return }
        model.setShowInMenuBar(code: code, show: !watch.showInMenuBar)
        render()
    }

    @objc private func removeStock(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        model.remove(code: code)
        render()
    }

    @objc private func selectSource(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let source = QuoteSource(rawValue: raw) else { return }
        model.setSource(source)
        render()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    @objc private func addStock() {
        let alert = NSAlert()
        alert.messageText = "添加 A 股"
        alert.informativeText = "输入六位代码或股票名称"
        let field = NSTextField(string: "")
        field.placeholderString = "600519 / 贵州茅台"
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let keyword = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        Task {
            do {
                let results = try await SearchService.search(keyword: keyword)
                await MainActor.run {
                    if results.isEmpty {
                        let error = NSAlert()
                        error.messageText = "未找到匹配的 A 股"
                        error.runModal()
                    } else if results.count == 1 {
                        model.add(results[0])
                    } else {
                        self.showPicker(results)
                    }
                }
            } catch {
                await MainActor.run {
                    let failure = NSAlert()
                    failure.messageText = "搜索失败"
                    failure.informativeText = error.localizedDescription
                    failure.runModal()
                }
            }
        }
    }

    private func showPicker(_ results: [SearchResult]) {
        let alert = NSAlert()
        alert.messageText = "选择股票"
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        for result in results {
            popup.addItem(withTitle: "\(result.name) \(result.code)")
        }
        alert.accessoryView = popup
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let index = popup.indexOfSelectedItem
        guard results.indices.contains(index) else { return }
        model.add(results[index])
    }
}

extension StatusBarController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) { render() }
}
