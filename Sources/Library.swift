import AppKit
import SwiftUI
import Darwin

struct Group: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var parent: UUID?
    var appearance: CategoryAppearance?
}

struct CategoryAppearance: Codable, Equatable {
    var icon: String
    var color: String
}

struct Entry: Identifiable, Codable, Equatable {
    var id = UUID()
    var path: String
    var alias = ""
    var group: UUID?
    var favorite = false
    var volume: String?
    var bookmark: Data?
    var editor: String?
    var name: String { alias.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : alias }
}

struct Library: Codable, Equatable {
    var groups: [Group] = []
    var entries: [Entry] = []

    var manualOrder: [UUID]?

    var orderedIDs: [UUID] {
        let all = groups.map(\.id) + entries.map(\.id)
        let live = Set(all)
        var seen = Set<UUID>()
        return ((manualOrder ?? []) + all).filter { live.contains($0) && seen.insert($0).inserted }
    }

    func roots(of ids: Set<UUID>) -> [UUID] {
        orderedIDs.filter { id in
            guard ids.contains(id) else { return false }
            let parent = groups.first { $0.id == id }?.parent ?? entries.first { $0.id == id }?.group
            return !lineage(parent).contains { ids.contains($0.id) }
        }
    }

    func canMove(_ ids: Set<UUID>, to parent: UUID?, before anchor: UUID?) -> Bool {
        !ids.isEmpty && !lineage(parent).contains { ids.contains($0.id) }
            && (anchor == nil || !ids.contains(anchor!))
            && (parent == nil || groups.contains { $0.id == parent })
    }

    mutating func move(_ ids: Set<UUID>, to parent: UUID?, before anchor: UUID?) {
        guard canMove(ids, to: parent, before: anchor) else { return }
        let moving = roots(of: ids)
        let members = Set(moving)
        var order = orderedIDs.filter { !members.contains($0) }
        let index = anchor.flatMap { order.firstIndex(of: $0) } ?? order.endIndex
        order.insert(contentsOf: moving, at: index)
        for i in groups.indices where members.contains(groups[i].id) { groups[i].parent = parent }
        for i in entries.indices where members.contains(entries[i].id) { entries[i].group = parent }
        manualOrder = order
    }

    mutating func deleteTree(_ ids: Set<UUID>) {
        let removed = Set(groups.filter { group in lineage(group.id).contains { ids.contains($0.id) } }.map(\.id))
        groups.removeAll { removed.contains($0.id) }
        entries.removeAll { ids.contains($0.id) || $0.group.map(removed.contains) == true }
        manualOrder = orderedIDs
    }

    func lineage(_ id: UUID?) -> [Group] {
        var ancestors: [Group] = []
        var cursor = id
        var visited = Set<UUID>()
        while let key = cursor, visited.insert(key).inserted,
              let group = groups.first(where: { $0.id == key }) {
            ancestors.append(group)
            cursor = group.parent
        }
        return ancestors.reversed()
    }

    func groupName(_ id: UUID?) -> String {
        id == nil ? "未分类" : lineage(id).map(\.name).joined(separator: " / ")
    }

    mutating func moveGroup(_ id: UUID, into parent: UUID?, before sibling: UUID? = nil) {
        guard let index = groups.firstIndex(where: { $0.id == id }),
              parent == nil || groups.contains(where: { $0.id == parent }),
              !lineage(parent).contains(where: { $0.id == id }), sibling != id else { return }
        var group = groups.remove(at: index)
        group.parent = parent
        let insertion = groups.firstIndex { $0.id == sibling && $0.parent == parent } ?? groups.endIndex
        groups.insert(group, at: insertion)
    }

    mutating func removeGroup(_ id: UUID) {
        guard let group = groups.first(where: { $0.id == id }) else { return }
        for i in groups.indices where groups[i].parent == id { groups[i].parent = group.parent }
        for i in entries.indices where entries[i].group == id { entries[i].group = group.parent }
        groups.removeAll { $0.id == id }
    }
}

enum Availability: String {
    case ready = "可打开", missing = "已失效", offline = "卷未连接", restricted = "暂不可访问", checking = "待检查"
}

struct PathCheck {
    let volumes: [String: String]
    init() {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeUUIDStringKey], options: []) ?? []
        volumes = urls.reduce(into: [:]) { result, url in
            result[url.standardizedFileURL.path] = (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) ?? ""
        }
    }

    func volumeRoot(_ path: String) -> String? {
        let parts = URL(fileURLWithPath: path).pathComponents
        guard parts.count >= 3, parts[1] == "Volumes" else { return nil }
        return "/Volumes/" + parts[2]
    }

    func inspect(_ original: Entry) -> (Entry, Availability) {
        var entry = original
        let state = status(entry)
        guard state == .ready || state == .missing else { return (entry, state) }
        var url = URL(fileURLWithPath: entry.path, isDirectory: true)
        var stale = false
        if let data = entry.bookmark,
           let resolved = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale),
           !resolved.pathComponents.contains(".Trash"), !resolved.pathComponents.contains(".Trashes") {
            let candidate = resolved.standardizedFileURL
            if candidate.path != url.standardizedFileURL.path {
                var moved = entry
                moved.path = candidate.path
                if status(moved) == .ready { entry = moved; url = candidate; stale = true }
            }
        }
        let result = status(entry)
        if result == .ready && (entry.bookmark == nil || stale) {
            entry.bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        return (entry, result)
    }

    func status(_ entry: Entry) -> Availability {
        if let root = volumeRoot(entry.path) {
            guard let mounted = volumes[root], entry.volume == nil || mounted == entry.volume else { return .offline }
        }
        var info = stat()
        if stat(entry.path, &info) == 0 {
            return (info.st_mode & S_IFMT) == S_IFDIR ? .ready : .missing
        }
        let failure = errno
        return failure == ENOENT || failure == ENOTDIR ? .missing : .restricted
    }
}

