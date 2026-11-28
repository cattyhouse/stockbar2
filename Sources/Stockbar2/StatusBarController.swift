import AppKit
import Stockbar2Core

@MainActor
final class StatusBarController: NSObject {
    private let item: NSStatusItem
    private let model: AppModel
    private var searchObserver: NSObjectProtocol?
    /// 强引用持有，否则窗口控制器会被释放、面板消失。
    private var settingsWindow: StockSettingsWindowController?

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

    /// 只读入口：供自检/验证读取当前菜单内容（不参与产品逻辑）。
    var menuForTest: NSMenu? { item.menu }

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
    /// 菜单行与设置面板共用同一套列布局，保证两处同列左对齐到同一位置。
    private let columns = StockColumnLayout()

    func render() {
        item.button?.attributedTitle = statusTitle(pairs: model.statusBarQuotes(), badge: model.badge)
        let pairs = model.menuQuotes()
        // 列宽依赖全部行的内容，所以价格也要进 key：价格位数变化会改变列宽。
        let key = pairs.map { "\($0.0.normalizedCode)|\($0.0.name)|\($0.0.showInMenuBar)|\($0.1.price)|\($0.1.changePercent)" }
            .joined(separator: ",")
            + "#\(model.source.rawValue)#\(model.refreshInterval)"
        if key != menuStructureKey {
            menuStructureKey = key
            rebuildMenu(pairs: pairs)
        } else {
            updateRowTitles(pairs: pairs)
        }
        // 面板可能和菜单同时开着（floating），增删股票后要让它的列表同步。
        settingsWindow?.refresh()
    }

    /// 只更新已建菜单行的标题（保持菜单对象不变，已展开的菜单会立即重绘）。
    /// 列宽按「本次全部行」统一计算，否则每行各自算会参差不齐。
    private func updateRowTitles(pairs: [(Watch, Quote)]) {
        let widths = menuColumnWidths(pairs: pairs)
        for (watch, quote) in pairs {
            guard let row = rowItems[watch.normalizedCode] else { continue }
            row.attributedTitle = menuRowTitle(watch: watch, quote: quote, widths: widths)
        }
    }

    /// 按菜单字体实测每列内容宽度，再换算成列占位宽（内容宽 + 间隔）。
    /// 实测而不是估算：估算会把列推得太远，导致菜单过宽且右侧空白过多。
    private func menuColumnWidths(pairs: [(Watch, Quote)]) -> [StockColumnLayout.Column: CGFloat] {
        let rows = pairs.map { menuFields(watch: $0.0, quote: $0.1) }
        var content = StockRowMetrics.contentWidths(
            rows: rows,
            fonts: StockRowMetrics.uniformFonts(NSFont.menuFont(ofSize: 0))
        )
        // 向上取整到 0.5pt：字体测量有小幅抖动，列宽若刚好等于内容宽，
        // tab stop 会落到光标之前而被系统推后，导致列整体右移（实测错位 1.6pt）。
        for (key, value) in content {
            content[key] = (value * 2).rounded(.up) / 2
        }
        return columns.columnWidths(contentWidths: content)
    }

    /// 菜单行的四个字段：名称、代码、价格、涨跌幅。缺行情时价格与涨跌幅留空。
    private func menuFields(watch: Watch, quote: Quote) -> [String] {
        let price = quote.price > 0 ? quote.formatPrice(quote.price) : ""
        let percent = quote.price > 0 ? percentText(quote.changePercent) : ""
        return [watch.displayName, watch.normalizedCode, price, percent]
    }

    /// 菜单行富文本：四列用 tab stop 对齐（不用空格凑），
    /// 价格与涨跌幅都按涨红跌绿着色；名称和代码保持系统色。
    private func menuRowTitle(watch: Watch, quote: Quote, widths: [StockColumnLayout.Column: CGFloat]) -> NSAttributedString {
        let fields = menuFields(watch: watch, quote: quote)
        let font = NSFont.menuFont(ofSize: 0)
        // 价格与涨跌幅两列用同一颜色：都取决于涨跌方向。
        let changeColor = PriceMovement(changePercent: quote.changePercent).textColor
        // 缺行情时价格列显示 "--" 更明确
        let priceText = fields[2].isEmpty ? "--" : fields[2]
        let percentText = fields[3]

        let style = NSMutableParagraphStyle()
        // tab 位置来自实测列宽（点），不做"每个字符多少点"的估算。
        //
        // tab stop 数量必须与文本里的 tab 数量一致：文本有 3 个 \t（四列），
        // 少给一个 stop 会让最后一列无处可停而折到第二行（实测）。
        // 用 3 个 stop，涨跌幅列紧跟价格列之后自然接排。
        let offsets = columns.columnOffsets(widths: widths)
        style.tabStops = [offsets[1], offsets[2], offsets[3]].map {
            NSTextTab(textAlignment: .left, location: $0, options: [:])
        }

        // kern = 0：关掉中文与数字之间的自动字距调整。
        // 不加的话「沪深300」这类"中文紧邻数字"的名称会被 CoreText 撑宽（实测 1.63pt），
        // tab stop 落到光标之前，系统把它推后，该行后面所有列整体右移。
        let base: [NSAttributedString.Key: Any] = [
            .font: font, .paragraphStyle: style, .kern: 0,
        ]
        let text = NSMutableAttributedString(
            string: "\(fields[0])\t\(fields[1])\t",
            attributes: base.merging([.foregroundColor: NSColor.labelColor]) { _, new in new }
        )
        // 缺行情（价格为 "--"）时不上涨跌色，避免把"--"染成红/绿造成误读。
        let priceColor: NSColor = fields[2].isEmpty ? .secondaryLabelColor : changeColor
        text.append(NSAttributedString(string: priceText + "\t", attributes: base.merging([.foregroundColor: priceColor]) { _, new in new }))
        if !percentText.isEmpty {
            text.append(NSAttributedString(string: percentText, attributes: base.merging([.foregroundColor: changeColor]) { _, new in new }))
        }
        return text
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
        // 股票行是只读展示、没有 action；交给系统自动启用会被判定为 disabled 而整行发灰。
        menu.autoenablesItems = false
        rowItems.removeAll()

        if pairs.isEmpty {
            let empty = NSMenuItem(title: "尚未添加股票 — 打开股票设置", action: #selector(openSettings), keyEquivalent: "")
            empty.target = self
            menu.addItem(empty)
        } else {
            let widths = menuColumnWidths(pairs: pairs)
            for (watch, quote) in pairs {
                let row = NSMenuItem(title: "", action: nil, keyEquivalent: "")
                row.attributedTitle = menuRowTitle(watch: watch, quote: quote, widths: widths)
                // 没有 action 的菜单项默认会被判为 disabled（整体画灰）。
                // 这些行是只读展示，必须显式启用。
                row.isEnabled = true
                rowItems[watch.normalizedCode] = row
                menu.addItem(row)
            }
            menu.addItem(NSMenuItem.separator())
            let refresh = NSMenuItem(title: "立即刷新", action: #selector(refreshNow), keyEquivalent: "r")
            refresh.target = self
            menu.addItem(refresh)
        }
        let settings = NSMenuItem(title: "股票设置…", action: #selector(openSettings), keyEquivalent: "a")
        settings.target = self
        menu.addItem(settings)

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

    @objc private func openSettings() {
        if settingsWindow == nil { settingsWindow = StockSettingsWindowController(model: model) }
        settingsWindow?.show()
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

    @objc private func selectSource(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let source = QuoteSource(rawValue: raw) else { return }
        model.setSource(source)
        render()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}

extension StatusBarController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) { render() }
}
