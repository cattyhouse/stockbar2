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
    private let panel: NSPanel
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: "还没有自选股，在上方输入代码或名称添加。")
    private let inputField = NSTextField()
    private let addButton = NSButton()
    private let statusLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "拖动行可调整顺序；顺序同时作用于菜单列表和菜单栏文字。")

    private let dropCalculator = ReorderDropCalculator()
    /// 添加/删除过程中发出的请求，用于避免并发重复提交。
    private var searchTask: Task<Void, Never>?

    private static let rowType = NSPasteboard.PasteboardType("local.stockbar2.reorder-row")

    init(model: AppModel) {
        self.model = model
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 440),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.title = "股票设置"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.level = .floating
        buildContent()
    }

    func show() {
        reloadData()
        panel.center()
        // LSUIElement 应用没有 Dock 图标，必须激活自己，否则面板出现在其他 App 之后。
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

        let content = NSView()
        content.addSubview(inputField)
        content.addSubview(addButton)
        content.addSubview(statusLabel)
        content.addSubview(scrollView)
        content.addSubview(emptyLabel)   // 后加入 => 绘制在 scrollView 之上
        content.addSubview(hintLabel)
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
            hintLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])
        panel.contentView = content
        panel.initialFirstResponder = inputField
    }

    private func reloadData() {
        tableView.reloadData()
        emptyLabel.isHidden = !model.watches.isEmpty
    }

    private func rowTitle(for watch: Watch) -> String {
        let quote = model.quotes[watch.normalizedCode]
        // 名称后面固定显示代码，避免重名/相似名称混淆。
        let head = "\(watch.displayName)  \(watch.normalizedCode)"
        let shown = watch.showInMenuBar ? "" : "（菜单栏隐藏）"
        guard let quote, quote.price > 0 else { return "\(head)\(shown)" }
        return "\(head)  \(quote.formatPrice(quote.price))  \(quote.formatPercent(quote.changePercent))\(shown)"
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
            title: rowTitle(for: watch),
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
    private let label = NSTextField(labelWithString: "")
    private let toggleButton = NSButton()
    private let removeButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        textField = label
        addSubview(label)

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

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            removeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            toggleButton.trailingAnchor.constraint(equalTo: removeButton.leadingAnchor, constant: -8),
            toggleButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            toggleButton.widthAnchor.constraint(equalToConstant: 22),
            label.trailingAnchor.constraint(lessThanOrEqualTo: toggleButton.leadingAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(title: String, visible: Bool, row: Int,
                   target: AnyObject, toggleAction: Selector, removeAction: Selector) {
        label.stringValue = title
        toggleButton.target = target
        toggleButton.action = toggleAction
        toggleButton.tag = row
        toggleButton.state = visible ? .on : .off
        toggleButton.toolTip = visible ? "在菜单栏显示（点击隐藏）" : "在菜单栏隐藏（点击显示）"
        toggleButton.image = NSImage(
            systemSymbolName: visible ? "eye" : "eye.slash",
            accessibilityDescription: toggleButton.toolTip
        )
        removeButton.target = target
        removeButton.action = removeAction
        removeButton.tag = row
        removeButton.toolTip = "从自选列表删除"
    }
}
