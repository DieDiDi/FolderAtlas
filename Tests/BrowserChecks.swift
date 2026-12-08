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
                do { try await run(); print("PASS browser controls, column alignment, drop destination, editing and persistence."); exit(0) }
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
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.writeObjects(folders.map { $0 as NSURL })
        try require(ui.receiveDrop(pasteboard, .folder(id), before:nil), "External folder drop failed")
        try require(shelf.library.entries.count == 5 && shelf.library.entries.allSatisfy { $0.group == id }, "Incorrect drop destination")
        let entry = shelf.library.entries[0]
        ui.up()
        let another = Group(name: "自定义图标", parent: id,
                            appearance: CategoryAppearance(icon: "hammer.fill", color: "teal"))
        shelf.change("测试分类外观") { $0.groups.append(another) }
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
            if mode == .columns { try checkColumnAlignment(in: ui, projectNames: ["X", "Projects_Manage"]) }
            ui.up()
            try require(ui.rows.contains(id) && !ui.rows.contains(entry.id),"Children leaked into parent in " + mode.title)
        }
        let reloaded = Shelf(file: dir.appendingPathComponent("library.json"))
        try require(reloaded.library.groups.first { $0.id == another.id }?.appearance == another.appearance,"Appearance lost after reopen")
        ui.setViewMode(.list)
        try require(ui.rows.contains(id) && !ui.rows.contains(entry.id),"Children leaked into parent")
        ui.search.stringValue = "Project1"; ui.refreshRows()
        try require(ui.rows == [entry.id],"Search failed")
        ui.delete([id]); ui.rebuild()
        try require(shelf.library.entries.isEmpty && shelf.library.groups.isEmpty, "Tree deletion failed")
        shelf.undo(); ui.rebuild()
        try require(Shelf(file:dir.appendingPathComponent("library.json")).library == shelf.library && shelf.library.entries[0].id == entry.id,"Undo/reload failed")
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

    static func XCTValue<T>(_ value: T?) throws -> T {
        guard let value else { throw NSError(domain:"BrowserChecks",code:3,userInfo:[NSLocalizedDescriptionKey:"Value missing"]) }; return value
    }
}
