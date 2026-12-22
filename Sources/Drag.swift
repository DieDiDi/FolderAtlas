import AppKit

extension Browser: NSOutlineViewDataSource, NSOutlineViewDelegate {
    private func listLocation(for item: Any?) -> Location {
        (item as? UUID).map(Location.folder) ?? location
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        table.children(in: listLocation(for: item)).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        table.outlineItem(for: table.children(in: listLocation(for: item))[index])
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard table.showsHierarchy, let id = item as? UUID else { return false }
        return nodes[id] != nil
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let id = item as? UUID else { return nil }
        if column?.identifier.rawValue == "name" {
            let key = NSUserInterfaceItemIdentifier("nameCell")
            let cell = table.makeView(withIdentifier:key,owner:nil) as? NameCell ?? NameCell()
            cell.identifier = key; cell.itemID = id
            cell.field.stringValue = name(id)
            cell.field.font = .systemFont(ofSize:13,weight:nodes[id] == nil ? .regular : .medium)
            let availability = shelf.statuses[id] ?? .checking
            let warning = entries[id] != nil && ![.ready,.checking].contains(availability)
            if warning { cell.field.stringValue += "  ·  " + availability.rawValue }
            if nodes[id] != nil {
                cell.icon.image = categoryIcon(id, size: 16)
                cell.icon.contentTintColor = nil
            } else {
                cell.icon.image = symbol(warning ? "exclamationmark.triangle" : "folder.badge.gearshape")
                cell.icon.contentTintColor = warning ? .systemOrange : .systemBlue
            }
            cell.toolTip = entries[id].map { (warning ? availability.rawValue + " · " : "") + $0.path } ?? "分类"
            return cell
        }
        guard let entry = entries[id] else { return nil }
        let button = NSPopUpButton(frame:.zero,pullsDown:true); button.bezelStyle = .inline
        button.isBordered = false; button.alignment = .left; button.font = .systemFont(ofSize:12)
        let url = apps.current(for:entry)
        let title = url.map(apps.name) ?? "系统默认"
        let menu = apps.menu(entry,browser:self)
        let label = NSMenuItem(title:title,action:nil,keyEquivalent:"")
        label.image = url.map(apps.icon)
        menu.insertItem(label,at:0); button.menu = menu
        button.setAccessibilityLabel("默认打开应用：" + title); button.toolTip = "更改「" + entry.name + "」的默认打开应用"
        return button
    }
    func outlineViewSelectionDidChange(_ notification: Notification) { updateStatus() }
    func outlineViewItemDidExpand(_ notification: Notification) {
        table.recordExpansion(notification.userInfo?["NSObject"], expanded: true)
    }
    func outlineViewItemDidCollapse(_ notification: Notification) {
        table.recordExpansion(notification.userInfo?["NSObject"], expanded: false)
    }
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        (item as? UUID).map(dragItem)
    }

    func canDrop(_ board: NSPasteboard, _ loc: Location, before anchor: UUID?) -> NSDragOperation {
        let ids = draggedIDs(board)
        if ids.isEmpty { return board.types?.contains(.fileURL) == true ? .copy : [] }
        return data.canMove(ids,to:loc.folder,before:anchor) ? .move : []
    }
    func receiveDrop(_ board: NSPasteboard, _ loc: Location, before anchor: UUID?, keepingListOpen: Bool = false) -> Bool {
        guard !canDrop(board,loc,before:anchor).isEmpty else { return false }
        let ids = draggedIDs(board)
        if ids.isEmpty {
            let urls = board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
            guard !urls.isEmpty else { return false }
            if keepingListOpen {
                if loc != location, let id = loc.folder, table.row(of: id) != nil { table.expandItem(table.outlineItem(for: id)) }
                shelf.add(urls, to: loc.folder)
                rebuild()
            } else { add(urls,to:loc) }
        } else { shelf.change("移动所选项") { $0.move(ids,to:loc.folder,before:anchor) } }
        return true
    }
    struct ListDropDestination {
        let location: Location
        let childIndex: Int
        let anchor: UUID?
        let marker: NSRect
        var isInsertion: Bool { childIndex != NSOutlineViewDropOnItemIndex }
    }

    func listDropTarget(at point: NSPoint, moving ids: Set<UUID>) -> ListDropDestination? {
        guard table.visibleRect.contains(point) else { return nil }
        let row = table.row(at: point)
        let manual = table.showsHierarchy && sortMode == 0 && !ids.isEmpty
        if let id = table.itemID(at: row) {
            let frame = table.rect(ofRow: row)
            let fraction = (point.y - frame.minY) / frame.height
            if nodes[id] != nil && (!manual || (0.23..<0.77).contains(fraction)) {
                return ListDropDestination(location: .folder(id), childIndex: NSOutlineViewDropOnItemIndex,
                                           anchor: nil, marker: frame)
            }
            let parent = table.showsHierarchy ? parentLocation(of: id) : location
            if ids.isEmpty {
                return ListDropDestination(location: parent, childIndex: NSOutlineViewDropOnItemIndex,
                                           anchor: nil, marker: frame)
            }
            let siblings = table.children(in: parent)
            guard manual, let sibling = siblings.firstIndex(of: id) else { return nil }
            let before = fraction < 0.5
            let index = sibling + (before ? 0 : 1)
            let anchor = index < siblings.count ? siblings[index] : nil
            let level = table.level(forRow: row)
            var lastRow = row
            if !before {
                while lastRow + 1 < table.numberOfRows && table.level(forRow: lastRow + 1) > level { lastRow += 1 }
            }
            let y = before ? frame.minY : table.rect(ofRow: lastRow).maxY
            let indent = CGFloat(level) * table.indentationPerLevel
            let marker = NSRect(x: frame.minX + indent, y: y, width: max(0, frame.width - indent), height: 2)
            return ListDropDestination(location: parent, childIndex: index, anchor: anchor, marker: marker)
        }
        guard ids.isEmpty || (table.showsHierarchy && (manual || ids.contains { parentLocation(of: $0) != location })) else { return nil }
        let index = manual ? table.children(in: location).count : NSOutlineViewDropOnItemIndex
        let y = table.numberOfRows == 0 ? table.visibleRect.minY : table.rect(ofRow: table.numberOfRows - 1).maxY
        return ListDropDestination(location: location, childIndex: index, anchor: nil,
                                   marker: NSRect(x: 0, y: y, width: table.bounds.width, height: 2))
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        let board = info.draggingPasteboard
        let point = table.convert(info.draggingLocation, from: nil)
        guard let target = listDropTarget(at: point, moving: draggedIDs(board)) else { return [] }
        let operation = canDrop(board, target.location, before: target.anchor)
        if !operation.isEmpty {
            let parent = target.location == location ? nil : target.location.folder.map(table.outlineItem(for:))
            outlineView.setDropItem(parent, dropChildIndex: target.childIndex)
        }
        return operation
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex: Int) -> Bool {
        let board = info.draggingPasteboard
        let point = table.convert(info.draggingLocation, from: nil)
        guard let target = listDropTarget(at: point, moving: draggedIDs(board)) else { return false }
        return receiveDrop(board, target.location, before: target.anchor, keepingListOpen: table.showsHierarchy)
    }

}
