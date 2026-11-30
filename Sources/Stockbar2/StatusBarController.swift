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
        // 只有菜单项集合/顺序变化才重建 NSMenu。价格/涨跌幅不进 key：
        // AppKit 对已展开的菜单不会显示新菜单对象，放进 key 会让行情每跳动一次就重建一次，
        // 结果是菜单展开期间价格永远不变（v0.12.1 回归）。列宽变化由 updateRowTitles 重算。
        let key = MenuStructureKey.make(watches: model.watches, source: model.source, interval: model.refreshInterval)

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
        let widths = menuContentWidths(pairs: pairs)
        for (watch, quote) in pairs {
            guard let row = rowItems[watch.normalizedCode] else { continue }
            row.attributedTitle = menuRowTitle(watch: watch, quote: quote, widths: widths)
        }
    }

    /// 按菜单字体实测每列内容宽度，再换算成列占位宽（内容宽 + 间隔）。
    /// 实测而不是估算：估算会把列推得太远，导致菜单过宽且右侧空白过多。
    /// 返回每列的最大实测内容宽（已向上取整到 0.5pt）。
    /// 列起点由 `columns.columnOffsets(contentWidths:)` 从内容宽直接推导，
    /// 保证各列间距严格等于 gap、不会因各列内容长短不同而忽宽忽窄。
    private func menuContentWidths(pairs: [(Watch, Quote)]) -> [StockColumnLayout.Column: CGFloat] {
        let rows = pairs.map { menuFields(watch: $0.0, quote: $0.1) }
        var content = StockRowMetrics.contentWidths(
            rows: rows,
            fonts: StockRowMetrics.uniformFonts(NSFont.menuFont(ofSize: 0))
        )
        // 向上取整到 0.5pt：字体测量有小幅抖动，列起点若刚好等于内容末端，
        // tab stop 会落到光标之前而被系统推后，导致列整体右移（实测错位 1.6pt）。
        for (key, value) in content {
            content[key] = (value * 2).rounded(.up) / 2
        }
        return content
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
        let offsets = columns.columnOffsets(contentWidths: widths)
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
    /// 每段形如 `茅144.00 +2.10%`：名称首字紧贴在价格左侧（拼接规则见 `StatusBarText.segment`）。
    /// 首字与价格同色：一行里出现两种颜色反而更难读。
    func statusTitle(pairs: [(Watch, Quote)], badge: StatusBadge) -> NSAttributedString {
        let parts = pairs.map { watch, quote -> NSAttributedString in
            let text = StatusBarText.segment(watch: watch, quote: quote)
            let color: NSColor = quote.price > 0 ? PriceMovement(changePercent: quote.changePercent).textColor : .labelColor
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
            let widths = menuContentWidths(pairs: pairs)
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
            let refresh = NSMenuItem(title: "立即刷新", action: #selector(refreshNow), keyEquivalent: "")
            refresh.target = self
            menu.addItem(refresh)
        }
        // 行情接口与自动刷新的选择移到了「股票设置」面板。
        // 菜单里不再有子菜单项和键盘快捷键：系统会为这两类内容预留固定宽度
        // （实测子菜单箭头 31pt、快捷键列 45pt），导致股票行右侧永远多出一块空白，
        // 左右留白无法对称。
        let settings = NSMenuItem(title: "股票设置…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)

        let updateCal = NSMenuItem(title: "更新交易日历…", action: #selector(updateCalendar), keyEquivalent: "")
        updateCal.target = self
        menu.addItem(updateCal)

        menu.addItem(NSMenuItem.separator())
        let quit = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "")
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

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}

extension StatusBarController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) { render() }
}
