import Foundation

// Turning things off without losing them, and the hooks AI apps run by themselves.

// MARK: What is off

/// Config entries that were turned off, kept exactly as they were. They can hold keys, so only this user can read the file.
enum Parked {
    nonisolated(unsafe) static var file = "\(home)/Library/Application Support/Shed/off.json"

    static func all(_ place: String) -> [String: [String: Any]] { json(file)?[place] as? [String: [String: Any]] ?? [:] }

    /// Several apps can be changed at once, and they share this file.
    private static let lock = NSLock()

    static func set(_ name: String, in place: String, to entry: [String: Any]?) -> String? {
        lock.lock(); defer { lock.unlock() }
        var root = json(file) ?? [:]
        // A file that cannot be read must not be replaced: it holds what was turned off.
        if json(file) == nil, files.fileExists(atPath: file) { return "Could not read \(file), nothing changed" }
        var list = root[place] as? [String: Any] ?? [:]
        list[name] = entry
        root[place] = list.isEmpty ? nil : list
        do {
            try files.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes])
            // Created private first, so the keys are never readable by others.
            let draft = file + ".new"
            try? files.removeItem(atPath: draft)
            guard files.createFile(atPath: draft, contents: data, attributes: [.posixPermissions: 0o600]), rename(draft, file) == 0 else { return "Could not write \(file)" }
            return nil
        } catch { return error.localizedDescription }
    }

    /// Parks it first, so it is never in neither place.
    static func turnOff(_ name: String, in place: String, _ entry: [String: Any], remove: () -> String?) -> String? {
        if let error = set(name, in: place, to: entry) { return error }
        if let error = remove() { _ = set(name, in: place, to: nil); return error }
        return nil
    }
    static func turnOn(_ name: String, in place: String, add: ([String: Any]) -> String?) -> String? {
        guard let entry = all(place)[name] else { return "\(name) is not turned off" }
        return add(entry) ?? set(name, in: place, to: nil)
    }
}

/// Skills and agents are off while they sit next to the folder their app reads.
func moveAside(_ path: String, on: Bool) -> String? {
    let folder = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
    let target = on ? String(folder.dropLast("-off".count)) : folder + "-off"
    guard !files.fileExists(atPath: "\(target)/\(name)") else { return "There is another \(name) in \(target)." }
    do {
        try files.createDirectory(atPath: target, withIntermediateDirectories: true)
        try files.moveItem(atPath: path, toPath: "\(target)/\(name)")
        return nil
    } catch { return error.localizedDescription }
}

// MARK: Hooks

/// One command an app runs by itself. `event` and `matcher` say when.
struct Hook {
    var event: String, matcher: String, run: [String: Any]
    /// Cursor lists the commands right under the event.
    var isFlat = false

    var command: String { (run["command"] ?? run["prompt"] ?? run["url"]) as? String ?? (run["type"] as? String ?? "") }
    var id: String { "\(event) | \(matcher) | \(command)" }
    var parked: [String: Any] { ["event": event, "matcher": matcher, "run": run, "flat": isFlat] }

    init(event: String, matcher: String, run: [String: Any], isFlat: Bool = false) { self.event = event; self.matcher = matcher; self.run = run; self.isFlat = isFlat }
    init?(parked: [String: Any]) {
        guard let event = parked["event"] as? String, let run = parked["run"] as? [String: Any] else { return nil }
        self.init(event: event, matcher: parked["matcher"] as? String ?? "", run: run, isFlat: parked["flat"] as? Bool ?? false)
    }