@MainActor
final class Shelf: ObservableObject {
    @Published private(set) var library = Library()
    @Published private(set) var statuses: [UUID: Availability] = [:]
    @Published private(set) var scanning = false
    @Published var error: String?
    @Published private(set) var undoTitle: String?
    private var history: [(String, Library)] = []
    private var generation = 0
    private var locked = false
    private let file: URL

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FolderAtlas/library.json")) {
        self.file = file
        do {
            let data = try Data(contentsOf: file)
            library = try JSONDecoder().decode(Library.self, from: data)
        } catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError {
            // First launch starts with an empty library.
        } catch {
            locked = true
            self.error = "资料库读取失败，已暂停写入。\n" + error.localizedDescription
        }
    }

    private func save(_ next: Library) -> Bool {
        guard !locked else { error = "资料库读取失败，无法保存更改。"; return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
            library = next
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func change(_ title: String, _ edit: (inout Library) -> Void) {
        let previous = library
        var next = previous
        edit(&next)
        guard next != previous, save(next) else { return }
        history.append((title, previous))
        if history.count > 24 { history.removeFirst() }
        undoTitle = title
        if previous.entries.map(\.path) != next.entries.map(\.path) { scan() }
    }

    func undo() {
        guard let last = history.last, save(last.1) else { return }
        history.removeLast()
        undoTitle = history.last?.0
        scan()
    }

    func scan() {
        generation += 1
        let current = generation
        let entries = library.entries
        scanning = true
        Task {
            let result = await Task.detached(priority: .utility) {
                let check = PathCheck()
                return entries.map(check.inspect)
            }.value
            guard current == generation else { return }
            var updated = library
            var states = [UUID: Availability]()
            let originals = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
            let locations = Dictionary(uniqueKeysWithValues: result.map { ($0.0.id, $0) })
            for i in updated.entries.indices {
                let old = updated.entries[i]
                guard originals[old.id]?.path == old.path, let (found, state) = locations[old.id] else { continue }
                states[old.id] = state
                updated.entries[i].path = found.path
                updated.entries[i].bookmark = found.bookmark
            }
            if updated != library { _ = save(updated) }
            statuses = states
            scanning = false
        }
    }

    @discardableResult
    func clean() async -> Int {
        let candidates = library.entries
        let confirmed = await Task.detached(priority: .userInitiated) {
            let check = PathCheck()
            return candidates.filter { check.inspect($0).1 == .missing }
        }.value
        let availableBefore = library.entries.count
        let confirmedPaths = Dictionary(uniqueKeysWithValues: confirmed.map { ($0.id, $0.path) })
        change("清理失效项") { data in
            data.entries.removeAll { item in confirmedPaths[item.id] == item.path }
        }
        scan()
        return availableBefore - library.entries.count
    }

    func add(_ urls: [URL], to group: UUID?, favorite: Bool = false, unfileExisting: Bool = false) {
        let check = PathCheck()
        var skipped = 0
        change("添加文件夹") { data in
            for url in urls {
                let path = url.standardizedFileURL.path
                var entry = Entry(path: path, group: group, favorite: favorite)
                guard url.isFileURL, check.status(entry) == .ready else { skipped += 1; continue }
                entry.volume = check.volumeRoot(path).flatMap { check.volumes[$0] }.flatMap { $0.isEmpty ? nil : $0 }
                if let index = data.entries.firstIndex(where: { $0.path == path }) {
                    if group != nil || unfileExisting { data.entries[index].group = group }
                    if favorite { data.entries[index].favorite = true }
                } else { data.entries.append(entry) }
            }
        }
        if skipped > 0 { error = "有 \(skipped) 项未添加。请选择可以访问的文件夹。" }
    }

    func relocate(_ id: UUID, to url: URL) {
        let path = url.standardizedFileURL.path
        guard !library.entries.contains(where: { $0.id != id && $0.path == path }) else {
            error = "这个文件夹已经在资料库中。"; return
        }
        let check = PathCheck()
        edit(id, "重新定位") { entry in
            entry.path = path
            entry.bookmark = nil
            entry.volume = check.volumeRoot(path).flatMap { check.volumes[$0] }.flatMap { $0.isEmpty ? nil : $0 }
        }
        scan()
    }

    func edit(_ id: UUID, _ title: String, _ action: (inout Entry) -> Void) {
        change(title) { data in
            guard let i = data.entries.firstIndex(where: { $0.id == id }) else { return }
            action(&data.entries[i])
        }
    }
}
