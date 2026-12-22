import AppKit

@MainActor
final class ActionItem: NSMenuItem {
    private let block: () -> Void
    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command, action: @escaping () -> Void) {
        self.block = action
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
        keyEquivalentModifierMask = modifiers
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { block() }
}

@MainActor
func symbol(_ name: String) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)
}

let itemType = NSPasteboard.PasteboardType("local.folderatlas.library-items")
func draggedIDs(_ board: NSPasteboard) -> Set<UUID> {
    Set((board.pasteboardItems ?? []).compactMap { $0.string(forType: itemType) }.compactMap(UUID.init(uuidString:)))
}
func dragItem(_ id: UUID) -> NSPasteboardItem {
    let item = NSPasteboardItem()
    item.setString(id.uuidString, forType: itemType)
    return item
}

@MainActor
final class NameCell: NSTableCellView {
    let field = NSTextField(labelWithString: "")
    let icon = NSImageView()
    var itemID: UUID?
    override init(frame: NSRect) {
        super.init(frame: frame)
        let stack = NSStackView(views: [icon, field])
        stack.spacing = 6; stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18), icon.heightAnchor.constraint(equalToConstant: 18)
        ])
        icon.imageScaling = .scaleProportionallyDown
        field.lineBreakMode = .byTruncatingMiddle
        field.maximumNumberOfLines = 1
        textField = field; imageView = icon
    }
    required init?(coder: NSCoder) { fatalError() }
}