    var when: String {
        let tool = matcher.isEmpty || matcher == "*" ? "tool" : matcher.replacingOccurrences(of: "|", with: " or ")
        switch event.lowercased() {
        case "pretooluse", "beforetool": return "Before every \(tool) call"
        case "posttooluse", "aftertool": return "After every \(tool) call"
        case "userpromptsubmit", "beforesubmitprompt", "beforeagent": return "Each time you send a message"
        case "sessionstart": return "When a session starts"
        case "sessionend": return "When a session ends"
        case "stop", "afteragent": return "When the AI finishes"
        case "subagentstop": return "When a subagent finishes"
        case "notification": return "When the AI needs you"
        case "precompact", "precompress": return "Before a long chat is shortened"
        case "beforeshellexecution": return "Before every command"
        case "aftershellexecution": return "After every command"
        case "afterfileedit": return "After every file edit"
        default: return "On \(event)"
        }
    }
}

func readHooks(_ root: [String: Any]?) -> [Hook] {
    (root?["hooks"] as? [String: Any] ?? [:]).sorted { $0.key < $1.key }.flatMap { event, groups in
        (groups as? [[String: Any]] ?? []).flatMap { group -> [Hook] in
            let matcher = group["matcher"] as? String ?? ""
            guard let list = group["hooks"] as? [[String: Any]] else { return [Hook(event: event, matcher: matcher, run: group, isFlat: true)] }
            return list.map { Hook(event: event, matcher: matcher, run: $0) }
        }
    }
}

func removeHook(_ hook: Hook, from file: String, backups: String = backupFolder) -> String? {
    editJSON(file, backups: backups) { root in
        guard var events = root["hooks"] as? [String: Any], var groups = events[hook.event] as? [[String: Any]] else { return "It is not in \(file) anymore." }
        func same(_ run: [String: Any]) -> Bool { NSDictionary(dictionary: run).isEqual(to: hook.run) }
        guard let index = groups.firstIndex(where: { group in
            hook.isFlat ? same(group) : (group["matcher"] as? String ?? "") == hook.matcher && (group["hooks"] as? [[String: Any]])?.contains(where: same) == true
        }) else { return "It is not in \(file) anymore." }
        var rest = groups[index]["hooks"] as? [[String: Any]] ?? []
        rest.firstIndex(where: same).map { _ = rest.remove(at: $0) }
        if hook.isFlat || rest.isEmpty { groups.remove(at: index) } else { groups[index]["hooks"] = rest }
        events[hook.event] = groups.isEmpty ? nil : groups
        root["hooks"] = events
        return nil
    }
}

func addHook(_ hook: Hook, to file: String, backups: String = backupFolder) -> String? {
    editJSON(file, backups: backups) { root in
        var events = root["hooks"] as? [String: Any] ?? [:], groups = events[hook.event] as? [[String: Any]] ?? []
        if hook.isFlat { groups.append(hook.run) }
        else { groups.append((hook.matcher.isEmpty ? [:] : ["matcher": hook.matcher]).merging(["hooks": [hook.run]]) { $1 }) }
        events[hook.event] = groups
        root["hooks"] = events
        return nil
    }
}

let hookFiles = [("Claude", ".claude/settings.json"), ("Codex", ".codex/hooks.json"), ("Gemini", ".gemini/settings.json"), ("Cursor", ".cursor/hooks.json")]

/// The script a command starts, when it is a file here.
func script(of command: String) -> String? {
    command.split(separator: " ").map { word in
        word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).replacingOccurrences(of: "${HOME}", with: home).replacingOccurrences(of: "$HOME", with: home).replacing(#/^~(?=\/)/#, with: home)
    }.first { $0.hasPrefix(home + "/") && files.fileExists(atPath: $0) && !isDirectory($0) }
}

