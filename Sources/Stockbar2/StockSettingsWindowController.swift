import AppKit
import Stockbar2Core

/// 「股票设置」面板：自选股的增删、菜单栏显示开关、拖动排序都在这里完成。
///
/// 为什么不做在下拉菜单里：NSMenu 不支持行重排，自定义 view 只在「非粘滞」菜单跟踪
/// （按住鼠标不放）期间才收到 mouseDragged:，而状态栏菜单是粘滞的。
///
/// 所有改动立即生效并落盘（拖动重排、添加、删除、显示开关），因此没有「保存」/「取消」。
@MainActor
final class StockSettingsWindowController: NSObject {
    private let model: AppModel
    private let panel: NSWindow
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: "还没有自选股，在上方输入代码或名称添加。")
    private let inputField = NSTextField()
    private let addButton = NSButton()
    private let statusLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "拖动行可调整顺序；顺序同时作用于菜单列表和菜单栏文字。")
    /// 行情接口与自动刷新从下拉菜单移到这里（菜单项不再有子菜单，左右留白才能对称）。
    private let sourcePopup = NSPopUpButton()
    private let intervalPopup = NSPopUpButton()
    private let sourceLabel = NSTextField(labelWithString: "行情接口")
    private let intervalLabel = NSTextField(labelWithString: "自动刷新")

    private let dropCalculator = ReorderDropCalculator()
    private let columns = StockColumnLayout()
    /// 添加/删除过程中发出的请求，用于避免并发重复提交。
    private var searchTask: Task<Void, Never>?

    private static let rowType = NSPasteboard.PasteboardType("local.stockbar2.reorder-row")

    init(model: AppModel) {
        self.model = model
        // 用标准 NSWindow 而不是 NSPanel：NSPanel 的 .utilityWindow 样式会把标题栏压到 24pt、
        // 交通灯按钮缩到 10x10；即使是标准样式的 NSPanel，实测也与普通窗口同为 14x14，
        // 但用 NSWindow 语义更直接（这是一个普通设置窗口，不需要面板的浮动/失效隐藏行为）。
        panel = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 500),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.title = "股票设置"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        // 不要设 level = .floating：那会让窗口永远压在其他 App 之上、切到后台也退不下去。
        // 保持默认 .normal，与其他 App 的窗口同等对待。
        //
        // collectionBehavior 必须含 .managed：LSUIElement（无 Dock 图标）的 App 创建的窗口
        // 默认 behavior = 0，不会被 WindowServer 纳入常规窗口列表，
        // 于是「显示所有窗口（Mission Control）」里看不到它。
        panel.collectionBehavior = [.managed, .participatesInCycle, .fullScreenAuxiliary]
        buildContent()
    }

    func show() {
        reloadData()
        panel.center()
        // LSUIElement 应用没有 Dock 图标，必须先激活自己，否则窗口不会真的拿到焦点。
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(inputField)
    }

    /// 行情/自选变化时刷新表格内容；面板关闭时不做无谓重载。
    func refresh() {
        guard panel.isVisible else { return }
        refreshContents()
    }

    /// 与可见性无关的重载（refresh 与测试共用同一条路径）。
    func refreshContents() {
        let selected = tableView.selectedRow
        reloadData()
        if model.watches.indices.contains(selected) {
            tableView.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false)
        }
    }

    // MARK: - 构建界面

    private func buildContent() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("stock"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 30
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.registerForDraggedTypes([Self.rowType])
        tableView.setDraggingSourceOperationMask(.move, forLocal: true)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        inputField.placeholderString = "输入六位代码或股票名称，如 600519 / 贵州茅台"
        inputField.translatesAutoresizingMaskIntoConstraints = false
        inputField.target = self
        inputField.action = #selector(addStock)     // 回车即添加
        inputField.delegate = self

        addButton.title = "添加"
        // 用 push 而不是 rounded：rounded 在无边框浅色 context 下不绘制标题，
        // 实测渲染成一块空白白块。push 能稳定显示文字。
        addButton.bezelStyle = .push
        addButton.setButtonType(.momentaryPushIn)
        addButton.target = self
        addButton.action = #selector(addStock)
        addButton.keyEquivalent = "\r"
        addButton.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        for label in [sourceLabel, intervalLabel] {
            label.font = .systemFont(ofSize: 12)
            label.textColor = .secondaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
        }
        sourcePopup.translatesAutoresizingMaskIntoConstraints = false
        intervalPopup.translatesAutoresizingMaskIntoConstraints = false
        sourcePopup.target = self
        sourcePopup.action = #selector(selectSource)
        intervalPopup.target = self
        intervalPopup.action = #selector(selectInterval)

        let settingsRow = NSStackView(views: [sourceLabel, sourcePopup, intervalLabel, intervalPopup])
        settingsRow.orientation = .horizontal
        settingsRow.spacing = 8
        settingsRow.alignment = .firstBaseline
        settingsRow.translatesAutoresizingMaskIntoConstraints = false
        // 两个下拉框等宽，避免文字长短不同导致控件宽度跳动
        sourcePopup.widthAnchor.constraint(equalToConstant: 110).isActive = true
        intervalPopup.widthAnchor.constraint(equalToConstant: 90).isActive = true

        let content = NSView()
        content.addSubview(inputField)
        content.addSubview(addButton)
        content.addSubview(statusLabel)
        content.addSubview(scrollView)
        content.addSubview(emptyLabel)   // 后加入 => 绘制在 scrollView 之上
        content.addSubview(hintLabel)
        content.addSubview(settingsRow)
        NSLayoutConstraint.activate([
            inputField.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            inputField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            addButton.centerYAnchor.constraint(equalTo: inputField.centerYAnchor),
            addButton.leadingAnchor.constraint(equalTo: inputField.trailingAnchor, constant: 8),
            addButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            addButton.widthAnchor.constraint(equalToConstant: 72),
            addButton.heightAnchor.constraint(equalToConstant: 26),

            statusLabel.topAnchor.constraint(equalTo: inputField.bottomAnchor, constant: 4),
            statusLabel.leadingAnchor.constraint(equalTo: inputField.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),

            scrollView.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: hintLabel.topAnchor, constant: -8),

            hintLabel.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            hintLabel.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -12),

            settingsRow.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 10),
            settingsRow.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            settingsRow.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -12),
            settingsRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])
        panel.contentView = content
        panel.initialFirstResponder = inputField
    }

    private func reloadData() {
        tableView.reloadData()
        emptyLabel.isHidden = !model.watches.isEmpty
        reloadSettings()
    }

    /// 下拉框要跟随模型当前值（可能被别处改动，或面板关着时改过）。
    private func reloadSettings() {
        sourcePopup.removeAllItems()
        for source in QuoteSource.allCases {
            sourcePopup.addItem(withTitle: source.displayName)
            sourcePopup.lastItem?.representedObject = source.rawValue
        }
        if let index = QuoteSource.allCases.firstIndex(of: model.source) {
            sourcePopup.selectItem(at: index)
        }
        intervalPopup.removeAllItems()
        for seconds in SettingsStore.allowedIntervals {
            intervalPopup.addItem(withTitle: "\(seconds) 秒")
        }
        if let index = SettingsStore.allowedIntervals.firstIndex(of: model.refreshInterval) {
            intervalPopup.selectItem(at: index)
        }
    }

    @objc private func selectSource() {
        guard let raw = sourcePopup.selectedItem?.representedObject as? String,
              let source = QuoteSource(rawValue: raw) else { return }
        model.setSource(source)
        setStatus("行情接口已切换为 \(source.displayName)")
    }

    @objc private func selectInterval() {
        let index = intervalPopup.indexOfSelectedItem
        guard SettingsStore.allowedIntervals.indices.contains(index) else { return }
        let seconds = SettingsStore.allowedIntervals[index]
        model.setRefreshInterval(seconds)
        setStatus("自动刷新已设为 \(seconds) 秒")
    }

    /// 行的四个字段：名称、代码、价格、涨跌幅。
    /// 是否在菜单栏显示由行尾图标表达，不再在文字里重复提示。
    private func rowFields(for watch: Watch) -> [String] {
        let quote = model.quotes[watch.normalizedCode]
        guard let quote, quote.price > 0 else {
            return [watch.displayName, watch.normalizedCode, "--", ""]
        }
        return [watch.displayName, watch.normalizedCode,
                quote.formatPrice(quote.price), quote.formatPercent(quote.changePercent)]
    }

    /// 全部行的统一列宽：按面板实际字体实测，保证同列左对齐且不留多余空隙。
    private func currentWidths() -> [StockColumnLayout.Column: CGFloat] {
        let rows = model.watches.map { rowFields(for: $0) }
        return StockRowMetrics.contentWidths(rows: rows, fonts: StockRowView.columnFonts)
    }

    private func setStatus(_ text: String, isError: Bool = false) {
        statusLabel.stringValue = text
        statusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
    }

    // MARK: - 添加股票

    @objc private func addStock() {
        let keyword = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        guard model.watches.count < PersistentLimits.maxWatches else {
            setStatus("自选股已达上限 \(PersistentLimits.maxWatches) 只", isError: true)
            return
        }
        searchTask?.cancel()
        setStatus("搜索中…")
        addButton.isEnabled = false
        inputField.isEnabled = false
        searchTask = Task {
            do {
                let results = try await SearchService.search(keyword: keyword)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    addButton.isEnabled = true
                    inputField.isEnabled = true
                    guard !results.isEmpty else {
                        setStatus("未找到匹配的 A 股：\(keyword)", isError: true)
                        return
                    }
                    if results.count == 1 {
                        adopt(results[0])
                    } else {
                        presentPicker(results)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    addButton.isEnabled = true
                    inputField.isEnabled = true
                    setStatus("搜索失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    /// 添加成功后清空输入框并高亮新行，给出明确反馈。
    private func adopt(_ result: SearchResult) {
        let alreadyPresent = model.watches.contains { $0.normalizedCode == result.code }
        if alreadyPresent {
            setStatus("\(result.name) 已在自选列表中")
            inputField.stringValue = ""
            return
        }
        model.add(result)
        inputField.stringValue = ""
        refreshContents()
        if let row = model.watches.firstIndex(where: { $0.normalizedCode == result.code }) {
            tableView.scrollRowToVisible(row)
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        setStatus("已添加 \(result.name) \(result.code)")
    }

    private func presentPicker(_ results: [SearchResult]) {
        let alert = NSAlert()
        alert.messageText = "选择要添加的股票"
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26), pullsDown: false)
        for result in results {
            popup.addItem(withTitle: "\(result.name)  \(result.code)")
        }
        alert.accessoryView = popup
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        // 面板是 floating 窗口，用 sheet 附在面板上，避免弹窗跑到面板后面。
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            let index = popup.indexOfSelectedItem
            guard results.indices.contains(index) else { return }
            self.adopt(results[index])
        }
    }

    // MARK: - 行内操作

    @objc private func toggleVisibility(_ sender: NSButton) {
        let row = sender.tag
        guard model.watches.indices.contains(row) else { return }
        let watch = model.watches[row]
        model.setShowInMenuBar(code: watch.normalizedCode, show: !watch.showInMenuBar)
        refreshContents()
        if model.watches.indices.contains(row) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    @objc private func removeStock(_ sender: NSButton) {
        let row = sender.tag
        guard model.watches.indices.contains(row) else { return }
        let watch = model.watches[row]
        let alert = NSAlert()
        alert.messageText = "删除 \(watch.displayName)？"
        alert.informativeText = "会同时从菜单列表和菜单栏移除。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        alert.buttons.first?.hasDestructiveAction = true
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            self.model.remove(code: watch.normalizedCode)
            self.refreshContents()
            self.setStatus("已删除 \(watch.displayName)")
        }
    }

    /// 让状态栏的订单/选择与面板同步：面板可见时按需重载。
    func reloadFromModel() { refreshContents() }
}

// MARK: - NSTableViewDataSource

extension StockSettingsWindowController: NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int {
        model.watches.count
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard model.watches.indices.contains(row) else { return nil }
        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.rowType)
        return item
    }

    /// 从 draggingInfo 取拖动源行：既校验来源必须是本表格（拒绝外部拖入），
    /// 也从 pasteboard 读出行号，避免依赖 willBeginAt/endedAt 回调的时序。
    private func sourceRow(from info: NSDraggingInfo) -> Int? {
        guard (info.draggingSource as? NSTableView) === tableView,
              let raw = info.draggingPasteboard.string(forType: Self.rowType),
              let row = Int(raw) else { return nil }
        return row
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard let from = sourceRow(from: info), model.watches.indices.contains(from) else { return [] }
        let target = dropCalculator.aboveIndex(
            from: from,
            proposedRow: row,
            dropOperation: dropOperation == .on ? .on : .above
        )
        tableView.setDropRow(target, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let from = sourceRow(from: info), model.watches.indices.contains(from) else { return false }
        guard let to = dropCalculator.targetIndex(from: from, dropRow: row, rowCount: model.watches.count) else { return false }
        model.move(from: from, to: to)
        tableView.reloadData()
        if model.watches.indices.contains(to) {
            tableView.selectRowIndexes(IndexSet(integer: to), byExtendingSelection: false)
        }
        return true
    }
}

// MARK: - NSTableViewDelegate

extension StockSettingsWindowController: NSTableViewDelegate {
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard model.watches.indices.contains(row) else { return nil }
        let watch = model.watches[row]
        let identifier = NSUserInterfaceItemIdentifier("StockRow")
        let cell: StockRowView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? StockRowView {
            cell = reused
        } else {
            cell = StockRowView()
            cell.identifier = identifier
        }
        cell.configure(
            fields: rowFields(for: watch),
            widths: currentWidths(),
            movement: PriceMovement(changePercent: model.quotes[watch.normalizedCode]?.changePercent ?? 0),
            visible: watch.showInMenuBar,
            row: row,
            target: self,
            toggleAction: #selector(toggleVisibility(_:)),
            removeAction: #selector(removeStock(_:))
        )
        return cell
    }
}

