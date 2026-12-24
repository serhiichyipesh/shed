import Foundation

// The shed command, for people and for agents. Nothing is deleted, installed or changed without --yes when it cannot be undone.

private let help = """
shed keeps AI tools and dev leftovers tidy.

  shed status                       free space, and what can go
  shed list [group]                 worktrees, build folders and caches (done, build, cache, old, review, busy, shown)
  shed clean [group or name ...]    shows what would be deleted; --yes deletes it. Without words: done
  shed history                      what was deleted
  shed restore <name>               puts a deleted worktree back, with its uncommitted changes

  shed tools [kind]                 what is installed (apps, connectors, skills, agents, plugins, hooks)
  shed skills [words]               finds a skill of any app, and the file to read
  shed info <name>                  one tool: where it is, version, files
  shed inspect <name or path>       safety check of its files; runs nothing
  shed off <name>, shed on <name>   turns it off or on, keeps its settings
  shed uninstall <name> --yes       removes it
  shed check                        updates, red flags and leftovers in everything
  shed update <name ...> | --all    installs updates

  shed search <words>               finds things in the official stores
  shed install <name> --in <apps>   installs it, after a safety check
  shed export <file.zip>            your setup in one file, without keys
  shed import <file.zip>            shows what it would add; --yes adds it

Options
  --json             answers in JSON
  --kind <kind>      app, connector, skill, agent, plugin or hook
  --in <a,b>         only in these apps, such as claude,codex,cursor
  --from <store>     the store to install from, when several have it
  --key NAME=VALUE   a value a connector needs
  --all              all updates, or skills that are switched off too
  --yes              really do it
  --allow-red-flags  install even though the safety check found a red flag or could not read it
"""

private struct Failure: Error { let text: String; init(_ text: String) { self.text = text } }

