import AppKit

/// Exercises the production window, controls and file-URL drop destination with an isolated library.
@main
@MainActor
enum BrowserChecks {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        DispatchQueue.main.async {
            Task { @MainActor in
                do { try await run(); print("PASS browser controls, list hierarchy, column layout and selection, drop destination, editing and persistence."); exit(0) }
                catch { print("FAIL: \(error.localizedDescription)"); exit(1) }
            }
        }
        app.run()
    }
    static func require(_ value: Bool, _ message: String) throws {
        if !value { throw NSError(domain:"BrowserChecks",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
    }
    static func run() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FolderAtlasUI-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let shelf = Shelf(file:dir.appendingPathComponent("library.json"))
        let ui = Browser(shelf:shelf); ui.show(); NSApp.activate(ignoringOtherApps:true)
        try await Task.sleep(nanoseconds:250_000_000)
        ui.setViewMode(.list)
        ui.newFolder()
        try await Task.sleep(nanoseconds:250_000_000)
        let id = try XCTValue(shelf.library.groups.first?.id)
        guard let editor = ui.window.firstResponder as? NSTextView else {
            throw NSError(domain:"Edit",code:2,userInfo:[NSLocalizedDescriptionKey:"No field editor"])
        }
        editor.insertText("开发验收",replacementRange:editor.selectedRange())
        editor.insertNewline(nil)
        try require(shelf.library.groups.first?.name == "开发验收","Rename did not commit")
        ui.open(id)
        try require(ui.location == .folder(id), "Folder did not open")
        let folders = ["Project1", "X", "Projects_Manage", "Project4", "Project5"].map { dir.appendingPathComponent($0) }
        for folder in folders { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) }
        try FileManager.default.createDirectory(at: folders[0].appendingPathComponent("Unlisted child"), withIntermediateDirectories: false)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.writeObjects(folders.map { $0 as NSURL })
        try require(ui.receiveDrop(pasteboard, .folder(id), before:nil), "External folder drop failed")
        try require(shelf.library.entries.count == 5 && shelf.library.entries.allSatisfy { $0.group == id }, "Incorrect drop destination")
        let entry = shelf.library.entries[0]
        ui.up()
        let another = Group(name: "自定义图标", parent: id,
                            appearance: CategoryAppearance(icon: "hammer.fill", color: "teal"))
        let nested = Group(name: "子分类", parent: another.id)
        shelf.change("测试分类外观和层级") { $0.groups.append(contentsOf: [another, nested]) }
        ui.rebuild()
        for mode in BrowserViewMode.allCases {
            ui.setViewMode(mode)
            try require(ui.modePicker.selectedSegment == mode.rawValue, "Mode selector lost sync")
            try require(ui.list.isHidden == (mode != .list), "Wrong list visibility")
            try require(ui.columnBrowser.isHidden == (mode != .columns), "Wrong columns visibility")
            try require(ui.gridGallery.isHidden == (mode != .icons && mode != .gallery), "Wrong icon/gallery visibility")
            ui.open(id)
            try require(ui.rows.contains(another.id) && ui.rows.contains(entry.id), "Missing folder or project in " + mode.title)
            try require(ui.categoryIcon(another.id, size: 32).size == NSSize(width: 32, height: 32),"Category icon unavailable")
            if mode == .columns {
                try checkColumnAlignment(in: ui, projectNames: ["X", "Projects_Manage"])
                try checkFolderSelection(in: ui, id: entry.id)
            }
            ui.up()
            try require(ui.rows.contains(id) && !ui.rows.contains(entry.id),"Children leaked into parent in " + mode.title)
        }
        let reloaded = Shelf(file: dir.appendingPathComponent("library.json"))
        try require(reloaded.library.groups.first { $0.id == another.id }?.appearance == another.appearance,"Appearance lost after reopen")
        ui.setViewMode(.list)
        try require(ui.rows.contains(id) && !ui.rows.contains(entry.id),"Children leaked into parent")
        try checkListTree(in: ui, category: id, childCategory: another.id, grandchild: nested.id, folder: entry.id)
        ui.delete([id]); ui.rebuild()
        try require(shelf.library.entries.isEmpty && shelf.library.groups.isEmpty, "Tree deletion failed")
        shelf.undo(); ui.rebuild()
        try require(Shelf(file:dir.appendingPathComponent("library.json")).library == shelf.library && shelf.library.entries[0].id == entry.id,"Undo/reload failed")
    }

    private static func checkListTree(in ui: Browser, category: UUID, childCategory: UUID, grandchild: UUID, folder: UUID) throws {
        let outline: NSOutlineView = ui.table
        let previousSort = ui.sortMode
        ui.sortMode = 0
        ui.refreshRows()
        defer {
            ui.sortMode = previousSort
            ui.refreshRows()
        }
        func row(of id: UUID) -> Int? {
            (0..<outline.numberOfRows).first { row in
                (outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? NameCell)?.itemID == id
            }
        }

        try require(outline.numberOfRows == 1 && row(of: category) == 0, "List should start with the category collapsed")
        let rootItem = try XCTValue(outline.item(atRow: 0))
        let rootDisclosure = outline.frameOfOutlineCell(atRow: 0)
        try require(outline.isExpandable(rootItem) && !rootDisclosure.isEmpty, "Category has no disclosure control")
        outline.selectRowIndexes([0], byExtendingSelection: false)
        let rightArrow = try XCTValue(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .function,
                                                      timestamp: 0, windowNumber: ui.window.windowNumber, context: nil,
                                                      characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}",
                                                      isARepeat: false, keyCode: 124))
        outline.keyDown(with: rightArrow)
        try require(outline.isItemExpanded(rootItem), "Right arrow did not expand the selected category")
        try require(ui.location == .root, "Expanding a category changed the browser location")

        let childRow = try XCTValue(row(of: childCategory))
        let folderRow = try XCTValue(row(of: folder))
        let childDisclosure = outline.frameOfOutlineCell(atRow: childRow)
        try require(outline.level(forRow: childRow) == 1 && outline.level(forRow: folderRow) == 1,
                    "Category children were not indented")
        try require(!childDisclosure.isEmpty && childDisclosure.minX > rootDisclosure.minX, "Nested disclosure control was not indented")
        let folderItem = try XCTValue(outline.item(atRow: folderRow))
        let expandedRowCount = outline.numberOfRows
        try require(!outline.isExpandable(folderItem) && outline.frameOfOutlineCell(atRow: folderRow).isEmpty,
                    "A registered folder should be a leaf")
        outline.expandItem(folderItem)
        try require(outline.numberOfRows == expandedRowCount, "The contents of a registered folder appeared in the list")

        outline.expandItem(try XCTValue(outline.item(atRow: childRow)))
        let grandchildRow = try XCTValue(row(of: grandchild))
        try require(outline.level(forRow: grandchildRow) == 2, "A nested category did not expand in place")
        let childFrame = outline.rect(ofRow: childRow)
        let afterChild = NSPoint(x: childFrame.midX, y: childFrame.maxY - 2)
        let insertion = try XCTValue(ui.listDropTarget(at: afterChild, moving: [grandchild]))
        try require(insertion.isInsertion && insertion.location == .folder(category) && insertion.anchor == folder,
                    "Dropping after an expanded category used a child row as the insertion anchor")
        let intoChild = NSPoint(x: childFrame.midX, y: childFrame.midY)
        let categoryDrop = try XCTValue(ui.listDropTarget(at: intoChild, moving: [folder]))
        try require(!categoryDrop.isInsertion && categoryDrop.location == .folder(childCategory),
                    "Dropping onto a nested category did not target that category")
        outline.selectRowIndexes([grandchildRow], byExtendingSelection: false)
        ui.renameSelected()
        let editor = try XCTValue(ui.window.firstResponder as? NSTextView)
        editor.insertText("已重命名子分类", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        try require(ui.name(grandchild) == "已重命名子分类" && row(of: grandchild) != nil, "Renaming a nested row failed")

        outline.selectRowIndexes([try XCTValue(row(of: folder))], byExtendingSelection: false)
        try require(ui.selection == [folder], "Selecting an indented row selected the wrong item")
        ui.refreshRows()
        try require(row(of: grandchild) != nil && ui.selection == [folder], "Refreshing lost expansion or selection")

        ui.search.stringValue = ui.name(folder)
        ui.refreshRows()
        try require(outline.numberOfRows == 1 && row(of: folder) == 0 && outline.level(forRow: 0) == 0,
                    "Search did not present the matching folder at the top level")
        ui.search.stringValue = ""
        ui.refreshRows()
        try require(row(of: grandchild) != nil, "Clearing search did not restore the expanded categories")

        outline.collapseItem(try XCTValue(outline.item(atRow: 0)))
        try require(outline.numberOfRows == 1 && !ui.selection.contains(folder), "Collapsing a category left a child visible or selected")
    }

    private static func checkColumnAlignment(in ui: Browser, projectNames: [String]) throws {
        func descendants(of view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }

        ui.window.contentView?.layoutSubtreeIfNeeded()
        let tables = descendants(of: ui.columnBrowser).compactMap { $0 as? NSTableView }
        let table = try XCTValue(tables.first { $0.accessibilityLabel() == ui.label(ui.location) })
        var openerStart: CGFloat?
        var openerEnd: CGFloat?
        for projectName in projectNames {
            let row = try XCTValue(ui.rows.firstIndex { ui.name($0) == projectName })
            let cell = try XCTValue(table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)
            cell.layoutSubtreeIfNeeded()
            let label = try XCTValue(cell.textField)
            let opener = try XCTValue(descendants(of: cell).compactMap { $0 as? NSPopUpButton }.first)
            let labelFrame = cell.convert(label.bounds, from: label)
            let openerFrame = cell.convert(opener.bounds, from: opener)
            try require(abs(openerFrame.midY - labelFrame.midY) <= 1, "App chooser is not on the project name row")
            try require(abs(openerFrame.maxX - cell.bounds.maxX) < 20, "App chooser is not near the trailing edge")
            if let openerStart, let openerEnd {
                try require(abs(openerFrame.minX - openerStart) <= 1 && abs(openerFrame.maxX - openerEnd) <= 1,
                            "App chooser shifts with project name length")
            }
            openerStart = openerFrame.minX
            openerEnd = openerFrame.maxX
            let renderedNameWidth = (projectName as NSString).size(withAttributes: [.font: label.font ?? NSFont.systemFont(ofSize: 13)]).width
            try require(labelFrame.width >= renderedNameWidth && labelFrame.maxX <= openerFrame.minX,
                        "Project name is clipped or overlaps the app chooser")
        }
    }

    private static func checkFolderSelection(in ui: Browser, id: UUID) throws {
        let scroll = try XCTValue(ui.columnBrowser.subviews.compactMap { $0 as? NSScrollView }.first)
        let document = try XCTValue(scroll.documentView)
        let table = try XCTValue(document.subviews.flatMap(\.subviews).compactMap { ($0 as? NSScrollView)?.documentView as? NSTableView }
            .first { $0.accessibilityLabel() == ui.label(ui.location) })
        let row = try XCTValue(ui.rows.firstIndex(of: id))
        table.scrollRowToVisible(row)
        let visibleRow = table.rect(ofRow: row).intersection(table.visibleRect)
        try require(!visibleRow.isEmpty, "Folder row is out of view")
        let click = table.convert(NSPoint(x: visibleRow.midX, y: visibleRow.midY), to: nil)
        let visibleViews = document.subviews.filter { !$0.isHidden }
        let width = document.frame.width
        let scrollX = scroll.contentView.bounds.minX

        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTValue(NSEvent.mouseEvent(with: type, location: click, modifierFlags: [],
                                                       timestamp: 0, windowNumber: ui.window.windowNumber,
                                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
            if type == .leftMouseDown { table.mouseDown(with: event) }
            else { table.mouseUp(with: event) }
        }
        ui.columnBrowser.layoutSubtreeIfNeeded()
        try require(ui.selection == [id], "Folder was not selected")
        try require(document.subviews.filter { !$0.isHidden } == visibleViews, "Selecting a folder revealed another pane")
        try require(document.frame.width == width && scroll.contentView.bounds.minX == scrollX,
                    "Selecting a folder changed the horizontal layout")
    }

    static func XCTValue<T>(_ value: T?) throws -> T {
        guard let value else { throw NSError(domain:"BrowserChecks",code:3,userInfo:[NSLocalizedDescriptionKey:"Value missing"]) }; return value
    }
}