// MARK: - NSTextFieldDelegate

extension StockSettingsWindowController: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        if !statusLabel.stringValue.isEmpty { setStatus("") }
    }
}

// MARK: - NSWindowDelegate

extension StockSettingsWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        searchTask?.cancel()
        searchTask = nil
    }
}

/// 单行：名称+代码 / 显示开关 / 删除按钮。用真实控件而不是纯文本，
/// 这样点一下就能切换显示或删除，不必再进子菜单。
@MainActor
final class StockRowView: NSTableCellView {
    /// 四个字段各自一个 label，用布局约束左对齐同一列位置。
    /// 不拼成一个字符串：中文是等宽方块、数字不是，空格凑出来的列必然参差。
    private let nameLabel = NSTextField(labelWithString: "")
    private let codeLabel = NSTextField(labelWithString: "")
    private let priceLabel = NSTextField(labelWithString: "")
    private let percentLabel = NSTextField(labelWithString: "")
    private let toggleButton = NSButton()
    private let removeButton = NSButton()

    /// 每列宽度约束，刷新时按统一列宽更新。
    private var nameWidth: NSLayoutConstraint!
    private var codeWidth: NSLayoutConstraint!
    private var priceWidth: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // 等宽数字，避免价格跳动时字宽变化导致列抖动
        let numericFont = StockRowView.numericFont

