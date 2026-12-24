import Foundation

// What was deleted, and how to get it back.

/// A worktree saved in its own repo before it goes: `ref` points at a commit with everything that was not committed yet.
struct Backup: Codable {
    var main: String, path: String, head: String, branch: String?, ref: String
    var hasChanges = false
    /// Where the ignored files that exist nowhere else were copied, because git does not keep those.
    var env: String?
}

struct Deleted: Codable, Identifiable {
    var id = UUID(), date = Date()
    var name: String, detail: String, kind: String, bytes: Int64, automatic = false, backup: Backup?
}

/// One line for each deletion. Only ever added to, so the app and the automatic cleanup can both write.
enum History {
    private struct Line: Codable { var deleted: Deleted?, restored: UUID? }
    nonisolated(unsafe) static var file = "\(home)/Library/Application Support/Shed/history.jsonl"

    static func all() -> [(entry: Deleted, isRestored: Bool)] {
        let lines = (files.contents(atPath: file) ?? Data()).split(separator: UInt8(ascii: "\n")).compactMap { try? JSONDecoder().decode(Line.self, from: $0) }
        let restored = Set(lines.compactMap(\.restored))
        return lines.compactMap(\.deleted).reversed().map { ($0, restored.contains($0.id)) }
    }

    private static func write(_ line: Line) {
        guard var data = try? JSONEncoder().encode(line) else { return }
        data.append(UInt8(ascii: "\n"))
        try? files.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let handle = open(file, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard handle >= 0 else { return }
        _ = data.withUnsafeBytes { Darwin.write(handle, $0.baseAddress, $0.count) }
        close(handle)
    }

    static func add(_ item: Item, automatic: Bool, backup: Backup?) {
        let kind = switch item.kind { case .worktree: "worktree"; case .temp: "temp"; case .build: "build"; default: "dev" }
        write(Line(deleted: Deleted(name: item.name, detail: item.detail, kind: kind, bytes: item.usage.frees, automatic: automatic, backup: backup)))
    }
    static func markRestored(_ id: UUID) { write(Line(restored: id)) }
}

/// Ignored files can hold keys, so only this user can read the folder.
nonisolated(unsafe) var envBackups = "\(home)/Library/Application Support/Shed/Worktree files"

/// The ignored files of a worktree that no build makes again and the main copy does not have. They would go with the folder.
/// nil when git could not list them.
func onlyHere(_ tree: Worktree) -> [String]? {
    func ignored(_ args: String...) -> [String]? {
        let result = run(["/usr/bin/git", "-C", tree.path, "ls-files", "-z", "--others", "--ignored", "--exclude-standard"] + args)
        return result.ok ? result.out.components(separatedBy: "\0").filter { !$0.isEmpty } : nil
    }
    func isSame(_ name: String) -> Bool { files.contentsEqual(atPath: "\(tree.path)/\(name)", andPath: "\(tree.main)/\(name)") }
    func isMade(_ name: String) -> Bool {
        var folder = ""
        return name.split(separator: "/").dropLast().contains { folder += "\($0)/"; return isRemade(folder, in: tree.path) } || isRemade(name, in: tree.path)
    }
    guard let top = ignored("--directory", "--no-empty-directory") else { return nil }
    var found: [String] = []
    for name in top where !isRemade(name, in: tree.path) && !isSame(name) {
        guard name.hasSuffix("/") else { found.append(name); continue }
        // A folder with nothing tracked comes as one entry, so look at what is in it.
        guard let inside = ignored("--", ":(literal)\(name)") else { return nil }
        found += inside.filter { !isMade($0) && !isSame($0) }
    }
    return found
}

/// Saves everything in a worktree without changing it. Its files are read into a second index, so git's own state stays as it is.
func saveWork(_ tree: Worktree) -> (backup: Backup?, error: String?) {
    func line(_ result: (ok: Bool, out: String)) -> String? { result.ok ? result.out.trimmingCharacters(in: .newlines) : nil }
    guard let head = line(git(tree.path, "rev-parse", "HEAD")), let index = line(git(tree.path, "rev-parse", "--path-format=absolute", "--git-path", "index")) else { return (nil, "git could not read it") }
    let id = UUID().uuidString, copy = "\(NSTemporaryDirectory())shed-index-\(id)"
    defer { try? files.removeItem(atPath: copy); try? files.removeItem(atPath: copy + ".lock") }
    try? files.copyItem(atPath: index, toPath: copy)
    func own(_ args: String...) -> String? {
        line(run(["/usr/bin/git", "-C", tree.path, "-c", "user.name=Shed", "-c", "user.email=shed@localhost"] + args, env: ["GIT_INDEX_FILE": copy]))
    }
    guard own("add", "-A") != nil, let changes = own("diff-index", "--cached", "HEAD") else { return (nil, "git could not save its changes") }
    // Git only notes that a repo inside is there, not what is in it.
    if changes.components(separatedBy: "\n").contains(where: { $0.split(separator: " ").dropFirst().first == "160000" }) { return (nil, "it has another repo inside, which git cannot save") }
    guard let files = own("write-tree"), let commit = changes.isEmpty ? head : own("commit-tree", files, "-p", head, "-m", "Saved by Shed before deleting \(tree.path)") else { return (nil, "git could not save its changes") }
    let ref = "refs/shed/\(id)"
    guard git(tree.main, "update-ref", ref, commit).ok else { return (nil, "git could not save its changes") }

    var backup = Backup(main: tree.main, path: tree.path, head: head, branch: tree.branch, ref: ref, hasChanges: !changes.isEmpty)
    guard let ignored = onlyHere(tree) else { return (nil, "git could not list its files") }
    for name in ignored {
        let target = "\(envBackups)/\(id)/\(name)"
        do {
            try FileManager.default.createDirectory(atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try FileManager.default.copyItem(atPath: "\(tree.path)/\(name)", toPath: target)
        } catch { return (nil, "its \(name) could not be copied") }
        backup.env = "\(envBackups)/\(id)"
    }
    return (backup, nil)
}

/// Puts a worktree back where it was, with its uncommitted changes.
func putBack(_ entry: Deleted) -> String? {
    guard let backup = entry.backup else { return "\(entry.name) was not a worktree. It comes back by itself when a tool needs it." }
    guard !files.fileExists(atPath: backup.path) else { return "There is already something at \(backup.path)." }
    guard git(backup.main, "rev-parse", "--verify", "\(backup.ref)^{commit}").ok else { return "Its repo or the saved copy is gone." }
    let trees = linkedWorktrees(backup.main)
    // The branch is only used when it did not move on and is free. Otherwise the commit is checked out without a branch.
    let main = git(backup.main, "symbolic-ref", "--short", "-q", "HEAD").out.trimmingCharacters(in: .newlines)
    let branch = backup.branch.flatMap { name in
        git(backup.main, "rev-parse", "refs/heads/\(name)").out.trimmingCharacters(in: .newlines) == backup.head && main != name && !trees.contains { $0.branch == name } ? name : nil
    }
    // -f, because git still remembers a worktree that went to the Trash.
    let made = run(["/usr/bin/git", "-C", backup.main, "worktree", "add", "-f"] + (branch.map { [backup.path, $0] } ?? ["--detach", backup.path, backup.head]), errors: true)
    guard made.ok else { return "Git could not restore it: \(made.out.suffix(300))" }
    if backup.hasChanges {
        guard git(backup.path, "read-tree", "-u", "--reset", backup.ref).ok, git(backup.path, "reset", "-q").ok else { return "It is back, but its uncommitted changes are not. They are saved in \(backup.ref)." }
    }
    if let env = backup.env {
        for case let name as String in files.enumerator(atPath: env) ?? .init() {
            let from = "\(env)/\(name)", to = "\(backup.path)/\(name)"
            // Folders are made one by one, because one with nothing tracked in it did not come back with git.
            let isFolder = (try? files.attributesOfItem(atPath: from))?[.type] as? FileAttributeType == .typeDirectory
            guard (try? isFolder ? files.createDirectory(atPath: to, withIntermediateDirectories: true) : files.copyItem(atPath: from, toPath: to)) != nil else { return "It is back, but not its \(name). A copy is in \(env)." }
        }
    }
    History.markRestored(entry.id)
    return nil
}

// MARK: Self-test

/// `path` is a worktree of `main` on branch feat, with nothing uncommitted.
func testKeeping(main: String, path: String, git run: (String, [String]) -> String) {
    func write(_ text: String, _ file: String) {
        try! files.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! text.write(toFile: file, atomically: true, encoding: .utf8)
    }
    func read(_ name: String) -> String? { try? String(contentsOfFile: "\(path)/\(name)", encoding: .utf8) }
    write("one", path + "/a.txt"); write("two", path + "/b.txt")
    _ = run(path, ["add", "-A"]); _ = run(path, ["commit", "-qm", "files"])
    // A change, a staged new file, a new file, a deleted file, and ignored files that exist nowhere else.
    write("rows", path + "/data/deep/local.db"); write("x", path + "/node_modules/x.js")
    write("changed", path + "/a.txt"); write("staged", path + "/s.txt"); _ = run(path, ["add", "s.txt"])
    write("new", path + "/deep/n.txt"); try! files.removeItem(atPath: path + "/b.txt"); write("K=1", path + "/.env.local")
    let before = run(path, ["status", "--porcelain"]), tree = linkedWorktrees(main)[0]
    let (saved, error) = saveWork(tree)
    guard let saved else { preconditionFailure(error ?? "") }
    precondition(run(path, ["status", "--porcelain"]) == before, "saving changed the worktree")
    try! files.removeItem(atPath: path) // What the Trash does to git.
    let entry = Deleted(name: "feat", detail: "", kind: "worktree", bytes: 1, backup: saved)
    let problem = putBack(entry)
    precondition(problem == nil, problem ?? "")
    precondition(read("a.txt") == "changed" && read("s.txt") == "staged" && read("deep/n.txt") == "new" && read("b.txt") == nil && read(".env.local") == "K=1")
    precondition(read("data/deep/local.db") == "rows" && read("node_modules/x.js") == nil, "ignored files did not come back")
    precondition(run(path, ["branch", "--show-current"]) == "feat" && run(path, ["status", "--porcelain"]).components(separatedBy: "\n").count == 4, run(path, ["status", "--porcelain"]))
    precondition(putBack(entry) != nil, "restored over existing files")

    // The branch moved on: the old commit comes back without it.
    try! files.removeItem(atPath: path)
    _ = run(main, ["update-ref", "refs/heads/feat", "main"])
    precondition(putBack(entry) == nil && run(path, ["rev-parse", "HEAD"]) == saved.head && run(path, ["branch", "--show-current"]) == "")

    // Git cannot save a repo inside a repo.
    _ = run(path, ["init", "-q", "inner"]); _ = run(path + "/inner", ["commit", "-q", "--allow-empty", "-m", "x"])
    precondition(saveWork(linkedWorktrees(main)[0]).backup == nil, "lost an inner repo")
    try! files.removeItem(atPath: path + "/inner")

    // Half a merge is left alone.
    write(saved.head, run(path, ["rev-parse", "--absolute-git-dir"]) + "/MERGE_HEAD")
    precondition(judge(linkedWorktrees(main)[0], prs: [], open: [], others: []).safety == .blocked)
    try! files.removeItem(atPath: run(path, ["rev-parse", "--absolute-git-dir"]) + "/MERGE_HEAD")

    let all = History.all()
    precondition(all.count == 1 && all[0].isRestored == false && all[0].entry.name == "feat", "\(all)") // From the delete test before.
    History.markRestored(all[0].entry.id)
    precondition(History.all()[0].isRestored)
    print("ok  backup, restore, history")

    // Build folders: ignored by git, with the right file next to them, and not links.
    write("node_modules/\ntarget\n.next\n", path + "/.gitignore")
    for name in ["node_modules/x/node_modules/y/a.js", "app/.next/a", "rust/target/a", "rust/Cargo.toml", "other/target/a", ".next/tracked"] { write("x", "\(path)/\(name)") }
    _ = run(path, ["add", "-f", ".next/tracked"])
    try! files.createSymbolicLink(atPath: path + "/other/node_modules", withDestinationPath: path + "/node_modules")
    let found = buildFolders([path])[path] ?? []
    precondition(found.map { String($0.dropFirst(path.count + 1)) }.sorted() == ["app/.next", "node_modules", "rust/target"], "\(found)")
    var item = Item(kind: .build(tree: path), name: "b", detail: "", paths: found, verdict: Verdict(safety: .safe, reason: ""), lastUsed: .distantPast)
    precondition(item.group == .build && !isAutoCleanable(item))
    item.lastUsed = .now
    precondition(item.group == .recent && deleteSafe(item) == nil && !files.fileExists(atPath: found[0]) && files.fileExists(atPath: path + "/rust/Cargo.toml") && files.fileExists(atPath: path + "/.next/tracked"))
    precondition(deleteSafe(Item(kind: .build(tree: path), name: "b", detail: "", paths: [path + "/rust"], verdict: Verdict(safety: .safe, reason: ""))) != nil && files.fileExists(atPath: path + "/rust/Cargo.toml"), "deleted code")
    print("ok  build folders")
}
