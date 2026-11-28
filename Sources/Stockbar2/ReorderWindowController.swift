import AppKit
import Stockbar2Core

/// 「调整顺序…」面板：用 NSTableView 原生拖动重排自选股。
///
/// 为什么不做在下拉菜单里：NSMenu 不支持行重排，自定义 view 只在「非粘滞」菜单跟踪
/// （按住鼠标不放）期间才收到 mouseDragged:，而状态栏菜单是粘滞的。
///
/// 拖动即保存：每完成一次拖动就调用 AppModel.move 写盘并刷新 UI，
/// 因此关窗口、点取消都不会丢失顺序；不需要「保存」按钮。
@MainActor
final class ReorderWindowController: NSObject {
    private let model: AppModel
    private let panel: NSPanel
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: "没有自选股，先添加一只再调整顺序。")

    /// 拖动会话内的缓存，避免每次 validateDrop 都跨进程读 pasteboard。
    private let dropCalculator = ReorderDropCalculator()

    private static let rowType = NSPasteboard.PasteboardType("local.stockbar2.reorder-row")

    init(model: AppModel) {
        self.model = model
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 360),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.title = "调整自选顺序"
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
        column.title = "自选股（拖动行可调整顺序）"
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 28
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

        let hint = NSTextField(labelWithString: "顺序会同时作用于菜单列表和菜单栏文字，拖动后立即保存。")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(scrollView)
        content.addSubview(emptyLabel)   // 后加入 => 绘制在 scrollView 之上，空状态时才不会被挡住
        content.addSubview(hint)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scrollView.bottomAnchor.constraint(equalTo: hint.topAnchor, constant: -8),
            hint.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -12),
            hint.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])
        panel.contentView = content
        panel.initialFirstResponder = tableView
    }

    private func reloadData() {
        tableView.reloadData()
        emptyLabel.isHidden = !model.watches.isEmpty
    }

    private func title(for watch: Watch) -> String {
        let quote = model.quotes[watch.normalizedCode]
        let shown = watch.showInMenuBar ? "" : "（菜单栏隐藏）"
        guard let quote, quote.price > 0 else { return "\(watch.displayName)  \(watch.normalizedCode)\(shown)" }
        return "\(watch.displayName)  \(quote.formatPrice(quote.price))  \(quote.formatPercent(quote.changePercent))\(shown)"
    }
}

// MARK: - NSTableViewDataSource

extension ReorderWindowController: NSTableViewDataSource {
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

extension ReorderWindowController: NSTableViewDelegate {
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard model.watches.indices.contains(row) else { return nil }
        let watch = model.watches[row]
        let identifier = NSUserInterfaceItemIdentifier("ReorderCell")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        cell.textField?.stringValue = title(for: watch)
        return cell
    }
}

// MARK: - NSWindowDelegate

extension ReorderWindowController: NSWindowDelegate {
}