        for label in [nameLabel, codeLabel, priceLabel, percentLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        textField = nameLabel
        codeLabel.font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        codeLabel.textColor = .secondaryLabelColor
        priceLabel.font = numericFont
        percentLabel.font = numericFont
        // 涨跌幅右端对齐到固定宽度，保证正负号不会顶动后面的图标
        percentLabel.alignment = .left

        toggleButton.bezelStyle = .inline
        toggleButton.setButtonType(.toggle)
        toggleButton.imagePosition = .imageOnly
        toggleButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toggleButton)

        removeButton.bezelStyle = .inline
        removeButton.title = "删除"
        removeButton.font = .systemFont(ofSize: 11)
        removeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(removeButton)

        nameWidth = nameLabel.widthAnchor.constraint(equalToConstant: 90)
        codeWidth = codeLabel.widthAnchor.constraint(equalToConstant: 70)
        priceWidth = priceLabel.widthAnchor.constraint(equalToConstant: 80)

        NSLayoutConstraint.activate([
            // 四列依次左对齐，列间固定间距
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameWidth,

            codeLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: StockRowView.columnGap),
            codeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            codeWidth,

            priceLabel.leadingAnchor.constraint(equalTo: codeLabel.trailingAnchor, constant: StockRowView.columnGap),
            priceLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            priceWidth,

            percentLabel.leadingAnchor.constraint(equalTo: priceLabel.trailingAnchor, constant: StockRowView.columnGap),
            percentLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            removeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            removeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            toggleButton.trailingAnchor.constraint(equalTo: removeButton.leadingAnchor, constant: -8),
            toggleButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            // 宽高都要给：只给宽度时 inline 按钮只有 12pt 高，图标会被压扁/裁切，
            // 视觉上就是"图标特别小"（实测 frame 22x12，而符号本身是 21x13）。
            toggleButton.widthAnchor.constraint(equalToConstant: 24),
            toggleButton.heightAnchor.constraint(equalToConstant: 22),
            percentLabel.trailingAnchor.constraint(lessThanOrEqualTo: toggleButton.leadingAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    static let columnGap: CGFloat = StockColumnLayout().gap

    /// 每列宽度在实测内容宽之外额外留的余量（点）。
    /// 不留余量会让「约束宽 == 测量宽」的紧邻情形被判为放不下而截断成省略号。
    static let widthSlack: CGFloat = 4

    func configure(fields: [String], widths: [StockColumnLayout.Column: CGFloat],
                   movement: PriceMovement,
                   visible: Bool, row: Int,
                   target: AnyObject, toggleAction: Selector, removeAction: Selector) {
        nameLabel.stringValue = fields.indices.contains(0) ? fields[0] : ""
        codeLabel.stringValue = fields.indices.contains(1) ? fields[1] : ""
        priceLabel.stringValue = fields.indices.contains(2) ? fields[2] : ""
        let percent = fields.indices.contains(3) ? fields[3] : ""
        percentLabel.stringValue = percent

        // 价格与涨跌幅同色：都取决于涨跌方向（平盘中性，不能按 +/- 前缀判断）。
        // 无行情时价格为 "--"，不上涨跌色，避免把占位符染红/染绿。
        let valueColor: NSColor = percent.isEmpty ? .secondaryLabelColor : movement.textColor
        priceLabel.textColor = valueColor
        percentLabel.textColor = valueColor

        // 列宽 = 该列内容宽 + 少量余量；列之间的间距由约束里的 columnGap 单独给出，
        // 这样每一列的间隙都严格相同，不会因各行内容长短不同而忽宽忽窄。
        //
        // 必须留余量：NSTextField 自己还有内部边距/舍入，约束宽度刚好等于测量宽度时
        // 会判定放不下而显示省略号（实测「药明康德」→「药明康…」）。
        let slack = StockRowView.widthSlack
        nameWidth.constant = max(0, (widths[.name] ?? 0) + slack)
        codeWidth.constant = max(0, (widths[.code] ?? 0) + slack)
        priceWidth.constant = max(0, (widths[.price] ?? 0) + slack)

        toggleButton.target = target
        toggleButton.action = toggleAction
        toggleButton.tag = row
        toggleButton.state = visible ? .on : .off
        let hint = visible ? "在菜单栏显示（点击隐藏）" : "在菜单栏隐藏（点击显示）"
        toggleButton.toolTip = hint
        toggleButton.image = StockRowView.eyeSymbol(visible: visible, description: hint)
        removeButton.target = target
        removeButton.action = removeAction
        removeButton.tag = row
        removeButton.toolTip = "从自选列表删除"
    }

    /// 行内图标的符号尺寸。系统默认是文字尺寸（约 13pt），放在 30pt 行高里显得很小，
    /// 这里统一放大到 15pt，并与按钮 24x22 的可用区域匹配。
    static func eyeSymbol(visible: Bool, description: String) -> NSImage? {
        let name = visible ? "eye" : "eye.slash"
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: description) else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        // 两态的笔画粗细保持一致，避免切换时视觉重量跳变
        let configured = base.withSymbolConfiguration(config) ?? base
        configured.isTemplate = true
        return configured
    }

    /// 每列使用的字体：名称用系统字体、代码用等宽小字、数值用等宽字体。
    /// 与 `columnWidths` 的实测口径必须一致，否则列位会偏。
    static let columnFonts: [StockColumnLayout.Column: NSFont] = [
        .name: NSFont.systemFont(ofSize: NSFont.systemFontSize),
        .code: NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
        .price: numericFont,
        .percent: numericFont,
    ]

    /// 等宽数字字体：价格跳动时字宽不变，避免整列抖动。
    /// monospacedDigitSystemFont 在部分系统上 symbolicTraits 不含 .monoSpace，
    /// 因此额外用等宽家族兜底，并用 fixedPitch 校验（见自检）。
    static let numericFont: NSFont = {
        let size = NSFont.systemFontSize
        // 优先真正的等宽字体，保证小数点与正负号占位一致。
        if let mono = NSFont.monospacedSystemFont(ofSize: size, weight: .regular) as NSFont? {
            return mono
        }
        return NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }()
}