struct CLI {
    private var words: [String] = [], flags: Set<String> = [], values: [String: [String]] = [:]
    private var isJSON: Bool { flags.contains("json") }
    private var isSure: Bool { flags.contains("yes") }
    private var apps: [String] { (values["in"] ?? []).flatMap { $0.components(separatedBy: ",") }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    static func run(_ arguments: [String]) -> Int32 {
        do {
            let cli = try CLI(arguments)
            try cli.run()
            return 0
        } catch let failure as Failure {
            FileHandle.standardError.write(Data("shed: \(failure.text)\n".utf8))
            return 1
        } catch { return 1 }
    }

    init(_ arguments: [String]) throws {
        var rest = arguments[...]
        while let word = rest.popFirst() {
            guard word.hasPrefix("-"), word.count > 1 else { words.append(word); continue }
            let name = String(word.drop { $0 == "-" })
            switch name {
            case "json", "yes", "all", "allow-red-flags": flags.insert(name)
            case "y": flags.insert("yes")
            case "h", "help": flags.insert("help")
            case "in", "kind", "from", "key":
                guard let value = rest.popFirst() else { throw Failure("--\(name) needs a value") }
                values[name, default: []].append(value)
            default: throw Failure("unknown option \(word). See shed help.")
            }
        }
    }

    private func run() throws {
        guard let command = words.first, !flags.contains("help"), command != "help" else { return print(help) }
        let rest = Array(words.dropFirst())
        switch command {
        case "status": status()
        case "list", "worktrees": try list(command == "worktrees" ? ["done", "review", "busy"] : rest)
        case "clean": try clean(rest)
        case "history": history()
        case "restore": try restore(rest)
        case "tools": try tools(rest.first)
        case "skills": skills(rest)
        case "info": try info(rest)
        case "inspect": try inspectOne(rest)
        case "on", "off": try toggle(rest, on: command == "on")
        case "uninstall", "remove": try uninstall(rest)
        case "check": check()
        case "update": try update(rest)
        case "search": try search(rest)
        case "install": try install(rest)
        case "export": try exportFile(rest)
        case "import": try importFile(rest)
        default: throw Failure("unknown command \(command). See shed help.")
        }
    }

    // MARK: Answers

    private func answer(_ value: Any, _ lines: @autoclosure () -> [String]) {
        if isJSON, let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]) { print(String(decoding: data, as: UTF8.self)) }
        else { lines().forEach { print($0) } }
    }
    private func table(_ rows: [[String]]) -> [String] {
        guard let count = rows.map(\.count).max() else { return [] }
        let widths = (0..<count).map { column in min(60, rows.map { column < $0.count ? $0[column].count : 0 }.max() ?? 0) }
        return rows.map { row in "  " + row.enumerated().map { $0 == row.count - 1 ? $1 : $1.padding(toLength: max(widths[$0], $1.count), withPad: " ", startingAt: 0) }.joined(separator: "  ") }
    }
    private func finish(_ done: [String], _ failed: [String], _ verb: String) throws {
        answer(["done": done, "failed": failed], done.map { "\(verb) \($0)" })
        if !failed.isEmpty { throw Failure(failed.joined(separator: "\n      ")) }
    }

    // MARK: Cleaning

    private func json(_ item: Item) -> [String: Any] {
        var all: [String: Any] = ["name": item.name, "detail": item.detail, "group": item.group.rawValue, "paths": item.paths, "bytes": item.usage.size, "frees": item.usage.frees, "why": item.verdict.text, "canDelete": item.canDelete]
        all["pullRequest"] = item.verdict.url
        return all
    }
    private func rows(_ items: [Item]) -> [String] { table(items.map { [$0.group.rawValue, bytes($0.usage.frees), $0.name, $0.detail, $0.verdict.text == $0.detail ? "" : $0.verdict.text] }) }

    private func status() {
        let items = scan(), groups = Item.Group.allCases.map { group in (group, items.filter { $0.group == group }) }.filter { !$0.1.isEmpty }
        let free = freeSpace(), size = { (list: [Item]) in list.reduce(0) { $0 + $1.usage.frees } }
        answer(["free": free, "disk": diskSize(), "groups": Dictionary(uniqueKeysWithValues: groups.map { ($0.0.rawValue, ["count": $0.1.count, "frees": size($0.1)]) })],
               ["\(bytes(free)) free of \(bytes(diskSize()))"] + table(groups.map { [$0.0.rawValue, bytes(size($0.1)), $0.0.about] }))
    }

    private func pick(_ words: [String], from items: [Item]) throws -> [Item] {
        try words.flatMap { word -> [Item] in
            if let group = Item.Group(rawValue: word) { return items.filter { $0.group == group } }
            let found = items.filter { $0.name == word || $0.paths == [word] || $0.paths.contains((word as NSString).standardizingPath) }
            guard !found.isEmpty else { throw Failure("nothing is called \(word). See shed list.") }
            // A worktree and its build folder share a name. The worktree is what people mean by it.
            let trees = found.filter { $0.page == .worktrees }
            if trees.count == 1 { return trees }
            guard found.count == 1 else { throw Failure("\(found.count) things are called \(word). Use a path:\n" + found.map { "      \($0.paths.first ?? "")" }.joined(separator: "\n")) }
            return found
        }
    }

    private func list(_ words: [String]) throws {
        let items = scan(), shown = words.isEmpty ? items : try pick(words, from: items)
        answer(shown.map(json), shown.isEmpty ? ["Nothing here."] : rows(shown))
    }

    private func clean(_ words: [String]) throws {
        let targets = try pick(words.isEmpty ? ["done"] : words, from: scan())
        let kept = targets.filter { !$0.canDelete }, ready = targets.filter(\.canDelete)
        if !kept.isEmpty, ready.isEmpty { throw Failure(kept.map { "\($0.name): \($0.verdict.text)" }.joined(separator: "\n      ")) }
        let total = bytes(ready.reduce(0) { $0 + $1.usage.frees })
        guard isSure else {
            return answer(["wouldDelete": ready.map(json), "deleted": false], ready.isEmpty ? ["Nothing to clean."] : rows(ready) + ["Would free \(total). Nothing deleted yet, run again with --yes."]
                + (ready.contains { $0.group == .review } ? ["Unfinished worktrees are saved in git and go to the Trash."] : []))
        }
        var done: [String] = [], failed: [String] = []
        for item in ready { if let error = clearOut(item) { failed.append(error) } else { done.append(item.name) } }
        try finish(done, failed, "Deleted")
    }

    private func history() {
        let all = History.all()
        answer(all.map { ["name": $0.entry.name, "detail": $0.entry.detail, "date": $0.entry.date.ISO8601Format(), "bytes": $0.entry.bytes, "automatic": $0.entry.automatic, "canRestore": $0.entry.backup != nil && !$0.isRestored, "path": $0.entry.backup?.path ?? ""] },
               all.isEmpty ? ["Nothing deleted yet."] : table(all.map { [$0.entry.date.formatted(date: .abbreviated, time: .shortened), bytes($0.entry.bytes), $0.entry.name, $0.isRestored ? "restored" : $0.entry.backup != nil ? "can be restored" : ""] }))
    }

    private func restore(_ words: [String]) throws {
        guard let name = words.first else { throw Failure("say which one. See shed history.") }
        guard let entry = History.all().first(where: { !$0.isRestored && $0.entry.backup != nil && ($0.entry.name == name || $0.entry.backup?.path == name) })?.entry else { throw Failure("no deleted worktree is called \(name)") }
        if let error = putBack(entry) { throw Failure(error) }
        answer(["restored": entry.name, "path": entry.backup?.path ?? ""], ["Restored \(entry.name) in \(entry.backup?.path ?? "")"])
    }

    // MARK: Tools

    private static let kinds: [String: Tool.Kind] = ["app": .harness, "harnesse": .harness, "harness": .harness, "connector": .mcp, "mcp": .mcp, "skill": .skill, "agent": .agent, "plugin": .plugin, "hook": .hook]
    private func kind(_ word: String?) throws -> Tool.Kind? {
        guard let word = word ?? values["kind"]?.last else { return nil }
        let name = word.lowercased()
        guard let kind = Self.kinds[name] ?? Self.kinds[String(name.dropLast())] else { throw Failure("unknown kind \(word). Use app, connector, skill, agent, plugin or hook.") }
        return kind
    }

    private func json(_ tool: Tool) -> [String: Any] {
        ["name": tool.name, "kind": tool.kind.word, "about": tool.summary, "installs": tool.installs.map { install in
            var all: [String: Any] = ["in": install.owner, "on": install.enabled, "canRemove": install.remove != nil, "canSwitch": install.toggle != nil]
            all["path"] = install.path; all["note"] = install.note
            // Secret values never leave, only their names.
            all["facts"] = install.facts.map { $0.secret ? "\($0.label): hidden" : "\($0.label): \($0.value)" }
            return all
        }]
    }
    private func owners(_ tool: Tool) -> String { tool.installs.map { $0.owner + ($0.enabled ? "" : " (off)") }.joined(separator: ", ") }

    private func tools(_ word: String?) throws {
        let kind = try kind(word), all = scanTools().filter { kind == nil || $0.kind == kind }
        answer(all.map(json), table(all.map { [$0.kind.word, $0.name.count > 60 ? $0.name.prefix(57) + "..." : $0.name, owners($0)] }))
    }

    private func skills(_ words: [String]) {
        let plugins = scanTools().filter { $0.kind == .plugin }.flatMap(\.installs).filter(\.enabled).compactMap(\.contents)
        let all = skillLibrary(plugins: plugins, codexOff: codexSkillsOff((try? String(contentsOfFile: codexConfig, encoding: .utf8)) ?? ""), claudeOff: claudeSkillsOff())
        let shown = flags.contains("all") ? all : all.filter { !$0.isOff }, off = all.count - shown.count
        let found = Array(matching(words, in: shown).prefix(words.isEmpty ? .max : 8))
        // Short on purpose, because agents read this.
        var lines: [String]
        if found.isEmpty { lines = ["No skill for that."] }
        else if words.isEmpty { lines = [found.map { $0.name }.sorted().joined(separator: ", "), "\(off) more are switched off. --all shows them."] }
        else {
            lines = ["Read the file of the one that fits, then follow it."]
            for skill in found { lines += ["\(skill.name): \(skill.about.count > 180 ? skill.about.prefix(177) + "..." : skill.about)", "  \(skill.path)"] }
        }
        answer(found.map { ["name": $0.name, "about": $0.about, "path": $0.path, "on": !$0.isOff] }, lines)
    }

    private func find(_ words: [String]) throws -> Tool {
        guard let name = words.first else { throw Failure("say which one. See shed tools.") }
        let kind = try kind(nil), found = scanTools().filter { (kind == nil || $0.kind == kind) && ($0.name.lowercased() == name.lowercased() || $0.title.lowercased() == name.lowercased()) }
        guard let first = found.first else { throw Failure("\(name) is not installed. See shed tools.") }
        guard found.count == 1 else { throw Failure("several things are called \(name): \(found.map { "\($0.kind.word) \($0.name)" }.joined(separator: ", ")). Add --kind or the full name.") }
        return first
    }
    /// The places of a tool that --in names, or all of them.
    private func places(_ tool: Tool) throws -> [Install] {
        for app in apps where !tool.installs.contains(where: { $0.owner.lowercased() == app.lowercased() }) { throw Failure("\(tool.name) is not in \(app). It is in \(owners(tool)).") }
        return apps.isEmpty ? tool.installs : tool.installs.filter { install in apps.contains { $0.lowercased() == install.owner.lowercased() } }
    }

    private func info(_ words: [String]) throws {
        let tool = try find(words)
        var all = json(tool), lines = ["\(tool.title), \(tool.kind.word)", tool.summary].filter { !$0.isEmpty }
        for install in tool.installs {
            lines.append("  In \(install.owner)\(install.enabled ? "" : " (off)")\(install.path.map { ", \($0)" } ?? "")")
            lines += install.facts.map { "    \($0.label): \($0.secret ? "hidden" : $0.value)" }
            if let version = install.version?() {
                lines.append("    Version \(version.installed ?? "unknown")\(version.hasUpdate == true ? ", \(version.latest ?? "") is available" : "")")
                all["version"] = version.installed; all["latest"] = version.latest
            }
        }
        answer(all, lines)
    }

    private func json(_ report: SafetyReport) -> [String: Any] {
        ["verdict": report.verdict, "filesRead": report.filesRead, "unread": report.unread, "limits": report.limits,
         "findings": report.findings.map { ["level": "\($0.level)", "title": $0.title, "file": $0.file, "line": $0.line, "text": $0.text] }]
    }
    private func lines(_ report: SafetyReport) -> [String] {
        ["Safety check: \(report.verdict.lowercased()), \(report.filesRead) files read"] + report.findings.prefix(20).map { "  \($0.level): \($0.title), \($0.file):\($0.line)" } + ["  \(report.limits)"]
    }
    private func inspectOne(_ words: [String]) throws {
        guard let word = words.first else { throw Failure("say what to check: a name or a path") }
        let path = (word as NSString).expandingTildeInPath
        guard let folder = files.fileExists(atPath: path) ? path : try find(words).installs.compactMap(\.contents).first else { throw Failure("\(word) has no files to read") }
        let report = inspect(folder)
        answer(json(report), lines(report))
    }

    private func toggle(_ words: [String], on: Bool) throws {
        let tool = try find(words), all = try places(tool), ready = all.filter { $0.enabled != on }
        if ready.isEmpty { return answer(["done": [String](), "already": true], ["\(tool.title) is already \(on ? "on" : "off")."]) }
        var done: [String] = [], failed: [String] = []
        for install in ready {
            guard let toggle = install.toggle else { failed.append("\(tool.title) has no switch in \(install.owner)"); continue }
            if let error = toggle(on) { failed.append("\(install.owner): \(error)") } else { done.append("\(tool.title) in \(install.owner)") }
        }
        try finish(done, failed, "Turned \(on ? "on" : "off")")
    }

    private func uninstall(_ words: [String]) throws {
        let tool = try find(words), ready = try places(tool).filter { $0.remove != nil }
        guard !ready.isEmpty else { throw Failure("\(tool.title) cannot be removed by Shed") }
        guard isSure else { return answer(["wouldRemove": ready.map { ["from": $0.owner, "how": $0.removal] }, "removed": false], ready.map { "  From \($0.owner): \($0.removal)" } + ["Nothing removed yet, run again with --yes."]) }
        var done: [String] = [], failed: [String] = []
        for install in ready { if let error = install.remove?() { failed.append("\(install.owner): \(error)") } else { done.append("\(tool.title) from \(install.owner)") } }
        try finish(done, failed, "Removed")
    }

    private func check() {
        let tools = scanTools(), updates = findUpdates(tools), (flags, checked) = findFlags(tools), left = leftovers(tools), accepted = acceptedFlags
        let open = flags.filter { !accepted.contains($0.id) }, byTool = Dictionary(grouping: left) { $0.tool.id }.values.sorted { $0[0].tool.name < $1[0].tool.name }
        answer(["updates": updates.map { ["name": $0.name, "from": $0.from, "to": $0.to, "command": $0.command ?? "", "canUpdate": $0.run != nil] }, "checked": checked,
                "redFlags": open.map { ["tool": $0.tool.name, "kind": $0.tool.kind.word, "title": $0.finding.title, "file": $0.finding.file, "line": $0.finding.line, "text": $0.finding.text] },
                "leftovers": left.map { ["name": $0.tool.name, "in": $0.install.owner, "why": $0.install.note ?? ""] }],
               ["\(updates.count) updates"] + table(updates.map { [$0.name, "\($0.from) to \($0.to)", $0.command ?? "update it in the app"] })
                + ["\(open.count) red flags in \(checked) tools"] + table(open.map { [$0.tool.title, $0.finding.title, "\($0.finding.file):\($0.finding.line)"] })
                + ["\(byTool.count) leftovers"] + table(byTool.map { [$0[0].tool.title, $0.map(\.install.owner).joined(separator: ", "), $0[0].install.note ?? ""] }))
    }

    private func update(_ words: [String]) throws {
        let updates = findUpdates(scanTools()), isAll = flags.contains("all")
        guard isAll || !words.isEmpty else { throw Failure("say which one, or --all. See shed check.") }
        let ready = isAll ? updates.filter { $0.run != nil } : try words.flatMap { word -> [Update] in
            // The same app can be installed twice, such as from npm and by its own installer.
            let mine = updates.filter { $0.name.lowercased() == word.lowercased() }
            guard !mine.isEmpty else { throw Failure("there is no update for \(word)") }
            guard mine.contains(where: { $0.run != nil }) else { throw Failure("\(word) can only be updated in the app") }
            return mine.filter { $0.run != nil }
        }
        var done: [String] = [], failed: [String] = []
        for update in ready { if let error = update.run?() { failed.append("\(update.name): \(error)") } else { done.append("\(update.name) to \(update.to)") } }
        if ready.isEmpty { return answer(["done": [String]()], ["Everything is up to date."]) }
        try finish(done, failed, "Updated")
    }

    // MARK: Stores

    private func offers(_ query: String) throws -> [Offer] {
        let wanted = try kind(nil).map { [$0] } ?? [.plugin, .skill, .mcp, .harness]
        return parallel(wanted) { kind in combined(parallel(offerSources(kind, fresh: false)) { $0().offers }) }.flatMap { $0 }
    }
    private func json(_ offer: Offer) -> [String: Any] {
        ["name": offer.name, "title": offer.title, "kind": offer.kind.word, "store": offer.shelf, "about": offer.summary, "id": offer.key]
    }

    private func search(_ words: [String]) throws {
        let query = words.joined(separator: " ").lowercased()
        guard !query.isEmpty else { throw Failure("say what to look for") }
        let all = try offers(query).filter { offer in words.allSatisfy { offer.text.contains($0.lowercased()) } }
        // Names that match come first.
        let found = Array((all.filter { $0.name.lowercased().contains(query) || $0.title.lowercased().contains(query) } + all.filter { !($0.name.lowercased().contains(query) || $0.title.lowercased().contains(query)) }).prefix(40))
        answer(found.map(json), found.isEmpty ? ["Nothing found."] : table(found.map { [$0.kind.word, $0.name, $0.shelf, String($0.summary.prefix(70))] }) + (all.count > 40 ? ["  and \(all.count - 40) more"] : []))
    }

    private func install(_ words: [String]) throws {
        guard let name = words.first?.lowercased() else { throw Failure("say what to install. See shed search.") }
        let store = values["from"]?.last?.lowercased()
        let found = try offers(name).filter { ($0.name.lowercased() == name || $0.title.lowercased() == name || $0.key.lowercased() == name) && (store == nil || $0.shelf.lowercased() == store) }
        guard let offer = found.first else { throw Failure("\(name) is not in the stores. Try shed search \(name).") }
        guard found.count == 1 else { throw Failure("several things are called \(name). Add --kind or --from:\n" + found.map { "      --kind \($0.kind.word) --from \"\($0.shelf)\"" }.joined(separator: "\n")) }

        var keys: [String: String] = [:]
        for pair in values["key"] ?? [] {
            guard let split = pair.firstIndex(of: "=") else { throw Failure("--key needs NAME=VALUE") }
            keys[String(pair[..<split])] = String(pair[pair.index(after: split)...])
        }
        var choices: [String], folder: String?, report: SafetyReport?
        switch offer.source {
        case .harness(let harness): choices = harness.parts.keys.sorted()
        case .server(let server):
            choices = serverApps(server)
            let missing = server.keys.map(\.name).filter { keys[$0] == nil }
            if !missing.isEmpty { throw Failure("it needs \(missing.map { "--key \($0)=..." }.joined(separator: " "))") }
        default:
            let got = contents(offer)
            folder = got.folder
            report = got.folder.map(inspect)
            let whole = offer.native.keys.sorted().filter { commands($0.lowercased()).first != nil }
            choices = offer.kind == .skill ? skillApps() : whole + (got.folder.map { PluginParts($0, only: offer.only).apps } ?? []).filter { !whole.contains($0) }
            if got.folder == nil, whole.isEmpty { throw Failure(got.error ?? "its files cannot be read") }
        }
        guard !choices.isEmpty else { throw Failure("none of your apps can use it") }
        let targets = try apps.map { app in
            guard let match = choices.first(where: { $0.lowercased() == app.lowercased() }) else { throw Failure("it cannot go in \(app). Use \(choices.joined(separator: ", ")).") }
            return match
        }
        if let report, !isJSON { lines(report).forEach { print($0) } }
        guard !targets.isEmpty || choices.count == 1 else { throw Failure("say where with --in \(choices.map { $0.lowercased() }.joined(separator: ","))") }
        let isUnread = offer.hasFiles && (report?.filesRead ?? 0) == 0
        if isUnread, !flags.contains("allow-red-flags") { throw Failure("its files could not be read, so there is no safety check. Look at it in the Shed app, or add --allow-red-flags.") }
        if (report?.count(.danger) ?? 0) > 0 && !flags.contains("allow-red-flags") { throw Failure("the safety check found a red flag, so it was not installed. A person should look at it first. --allow-red-flags installs it anyway.") }
        var done: [String] = [], failed: [String] = []
        for app in targets.isEmpty ? choices : targets {
            if let error = offer.install(in: app, folder: folder, keys: keys) { failed.append("\(app): \(error)") } else { done.append(offer.kind == .harness ? "\(offer.title) (\(app.lowercased()))" : "\(offer.title) in \(app)") }
        }
        try finish(done, failed, "Installed")
        if !isJSON, offer.kind != .harness { print("Restart open sessions to use it.") }
    }

    private func exportFile(_ words: [String]) throws {
        guard let file = words.first.map({ URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).path }) else { throw Failure("say where to save it, such as my-setup.zip") }
        guard !files.fileExists(atPath: file) || isSure else { throw Failure("\(file) exists. --yes replaces it.") }
        let (setup, error) = exportSetup(scanTools(), to: file)
        if let error { throw Failure(error) }
        answer(["file": file, "left": setup.left], ["Saved \(setup.text) in \(file)", "Keys are not in it."] + setup.left.map { "  Left out: \($0)" })
    }

    private func importFile(_ words: [String]) throws {
        guard let file = words.first.map({ URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).path }) else { throw Failure("say which file") }
        let (items, error) = readSetup(file, tools: scanTools())
        if let error { throw Failure(error) }
        var keys: [String: String] = [:]
        for pair in values["key"] ?? [] { if let split = pair.firstIndex(of: "=") { keys[String(pair[..<split])] = String(pair[pair.index(after: split)...]) } }
        let wanted = items.filter { ($0.isPicked || flags.contains("all")) && $0.needs.allSatisfy { keys[$0] != nil } }
        guard isSure else {
            return answer(["wouldAdd": items.map { ["kind": $0.kind.word, "name": $0.name, "in": $0.apps, "needs": $0.needs, "picked": $0.isPicked] as [String: Any] }], items.isEmpty ? ["Everything in it is already here."]
                : table(items.map { [$0.kind.word, $0.name, $0.apps.joined(separator: ", "), $0.needs.isEmpty ? $0.isPicked ? "" : "only with --all" : "needs --key \($0.needs.joined(separator: ", "))"] }) + ["Nothing added yet, run again with --yes."])
        }
        var done: [String] = [], failed: [String] = []
        for item in wanted { if let error = item.install(keys) { failed.append(error) } else { done.append(item.name) } }
        try finish(done, failed, "Added")
    }
}


