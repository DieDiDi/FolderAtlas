import AppKit

@MainActor
final class FileTable: NSOutlineView {
    weak var browser: Browser?
    private var items: [UUID: NSUUID] = [:]
    private var branches: [Location: [UUID]] = [:]
    private var expandedIDs = Set<UUID>()
    private var reloading = false
    private(set) var showsHierarchy = true
    private var marquee: NSRect?

    func reloadTree(_ branches: [Location: [UUID]], searching: Bool, keeping selection: Set<UUID>) {
        guard let browser else { return }
        self.branches = branches
        showsHierarchy = !searching
        items = items.filter { browser.nodes[$0.key] != nil || browser.entries[$0.key] != nil }
        expandedIDs = expandedIDs.filter { browser.nodes[$0] != nil }
        reloading = true
        defer { reloading = false }
        reloadData()
        if showsHierarchy {
            var row = 0
            while row < numberOfRows {
                if let id = itemID(at: row), expandedIDs.contains(id) { expandItem(item(atRow: row)) }
                row += 1
            }
        }
        selectRowIndexes(IndexSet(selection.compactMap(row(of:))), byExtendingSelection: false)
    }

    func outlineItem(for id: UUID) -> NSUUID {
        if let item = items[id] { return item }
        let item = id as NSUUID
        items[id] = item
        return item
    }

    func itemID(at row: Int) -> UUID? {
        guard (0..<numberOfRows).contains(row) else { return nil }
        return item(atRow: row) as? UUID
    }

    func row(of id: UUID) -> Int? {
        guard let item = items[id] else { return nil }
        let index = row(forItem: item)
        return index >= 0 ? index : nil
    }

    func children(in location: Location) -> [UUID] { branches[location] ?? [] }

    func recordExpansion(_ item: Any?, expanded: Bool) {
        guard !reloading, showsHierarchy, let id = item as? UUID else { return }
        if expanded { expandedIDs.insert(id) }
        else { expandedIDs.remove(id) }
        browser?.updateStatus()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let r = row(at: convert(event.locationInWindow, from: nil))
        guard let browser, itemID(at: r) != nil else { return browser?.blankMenu() }
        if !selectedRowIndexes.contains(r) { selectRowIndexes([r], byExtendingSelection: false) }
        return browser.actions(for: browser.selection)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            browser?.renameSelected(); return
        }
        super.keyDown(with: event)
    }

    private var press: (event: NSEvent, row: Int, prior: IndexSet, box: Bool)?
    private var anchor: UUID?
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow,from:nil), r = row(at:p)
        if r >= 0, frameOfOutlineCell(atRow: r).contains(p) {
            press = nil
            super.mouseDown(with: event)
            return
        }
        window?.makeFirstResponder(self)
        let prior = selectedRowIndexes
        if let id = itemID(at: r) {
            if event.clickCount == 2 {
                press = nil; browser?.open(id); return
            }
            if event.modifierFlags.contains(.shift), let anchor, let anchor = row(of: anchor) {
                selectRowIndexes(IndexSet(integersIn:min(r,anchor)...max(r,anchor)),byExtendingSelection:false)
            } else if event.modifierFlags.contains(.command) {
                var new = prior
                if new.contains(r) { new.remove(r) } else { new.insert(r) }
                selectRowIndexes(new,byExtendingSelection:false); anchor = id
            } else if !prior.contains(r) { selectRowIndexes([r],byExtendingSelection:false); anchor = id }
        } else if !event.modifierFlags.contains(.command) { deselectAll(nil) }
        var box = r < 0
        if r >= 0, column(at:p) == 0, let cell = view(atColumn:0,row:r,makeIfNecessary:false) as? NameCell {
            let textWidth = (cell.field.stringValue as NSString).size(withAttributes:[.font:cell.field.font ?? NSFont.systemFont(ofSize:13)]).width
            let field = convert(cell.field.bounds, from: cell.field)
            box = p.x > min(field.maxX, field.minX + textWidth) + 8
        }
        press = (event,r,prior,box)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let drag = press else { return }
        if drag.row >= 0 && !drag.box {
            press = nil
            _ = browser?.trackLocalDrag(drag.event,firstDrag:event,row:drag.row)
            return
        }
        _ = autoscroll(with:event)
        let origin = convert(drag.event.locationInWindow,from:nil), p = convert(event.locationInWindow,from:nil)
        let box = NSRect(x:min(origin.x,p.x),y:min(origin.y,p.y),width:max(1,abs(origin.x-p.x)),height:max(1,abs(origin.y-p.y)))
        marquee = box
        let range = rows(in:box)
        var hits = drag.event.modifierFlags.contains(.command) ? drag.prior : []
        if range.length > 0 { hits.formUnion(IndexSet(integersIn:range.location..<NSMaxRange(range))) }
        selectRowIndexes(hits,byExtendingSelection:false); needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        if let drag = press, marquee == nil, drag.row >= 0, drag.event.modifierFlags.intersection([.command,.shift]).isEmpty {
            selectRowIndexes([drag.row],byExtendingSelection:false); anchor = itemID(at: drag.row)
        }
        press = nil; marquee = nil; needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let marquee else { return }
        NSColor.selectedContentBackgroundColor.withAlphaComponent(0.15).setFill()
        marquee.fill()
        NSColor.selectedContentBackgroundColor.setStroke()
        NSBezierPath(rect: marquee).stroke()
    }
}
