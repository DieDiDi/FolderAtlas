import AppKit

@MainActor
final class Applications {
    private var icons = [URL:NSImage]()
    private lazy var installed = ["com.microsoft.VSCode","com.todesktop.230313mzl4w4u92","com.apple.dt.Xcode",
                                  "dev.zed.Zed","com.jetbrains.intellij","com.jetbrains.WebStorm","com.jetbrains.pycharm",
                                  "com.sublimetext.4","com.google.android.studio"].compactMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:))
    func current(for entry: Entry) -> URL? {
        entry.editor.map { URL(fileURLWithPath:$0) }
            ?? NSWorkspace.shared.urlForApplication(toOpen:URL(fileURLWithPath:entry.path,isDirectory:true))
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.finder")
    }
    func name(_ app: URL) -> String {
        if app.lastPathComponent == "Finder.app" { return "访达" }
        let n = FileManager.default.displayName(atPath:app.path)
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }
    func icon(_ url: URL) -> NSImage {
        if let icon = icons[url] { return icon }
        let icon = NSWorkspace.shared.icon(forFile:url.path)
        icon.size = NSSize(width:18,height:18); icons[url] = icon; return icon
    }
    func menu(_ entry: Entry, browser: Browser) -> NSMenu {
        let menu = NSMenu()
        func set(_ url: URL?) {
            browser.shelf.edit(entry.id,"更改默认应用") { $0.editor = url?.path }
        }
        let system = ActionItem("跟随系统默认") { set(nil) }; system.state = entry.editor == nil ? .on : .off
        menu.addItem(system)
        var options = installed
        if let path = entry.editor, !options.contains(where: { $0.path == path }) { options.append(URL(fileURLWithPath:path)) }
        for url in options {
            let item = ActionItem(name(url)) { set(url) }; item.image = icon(url); item.state = entry.editor == url.path ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator()); menu.addItem(ActionItem("选择其他应用…") {
            let panel = NSOpenPanel(); panel.allowedContentTypes = [.applicationBundle]; panel.directoryURL = URL(fileURLWithPath:"/Applications")
            if panel.runModal() == .OK, let url = panel.url { set(url) }
        })
        return menu
    }
}
