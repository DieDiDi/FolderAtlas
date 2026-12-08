import AppKit

@main
@MainActor
enum FolderAtlasApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var browser: Browser!
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let path = UserDefaults.standard.string(forKey: "AtlasLibrary") {
            browser = Browser(shelf: Shelf(file: URL(fileURLWithPath: path)))
        } else { browser = Browser(shelf: Shelf()) }
        browser.show()
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        browser.show(); return true
    }
    func applicationDidBecomeActive(_ notification: Notification) { browser?.shelf.scan() }
}
