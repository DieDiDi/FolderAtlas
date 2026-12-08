import Foundation

@main
struct LibraryChecks {
    @MainActor
    static func main() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("FolderAtlas-check-" + UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let file = base.appendingPathComponent("store/library.json")
        let shelf = Shelf(file: file)
        let a = Group(name: "工作"), b = Group(name: "研究", parent: a.id)
        let c = Group(name: "归档")
        shelf.change("新建分类") { $0.groups = [a, b, c] }
        shelf.change("无效移动") { $0.moveGroup(a.id, into: b.id) }
        precondition(shelf.library.lineage(b.id).map(\.id) == [a.id, b.id])
        shelf.change("排序") { $0.moveGroup(c.id, into: nil, before: a.id) }
        precondition(shelf.library.groups.first == c)
        shelf.change("移动分类") { $0.moveGroup(b.id, into: c.id) }
        precondition(shelf.library.lineage(b.id).map(\.id) == [c.id, b.id])

        let first = base.appendingPathComponent("A")
        let second = base.appendingPathComponent("B")
        let moved = base.appendingPathComponent("moved")
        for url in [first, second] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        shelf.add([first, first, second], to: b.id)
        precondition(shelf.library.entries.count == 2)
        let id = shelf.library.entries[0].id
        shelf.edit(id, "编辑") { $0.alias = "别名"; $0.favorite = true }
        shelf.change("移除分类") { $0.removeGroup(b.id) }
        precondition(shelf.library.entries.allSatisfy { $0.group == c.id })
        shelf.undo()
        precondition(shelf.library.entries.allSatisfy { $0.group == b.id })
        while shelf.scanning { try await Task.sleep(nanoseconds: 5_000_000) }
        precondition(shelf.library.entries.first { $0.id == id }?.bookmark != nil)
        try fm.moveItem(at: first, to: moved)
        try fm.removeItem(at: second)
        let offline = Entry(path: "/Volumes/FolderAtlas-test-" + UUID().uuidString + "/project")
        shelf.change("添加离线卷") { $0.entries.append(offline) }
        shelf.scan()
        while shelf.scanning { try await Task.sleep(nanoseconds: 5_000_000) }
        precondition(shelf.statuses[id] == .ready && shelf.statuses[offline.id] == .offline)
        precondition(shelf.library.entries.first { $0.id == id }?.path == moved.path)
        let gone = Entry(path:base.appendingPathComponent("gone").path)
        shelf.change("添加失效入口") { $0.entries.append(gone) }
        while shelf.scanning { try await Task.sleep(nanoseconds: 5_000_000) }
        // Recover after scanning but before cleanup. Cleanup must re-check.
        try fm.createDirectory(at: second, withIntermediateDirectories: true)
        await shelf.clean()
        precondition(shelf.library.entries.count == 3)
        precondition(shelf.library.entries.contains { $0.path == second.path })
        shelf.undo()
        precondition(shelf.library.entries.count == 4)
        shelf.relocate(id, to: moved)
        precondition(shelf.library.entries.first { $0.id == id }?.name == "别名")
        precondition(Shelf(file: file).library == shelf.library)
        precondition(fm.fileExists(atPath: moved.path) && fm.fileExists(atPath: second.path))
        // A broken library must survive an attempted edit verbatim.
        let broken = Data("{".utf8)
        try broken.write(to: file)
        let locked = Shelf(file: file)
        locked.change("测试") { $0.groups.append(a) }
        let disk = try Data(contentsOf: file)
        precondition(disk == broken)
        print("PASS — category cycles, reorder, moves, delete/promotion, undo, duplicate paths, missing and offline detection, cleanup recheck, relocation, persistence and failed-load protection.")
    }
}
