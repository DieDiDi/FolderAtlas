import AppKit
import Combine

enum Location: Hashable {
    case root, folder(UUID)

    var folder: UUID? {
        if case .folder(let id) = self { return id }
        return nil
    }
}

enum BrowserViewMode: Int, CaseIterable {
    case icons, list, columns, gallery

    var title: String {
        switch self {
        case .icons: return "图标"
        case .list: return "列表"
        case .columns: return "分栏"
        case .gallery: return "画廊"
        }
    }
    var symbolName: String {
        switch self {
        case .icons: return "square.grid.2x2"
        case .list: return "list.bullet"
        case .columns: return "rectangle.split.3x1"
        case .gallery: return "rectangle.on.rectangle"
        }
    }
}

@MainActor
final class Browser: NSObject, NSSearchFieldDelegate, NSTextFieldDelegate {
    let shelf: Shelf
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 955, height: 602),
                          styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
    let table = FileTable()
    let list = NSScrollView()
    let content = NSView()
    let modePicker = NSSegmentedControl()
    var viewItems: [BrowserViewMode: NSMenuItem] = [:]
    lazy var gridGallery = GridGallery(browser: self)
    lazy var columnBrowser = ColumnBrowser(browser: self)
    var viewMode = BrowserViewMode(rawValue: UserDefaults.standard.object(forKey: "folderatlas.viewMode") as? Int ?? 1) ?? .list
    var nonListSelection = Set<UUID>()
    let search = NSSearchField()
    let crumb = NSTextField(labelWithString: "")
    let status = NSTextField(labelWithString: "")
    let empty = NSTextField(labelWithString: "")
    let sorting = NSPopUpButton()
    let back = NSButton(), forward = NSButton(), parentButton = NSButton(), undoButton = NSButton()
    var location: Location = .root
    var rows: [UUID] = []
    var nodes: [UUID: Group] = [:]
    var entries: [UUID: Entry] = [:]
    var sortMode = UserDefaults.standard.integer(forKey: "folderatlas.sort")
    var editingID: UUID?
    private var renameField: NSTextField?
    private var past: [Location] = [], future: [Location] = []
    private var bag = Set<AnyCancellable>()
    private var timer: Timer?
    let apps = Applications()
    var data: Library { shelf.library }
    var selection: Set<UUID> {
        if viewMode != .list { return nonListSelection }
        return Set(table.selectedRowIndexes.compactMap(table.itemID(at:)))
    }

    init(shelf: Shelf) {
        self.shelf = shelf
        super.init()
        window.title = "目录集"; window.minSize = NSSize(width: 790, height: 450)
        window.isReleasedWhenClosed = false
        setupViews(); setupMenus()
        rebuild()
        shelf.$library.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.rebuild() } }.store(in: &bag)
        shelf.$statuses.removeDuplicates().dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.refreshRows() } }.store(in: &bag)
        shelf.$error.compactMap { $0 }.sink { [weak self] text in
            DispatchQueue.main.async { guard let self else { return }; self.shelf.error = nil; self.notify(text) }
        }.store(in: &bag)
        if let error = shelf.error { DispatchQueue.main.async { self.notify(error) } }
        timer = Timer.scheduledTimer(withTimeInterval: 45, repeats: true) { [weak self] _ in
            Task { @MainActor in if let self, !self.shelf.scanning { self.shelf.scan() } }
        }
        for event in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: event).sink { [weak self] _ in self?.shelf.scan() }.store(in: &bag)
        }
        window.center()
        window.setFrameAutosaveName("目录集文件浏览器")
        shelf.scan()
    }

    func show() { window.makeKeyAndOrderFront(nil) }

    func label(_ loc: Location) -> String {
        switch loc {
        case .root: return "顶层"
        case .folder(let id): return nodes[id]?.name ?? data.groups.first { $0.id == id }?.name ?? "分类"
        }
    }
    func name(_ id: UUID) -> String { nodes[id]?.name ?? entries[id]?.name ?? "" }
    func rebuild() {
        nodes = Dictionary(uniqueKeysWithValues: data.groups.map { ($0.id,$0) })
        entries = Dictionary(uniqueKeysWithValues: data.entries.map { ($0.id,$0) })
        if let id = location.folder, nodes[id] == nil { location = .root }
        refreshRows()
    }

    func parentLocation(of id: UUID) -> Location {
        (entries[id]?.group ?? nodes[id]?.parent).map(Location.folder) ?? .root
    }

    private var browseOrder: [UUID] {
        if sortMode == 2 { return Array((data.groups.map(\.id) + data.entries.map(\.id)).reversed()) }
        return data.orderedIDs
    }

    private func sortByNameIfNeeded(_ ids: [UUID]) -> [UUID] {
        guard sortMode == 1 else { return ids }
        return ids.sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
    }

    func browseRows(in location: Location, query rawQuery: String = "") -> [UUID] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ id: UUID) -> Bool {
            let parent = parentLocation(of: id)
            if query.isEmpty { return parent == location }
            let item = entries[id]
            let group = nodes[id]
            let fields = [name(id), item?.path ?? "", data.groupName(item?.group ?? group?.id)]
            guard fields.contains(where: { $0.localizedCaseInsensitiveContains(query) }) else { return false }
            guard let category = location.folder else { return true }
            return data.lineage(parent.folder).contains { $0.id == category }
        }
        return sortByNameIfNeeded(browseOrder.filter(matches))
    }

    func refreshRows(preserving preserved: Set<UUID>? = nil) {
        guard editingID == nil else { return }
        let keep = preserved ?? selection
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let listTree = viewMode == .list && query.isEmpty
        let branches = listTree ? Dictionary(grouping: browseOrder, by: parentLocation(of:)).mapValues(sortByNameIfNeeded) : [:]
        rows = listTree ? branches[location, default: []] : browseRows(in: location, query: query)
        switch viewMode {
        case .list:
            table.reloadTree(listTree ? branches : [location: rows], searching: !query.isEmpty, keeping: keep)
        case .icons, .gallery:
            nonListSelection = keep.intersection(rows)
            gridGallery.refresh(gallery: viewMode == .gallery)
        case .columns:
            nonListSelection = query.isEmpty ? keep.filter { nodes[$0] != nil || entries[$0] != nil } : keep.intersection(rows)
            columnBrowser.refresh()
        }
        empty.stringValue = query.isEmpty ? "拖入文件夹，或新建分类" : "没有匹配的项目或分类"
        empty.isHidden = !rows.isEmpty || viewMode == .columns
        back.isEnabled = !past.isEmpty
        forward.isEnabled = !future.isEmpty
        parentButton.isEnabled = location.folder != nil
        undoButton.isEnabled = shelf.undoTitle != nil; undoButton.toolTip = shelf.undoTitle.map { "撤销" + $0 } ?? "撤销"
        updateStatus()
    }
    func updateStatus() {
        let ids = selection
        let count = viewMode == .list ? table.numberOfRows : rows.count
        status.stringValue = ids.isEmpty ? "\(count) 项" : "已选 \(ids.count) 项，共 \(count) 项"
        if ids.count == 1, let id = ids.first, let e = entries[id] { crumb.stringValue = (e.path as NSString).abbreviatingWithTildeInPath }
        else {
            crumb.stringValue = location.folder.map { data.groupName($0).replacingOccurrences(of: " / ", with: "  ›  ") } ?? label(location)
        }
        crumb.toolTip = crumb.stringValue
    }

    func focusContent() {
        switch viewMode {
        case .list: window.makeFirstResponder(table)
        case .icons, .gallery: gridGallery.focus()
        case .columns: columnBrowser.focus()
        }
    }

    func setViewMode(_ mode: BrowserViewMode) {
        guard mode != viewMode else { return }
        if let field = renameField { finishRename(field, cancelled: false) }
        let keep = selection
        viewMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "folderatlas.viewMode")
        modePicker.selectedSegment = mode.rawValue
        updateModeVisibility()
        refreshRows(preserving: keep)
        focusContent()
    }

    @objc func viewModeChanged() {
        if let mode = BrowserViewMode(rawValue: modePicker.selectedSegment) { setViewMode(mode) }
    }

    func updateModeVisibility() {
        list.isHidden = viewMode != .list
        gridGallery.isHidden = viewMode != .icons && viewMode != .gallery
        columnBrowser.isHidden = viewMode != .columns
        for (mode, item) in viewItems { item.state = mode == viewMode ? .on : .off }
    }

    func go(_ loc: Location, record: Bool = true) {
        guard loc != location, loc.folder.map({ nodes[$0] != nil }) ?? true else { return }
        if let field = renameField { finishRename(field, cancelled: false) }
        if record { past.append(location); future.removeAll() }
        table.deselectAll(nil)
        nonListSelection.removeAll()
        location = loc
        search.stringValue = ""
        refreshRows()
        focusContent()
        if viewMode == .list && !rows.isEmpty { table.scrollRowToVisible(0) }
    }
    @objc func goBack() {
        while let loc = past.popLast() {
            if loc.folder.map({ nodes[$0] != nil }) ?? true { future.append(location); go(loc, record: false); return }
        }
        refreshRows()
    }
    @objc func goForward() {
        while let loc = future.popLast() {
            if loc.folder.map({ nodes[$0] != nil }) ?? true { past.append(location); go(loc, record: false); return }
        }
        refreshRows()
    }
    @objc func up() { go(location.folder.flatMap { nodes[$0]?.parent }.map(Location.folder) ?? .root) }
    @objc func sortChanged() {
        sortMode = sorting.indexOfSelectedItem; UserDefaults.standard.set(sortMode, forKey: "folderatlas.sort"); refreshRows()
    }
    @objc func undoAction() { shelf.undo() }
    @objc func cleanAction() {
        Task {
            let count = await shelf.clean()
            if shelf.error == nil {
                notify(count == 0 ? "没有需要清理的失效项目。" : "已清理 \(count) 个失效项。")
            }
        }
    }
    @objc func newFolder() { createGroup(in: location.folder) }
    func createGroup(in parent: UUID?) {
        var proposed = "未命名分类", n = 2
        let names = Set(data.groups.filter { $0.parent == parent }.map(\.name))
        while names.contains(proposed) { proposed = "未命名分类 \(n)"; n += 1 }
        let node = Group(name: proposed, parent: parent)
        shelf.change("新建分类") { $0.groups.append(node) }
        search.stringValue = ""
        go(parent.map(Location.folder) ?? .root)
        rebuild()
        DispatchQueue.main.async { self.beginRename(node.id) }
    }
    @objc func addAction() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        panel.prompt = "添加"; if panel.runModal() == .OK { add(panel.urls, to: location) }
    }
    func add(_ urls: [URL], to loc: Location) {
        shelf.add(urls, to: loc.folder)
        go(loc)
        search.stringValue = ""; rebuild()
    }
    func open(_ id: UUID) {
        if nodes[id] != nil { go(.folder(id)); return }
        guard let e = entries[id] else { return }
        let (found, state) = PathCheck().inspect(e)
        guard state == .ready else {
            shelf.scan()
            if state == .missing { relocate(e) } else { notify(state.rawValue + "，请检查磁盘或访问权限。") }
            return
        }
        let url = URL(fileURLWithPath: found.path, isDirectory: true)
        if let app = apps.current(for: found) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) { _, err in
                if let err { DispatchQueue.main.async { self.notify(err.localizedDescription) } }
            }
        } else if !NSWorkspace.shared.open(url) { notify("未能打开所选目录。") }
    }
    func relocate(_ e: Entry) {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.message = "为「\(e.name)」重新选择文件夹"
        if panel.runModal() == .OK, let url = panel.url { shelf.relocate(e.id,to: url) }
    }
    func notify(_ text: String) { let a = NSAlert(); a.messageText = text; a.beginSheetModal(for: window) }
    func renameSelected() { if selection.count == 1, let id = selection.first { beginRename(id) } }
    func beginRename(_ id: UUID) {
        if let field = renameField { finishRename(field, cancelled: false) }
        guard let host = window.contentView else { return }

        let anchor: (NSView, NSRect)?
        switch viewMode {
        case .list:
            guard let row = table.row(of: id) else { return }
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
            table.layoutSubtreeIfNeeded()
            let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NameCell
            cell?.layoutSubtreeIfNeeded()
            anchor = cell.map { ($0.field, $0.field.bounds) }
        case .columns:
            nonListSelection = [id]
            columnBrowser.refresh()
            anchor = columnBrowser.renameAnchor(for: id)
        case .icons, .gallery:
            nonListSelection = [id]
            gridGallery.refresh(gallery: viewMode == .gallery)
            anchor = gridGallery.renameAnchor(for: id)
        }
        guard let (view, rect) = anchor else { return }
        let frame = host.convert(rect, from: view)
        let field = NSTextField(frame: NSRect(x: frame.minX,y:frame.midY-12,width:max(65,frame.width),height:24))
        field.stringValue = name(id); field.font = .systemFont(ofSize:13)
        field.setAccessibilityLabel("编辑名称")
        field.delegate = self; field.isEditable = true; field.isSelectable = true
        host.addSubview(field); renameField = field; editingID = id
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location:0,length:(field.stringValue as NSString).length)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard let field = renameField, control === field else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            finishRename(field, cancelled:true); return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            finishRename(field, cancelled:false); return true
        }
        return false
    }
    func controlTextDidChange(_ obj: Notification) { if obj.object as? NSSearchField === search { refreshRows() } }
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = renameField, obj.object as? NSTextField === field else { return }
        finishRename(field,cancelled:obj.userInfo?["NSTextMovement"] as? Int == NSTextMovement.cancel.rawValue)
    }
    private func finishRename(_ field: NSTextField, cancelled: Bool) {
        guard let id = editingID else { return }
        let name = (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        editingID = nil; renameField = nil
        field.delegate = nil
        field.removeFromSuperview()
        focusContent()
        if !cancelled && !name.isEmpty {
            shelf.change("重命名") { data in
                if let i = data.groups.firstIndex(where: { $0.id == id }) { data.groups[i].name = name }
                if let i = data.entries.firstIndex(where: { $0.id == id }) { data.entries[i].alias = name }
            }
        }
        rebuild()
    }
}