extension Tool.Kind {
    /// What it is called in the command and its JSON.
    var word: String { switch self { case .harness: "app"; case .mcp: "connector"; case .skill: "skill"; case .agent: "agent"; case .plugin: "plugin"; case .hook: "hook" } }
    /// What the app calls it.
    var title: String { switch self { case .harness: "Apps"; case .mcp: "Connectors"; default: rawValue } }
}

extension Item.Group {
    var about: String {
        switch self {
        case .done: "finished work: merged worktrees and old temp folders"
        case .build: "build folders not used for a week"
        case .cache: "download caches of dev tools"
        case .old: "old devices and browsers, may hold your data"
        case .recent: "build folders used this week"
        case .review: "unfinished worktrees"
        case .busy: "in use or locked, never touched"
        case .shown: "other big folders, never touched"
        }
    }
}

// MARK: Installing the command

enum Command {
    static let path = "\(home)/.local/bin/shed"
    /// Homebrew's own path for the newest version, because the folder of this version goes away with an update.
    static var program: String? { Bundle.main.executablePath?.replacing(#/\/Cellar\/shed\/[^\/]+\//#, with: "/opt/shed/") }
    /// Homebrew brings the command itself.
    static var isInstalled: Bool { program?.contains("/opt/shed/") == true || (try? String(contentsOfFile: path, encoding: .utf8))?.contains("Shed.app") == true }

    /// A script instead of a link, so the app keeps its own name and settings.
    static func install() -> String? {
        guard let program, program.contains("Shed.app") else { return "Open Shed from Applications first." }
        if files.fileExists(atPath: path), !isInstalled { return "Another program is already at \(path)." }
        do {
            try files.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try "#!/bin/sh\n# Made by Shed.app\nexec \"\(program)\" cli \"$@\"\n".write(toFile: path, atomically: true, encoding: .utf8)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            return nil
        } catch { return error.localizedDescription }
    }
}