/// Everything AI apps run by themselves, one tool for each command.
func scanHooks(_ add: (Tool.Kind, String, String, Install) -> Void) {
    for (owner, name) in hookFiles {
        let file = "\(home)/\(name)", place = "\(owner) hooks"
        let on = readHooks(json(file)).map { ($0, true) }, off = Parked.all(place).values.compactMap(Hook.init(parked:)).map { ($0, false) }
        // The same command at several moments is one tool.
        for (_, list) in Dictionary(grouping: on + off, by: { "\($0.0.command)\($0.1)" }).sorted(by: { $0.key < $1.key }) {
            let hooks = list.map(\.0), isOn = list[0].1, moments = hooks.map(\.when).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            var install = Install(owner: owner, path: file, removal: "Takes it out of the settings. The file is backed up first.", enabled: isOn, contents: script(of: hooks[0].command),
                                  facts: [Fact(label: "Runs", value: hooks[0].command)] + moments.map { Fact(label: "When", value: $0) })
            nonisolated(unsafe) let mine = hooks
            install.toggle = { on in
                mine.lazy.compactMap { hook in
                    on ? Parked.turnOn(hook.id, in: place) { _ in addHook(hook, to: file) } : Parked.turnOff(hook.id, in: place, hook.parked) { removeHook(hook, from: file) }
                }.first
            }
            install.remove = { mine.lazy.compactMap { isOn ? removeHook($0, from: file) : Parked.set($0.id, in: place, to: nil) }.first }
            add(.hook, hooks[0].command, moments.joined(separator: ". "), install)
        }
    }
}

// MARK: Self-test

func testSwitches(root: String) {
    let config = "\(root)/hooks.json", backups = "\(root)/hook-backups"
    Parked.file = "\(root)/off.json"
    func read() -> NSDictionary { NSDictionary(contentsOf: config) }
    func write(_ text: String) { try! text.write(toFile: config, atomically: true, encoding: .utf8) }
    write(#"{"a":1,"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"x"},{"type":"command","command":"y","timeout":5}]}],"Stop":[{"hooks":[{"type":"command","command":"x"}]}]}}"#)
    let hooks = readHooks(json(config))
    precondition(hooks.map(\.id) == ["PreToolUse | Bash | x", "PreToolUse | Bash | y", "Stop |  | x"] && hooks.map(\.when) == ["Before every Bash call", "Before every Bash call", "When the AI finishes"])
    for hook in hooks { precondition(Parked.turnOff(hook.id, in: "T", hook.parked) { removeHook(hook, from: config, backups: backups) } == nil) }
    precondition(readHooks(json(config)).isEmpty && json(config)?["a"] as? Int == 1 && Parked.all("T").count == 3)
    precondition((try? files.attributesOfItem(atPath: Parked.file))?[.posixPermissions] as? Int == 0o600, "keys readable by others")
    precondition(removeHook(hooks[0], from: config, backups: backups) != nil)
    for hook in Parked.all("T").values.compactMap(Hook.init(parked:)) { precondition(Parked.turnOn(hook.id, in: "T") { _ in addHook(hook, to: config, backups: backups) } == nil) }
    precondition(Set(readHooks(json(config)).map(\.id)) == Set(hooks.map(\.id)) && Parked.all("T").isEmpty && readHooks(json(config)).contains { $0.run["timeout"] as? Int == 5 })
    write(#"{"version":1,"hooks":{"afterFileEdit":[{"command":"z"}]}}"#)
    let flat = readHooks(json(config))[0], before = read()
    precondition(flat.isFlat && removeHook(flat, from: config, backups: backups) == nil && addHook(Hook(parked: flat.parked)!, to: config, backups: backups) == nil && read() == before)
    // A failed change leaves it where it was, and a broken file is not replaced.
    precondition(Parked.turnOff("n", in: "T", ["k": 1]) { "no" } == "no" && Parked.all("T").isEmpty)
    try! "{broken".write(toFile: Parked.file, atomically: true, encoding: .utf8)
    precondition(Parked.set("n", in: "T", to: ["k": 1]) != nil)

    let skill = "\(root)/x/skills/s"
    try! files.createDirectory(atPath: skill, withIntermediateDirectories: true)
    precondition(moveAside(skill, on: false) == nil && isDirectory("\(root)/x/skills-off/s") && moveAside("\(root)/x/skills-off/s", on: true) == nil && isDirectory(skill))
    print("ok  switches, hooks")
}

private extension NSDictionary {
    convenience init(contentsOf file: String) { self.init(dictionary: json(file) ?? [:]) }
}
