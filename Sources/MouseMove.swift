import AppKit

/// Overlays the list with an insertion line or a category drop target.
private final class DropGuide: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension Browser {
    func trackLocalDrag(_ down: NSEvent, firstDrag: NSEvent, row: Int) -> Bool {
        guard down.clickCount == 1, let id = table.itemID(at: row), editingID == nil,
              !down.modifierFlags.contains(.control) else { return false }
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]
        let ids: Set<UUID> = selection.contains(id) ? selection : [id]
        if !selection.contains(id) { table.selectRowIndexes([row], byExtendingSelection: false) }
        guard let host = window.contentView else { return false }
        let guide = DropGuide(); guide.wantsLayer = true; host.addSubview(guide)
        var target: (Location, UUID?)?
        var hovering: UUID?
        var since = Date()
        defer { guide.removeFromSuperview(); NSCursor.arrow.set() }

        func aim(_ locationInWindow: NSPoint) {
            let point = table.convert(locationInWindow, from: nil)
            target = nil
            guide.isHidden = true
            guard let destination = listDropTarget(at: point, moving: ids),
                  data.canMove(ids, to: destination.location.folder, before: destination.anchor) else {
                hovering = nil
                return
            }
            target = (destination.location, destination.anchor)
            drawGuide(destination.marker.intersection(table.visibleRect), in: table, line: destination.isInsertion)
            let folder = destination.isInsertion || destination.location == location ? nil : destination.location.folder
            if hovering != folder { hovering = folder; since = Date() }
            if let folder, Date().timeIntervalSince(since) > 0.9 {
                if table.showsHierarchy { table.expandItem(table.outlineItem(for: folder)) }
                else { go(.folder(folder)) }
                since = Date()
            }
        }
        func drawGuide(_ mark: NSRect, in view: NSView, line: Bool) {
            let color = NSColor.controlAccentColor
            guide.frame = host.convert(mark, from: view)
            guide.layer?.backgroundColor = color.withAlphaComponent(line ? 1 : 0.17).cgColor
            guide.layer?.borderColor = color.cgColor
            guide.layer?.borderWidth = 1.5
            guide.layer?.cornerRadius = line ? 0 : 5
            guide.isHidden = false
        }
        var last = firstDrag.locationInWindow
        aim(last)
        while true {
            guard let event = window.nextEvent(matching:mask,until:Date(timeIntervalSinceNow:0.05),inMode:.eventTracking,dequeue:true) else {
                aim(last); continue
            }
            last = event.locationInWindow
            _ = table.autoscroll(with: event)
            aim(last)
            if target == nil { NSCursor.operationNotAllowed.set() } else { NSCursor.closedHand.set() }
            if event.type == .leftMouseUp { break }
        }
        if let (loc,anchor) = target {
            shelf.change("移动所选项") { $0.move(ids, to: loc.folder, before: anchor) }
        }
        return true
    }
}
