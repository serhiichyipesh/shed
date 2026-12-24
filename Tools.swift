import AppKit

/// One tool, skill, etc. It can be installed in several AI apps at once.
struct Tool: Identifiable {
    enum Kind: String, CaseIterable {
        case harness = "Harnesses", mcp = "MCPs", skill = "Skills", agent = "Agents", plugin = "Plugins", hook = "Hooks"
    }
    let kind: Kind, name: String
    var summary = ""
    var installs: [Install] = []
    var id: String { kind.rawValue + name }
}

struct Install {
    var owner: String
    var path: String?
    /// A problem or limit worth showing in the row.
    var note: String?
    /// What removing does, shown before confirming.
    var removal = "Moves to the Trash, so you can put it back."
    var enabled = true
    var isEmpty = false
    /// The skill, agent or plugin files, when they can be shown.
    var contents: String?
    var facts: [Fact] = []
    /// Set when this MCP server can be copied to another app.
    var server: Server?
    /// Looks up the installed and newest version. The newest comes from the internet.
    var version: (@Sendable () -> Version)?
    /// The command that updates it, and what runs it.
    var updateCommand: String?
    var update: (@Sendable () -> String?)?
    /// Each returns an error message, or nil on success.
    var remove: (@Sendable () -> String?)?
    var toggle: (@Sendable (Bool) -> String?)?
}

let files = FileManager.default

func names(_ dir: String) -> [String] {
    ((try? files.contentsOfDirectory(atPath: dir)) ?? []).filter { !$0.hasPrefix(".") }
}

func isDirectory(_ path: String) -> Bool {
    var directory: ObjCBool = false
    return files.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
}

func json(_ path: String) -> [String: Any]? {
    files.contents(atPath: path).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
}

func commands(_ name: String) -> [String] {
    ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.bun/bin", "\(home)/.cargo/bin", "\(home)/.kimi-code/bin", "\(home)/.opencode/bin"]
        .map { "\($0)/\(name)" }.filter(files.isExecutableFile)
}

/// Runs an AI app's own command, so the app stays in charge of its config format.
func change(_ args: [String], cwd: String = home, timeout: TimeInterval? = nil) -> String? {
    let result = run(args, cwd: cwd, errors: true, timeout: timeout)
    return result.ok ? nil : result.out.isEmpty ? "The command failed" : String(result.out.suffix(300))
}

private func trash(_ path: String) -> String? {
    do { try files.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil); return nil }
    catch { return error.localizedDescription }
}

// MARK: Harnesses

private func isRunning(app path: String) -> Bool {
    NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == path }
}

private func appInstall(_ path: String, cask: String) -> Install {
    Install(owner: "App", path: path, removal: "Moves the app to the Trash. Its settings and chat history stay.", version: {
        // Read from the file, because Bundle keeps the old values after an update.
        Version(installed: NSDictionary(contentsOfFile: "\(path)/Contents/Info.plist")?["CFBundleShortVersionString"] as? String,
                latest: cask.isEmpty ? nil : latestCask(cask))
    }, remove: {
        isRunning(app: path) ? "\((path as NSString).lastPathComponent) is open. Quit it first." : trash(path)
    })
}

func cliInstall(_ link: String) -> Install {
    let cli = (link as NSString).lastPathComponent
    let real = realPath(link), parts = real.components(separatedBy: "/")
    func after(_ folder: String) -> String? { parts.firstIndex(of: folder).flatMap { $0 + 1 < parts.count ? parts[$0 + 1] : nil } }
    var install = Install(owner: "Own installer", path: real)
    let uninstall: @Sendable () -> String?
    if let cask = after("Caskroom") ?? after("Cellar") {
        install.owner = "Homebrew"
        install.removal = "Runs brew uninstall \(cask). Settings and chat history stay."
        let brew = real.hasPrefix("/usr/local") ? "/usr/local/bin/brew" : "/opt/homebrew/bin/brew"
        let isCask = parts.contains("Caskroom"), kind = isCask ? "--cask" : "--formula"
        let installed = parts.firstIndex(of: cask).flatMap { $0 + 1 < parts.count ? parts[$0 + 1] : nil }?.components(separatedBy: ",")[0]
        install.version = { Version(installed: installed, latest: isCask ? latestCask(cask) : latestFormula(cask)) }
        install.updateCommand = "brew upgrade \(cask)"
        install.update = { change([brew, "upgrade", kind, cask], timeout: 600) }
        uninstall = { change([brew, "uninstall", kind, cask]) }
    } else if let index = parts.firstIndex(of: "node_modules"), index > 1, index + 1 < parts.count {
        let package = parts[index + 1].hasPrefix("@") ? parts[(index + 1)...].prefix(2).joined(separator: "/") : parts[index + 1]
        let prefix = parts[..<(index - 1)].joined(separator: "/") // <prefix>/lib/node_modules/<package>
        install.owner = "npm"
        install.removal = "Runs npm uninstall -g \(package). Settings and chat history stay."
        let npm: @Sendable ([String]) -> String? = { args in
            let nvm = "\(home)/.nvm/versions/node"
            let folders = ["\(prefix)/bin", "/opt/homebrew/bin", "/usr/local/bin"] + names(nvm).map { "\(nvm)/\($0)/bin" }
            guard let bin = folders.first(where: { files.isExecutableFile(atPath: "\($0)/npm") }) else { return "npm was not found" }
            // npm is a node script, so node has to be on PATH.
            return change(["/usr/bin/env", "PATH=\(bin):/usr/bin:/bin", "\(bin)/npm"] + args + ["-g", "--prefix", prefix], timeout: 600)
        }
        // From package.json, not from the command: some tools update themselves as soon as they start.
        install.version = { Version(installed: json("\(prefix)/lib/node_modules/\(package)/package.json")?["version"] as? String, latest: latestNPM(package)) }
        install.updateCommand = "npm install -g \(package)@latest"
        install.update = { npm(["install", "\(package)@latest"]) }
        uninstall = { npm(["uninstall", package]) }
    } else {
        // Tools such as cursor-agent keep every version in ~/.local/share/<tool>, linked from a bin folder.
        let share = "\(realPath(home))/.local/share/"
        let target = real.hasPrefix(share) ? share + real.dropFirst(share.count).prefix { $0 != "/" } : real
        let bin = (link as NSString).deletingLastPathComponent
        let links = names(bin).map { "\(bin)/\($0)" }.filter { $0 != target && realPath($0) == real }
        install.removal = "Moves the program to the Trash. Settings and chat history stay."
        let folder = after("versions")
        install.version = {
            let printed = folder ?? run([link, "--version"], cwd: home, timeout: 20).out.firstMatch(of: #/[0-9]+\.[0-9][^\s]*/#).map { String($0.0) }
            return Version(installed: printed, latest: latestOwn(cli))
        }
        if ["cursor-agent", "kimi", "claude"].contains(cli) {
            install.updateCommand = "\(cli) update"
            install.update = { change([link, "update"], timeout: 600) }
        }
        uninstall = { trash(target) ?? links.compactMap(trash).first }
    }
    install.remove = {
        guard let open = openPaths(), !open.contains(real) else { return "\((link as NSString).lastPathComponent) is running. Quit it first." }
        return uninstall()
    }
    return install
}

// MARK: Config files

let backupFolder = "\(home)/Library/Application Support/Shed/Backups"

/// Configs can hold tokens, so the backup folder is private to this user.
func backup(_ file: String, to folder: String = backupFolder) -> Bool {
    let name = "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(4))-\((file as NSString).lastPathComponent)"
    do {
        try files.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try files.copyItem(atPath: realPath(file), toPath: "\(folder)/\(name)")
        return true
    } catch { return false }
}

/// Backs the file up, changes it and keeps its permissions. The change returns an error to stop.
func editJSON(_ file: String, backups: String = backupFolder, _ edit: (inout [String: Any]) -> String?) -> String? {
    let path = realPath(file)
    guard var root = json(path) else { return "Could not read \(file)" }
    if let error = edit(&root) { return error }
    guard backup(path, to: backups) else { return "Could not back up \(file), nothing changed" }
    do {
        let mode = try files.attributesOfItem(atPath: path)[.posixPermissions]
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes])
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        if let mode { try files.setAttributes([.posixPermissions: mode], ofItemAtPath: path) }
        return nil
    } catch { return error.localizedDescription }
}

func removeFromJSON(_ name: String, key: String, file: String, backups: String = backupFolder) -> String? {
    editJSON(file, backups: backups) { root in
        guard var servers = root[key] as? [String: Any] else { return "Could not read \(file)" }
        servers[name] = nil
        root[key] = servers
        return nil
    }
}

/// Drops `[name]` and its `[name.…]` children from TOML text.
func removingSection(_ name: String, from toml: String) -> String {
    var dropping = false
    return toml.components(separatedBy: "\n").filter { line in
        if line.hasPrefix("[") { dropping = line.hasPrefix("[\(name)]") || line.hasPrefix("[\(name).") }
        return !dropping
    }.joined(separator: "\n")
}

func settingEnabled(_ on: Bool, section: String, in toml: String) -> String {
    var lines = toml.components(separatedBy: "\n")
    guard let header = lines.firstIndex(where: { $0.hasPrefix("[\(section)]") }) else { return toml + "\n\n[\(section)]\nenabled = \(on)\n" }
    let end = lines[(header + 1)...].firstIndex { $0.hasPrefix("[") } ?? lines.endIndex
    if let line = lines[(header + 1)..<end].firstIndex(where: { $0.hasPrefix("enabled") }) {
        lines[line] = "enabled = \(on)"
    } else {
        lines.insert("enabled = \(on)", at: header + 1)
    }
    return lines.joined(separator: "\n")
}

let codexConfig = "\(home)/.codex/config.toml"

/// Edits Codex's config, then asks Codex to read it. If Codex cannot, the old text goes back.
func editCodex(_ codex: String, _ edit: (String) -> String) -> String? {
    let path = realPath(codexConfig)
    guard let old = try? String(contentsOfFile: path, encoding: .utf8) else { return "Could not read \(codexConfig)" }
    guard backup(path) else { return "Could not back up \(codexConfig), nothing changed" }
    func write(_ text: String) -> Bool {
        let mode = (try? files.attributesOfItem(atPath: path))?[.posixPermissions]
        guard (try? text.write(toFile: path, atomically: true, encoding: .utf8)) != nil else { return false }
        if let mode { try? files.setAttributes([.posixPermissions: mode], ofItemAtPath: path) }
        return true
    }
    guard write(edit(old)) else { return "Could not write \(codexConfig)" }
    if run([codex, "mcp", "list", "--json"], cwd: home).ok { return nil }
    return write(old) ? "Codex did not accept the change, so it was undone" : "Codex rejected the change. Restore \(codexConfig) from \(backupFolder)"
}

// MARK: Scan

func silentText(_ app: String) -> String { "\(app) did not answer, so some of its items may be missing." }

/// The `description:` text from a skill's or agent's front matter.
func summary(_ file: String) -> String {
    guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return "" }
    let lines = Array(text.components(separatedBy: .newlines).prefix(80))
    guard let index = lines.firstIndex(where: { $0.hasPrefix("description:") || $0.hasPrefix("description =") }) else { return "" }
    let first = lines[index].dropFirst("description:".count).trimmingCharacters(in: CharacterSet(charactersIn: " ="))
    // The text can go on in indented lines, with or without a ">" or "|" in front.
    let rest = lines[(index + 1)...].prefix { $0.hasPrefix(" ") || $0.hasPrefix("\t") }.map { $0.trimmingCharacters(in: .whitespaces) }
    let isBlock = first.hasPrefix(">") || first.hasPrefix("|")
    return ((isBlock ? [] : [first]) + rest).filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
}

/// Without `askApps` it is only what is on disk, which is quick. `silent` hears of each AI app that did not answer.
func scanTools(askApps: Bool = true, silent: (String) -> Void = { FileHandle.standardError.write(Data("shed: \(silentText($0))\n".utf8)) }) -> [Tool] {
    var found: [String: Tool] = [:]
    func add(_ kind: Tool.Kind, _ name: String, _ summary: String = "", _ install: Install) {
        var tool = found[kind.rawValue + name] ?? Tool(kind: kind, name: name)
        if tool.summary.isEmpty { tool.summary = summary }
        tool.installs.append(install)
        found[tool.id] = tool
    }
    let claude = commands("claude").first, codex = commands("codex").first
    var quiet: Set<String> = []
    func ask(_ app: String, _ args: [String]) -> Data {
        // One that did not answer is not asked again, so it costs one wait and not two.
        guard askApps, !quiet.contains(app) else { return Data() }
        let result = run(args, cwd: home, timeout: 20)
        if !result.ok { quiet.insert(app); silent(app) }
        return Data(result.out.utf8)
    }
    let codexText = (try? String(contentsOfFile: codexConfig, encoding: .utf8)) ?? ""

    // Harnesses
    for harness in harnesses where !harness.isEssential {
        for path in harness.cli.isEmpty ? [] : commands(harness.cli) { add(.harness, harness.name, harness.about, cliInstall(path)) }
        let path = "/Applications/\(harness.app).app"
        if !harness.app.isEmpty, files.fileExists(atPath: path) { add(.harness, harness.name, harness.about, appInstall(path, cask: harness.cask)) }
    }

    // MCP servers. Only the address or program is shown: arguments and env can hold tokens.
    func describe(_ server: Any?) -> String {
        guard let server = server as? [String: Any] else { return "" }
        if let url = ["url", "httpUrl", "serverUrl"].compactMap({ server[$0] as? String }).first, let host = URL(string: url)?.host { return "Remote: \(host)" }
        let program = server["command"] as? String ?? (server["command"] as? [String])?.first
        return program.map { "Runs \(($0 as NSString).lastPathComponent)" } ?? ""
    }
    /// Everything that can hold a token is secret.
    func facts(_ server: Any?) -> [Fact] {
        guard let server = server as? [String: Any] else { return [] }
        let command = server["command"] as? [String] ?? [server["command"] as? String].compactMap { $0 } + (server["args"] as? [String] ?? [])
        var facts: [Fact] = []
        if let url = ["url", "httpUrl", "serverUrl"].compactMap({ server[$0] as? String }).first { facts.append(Fact(label: "Address", value: url, secret: true)) }
        if let program = command.first { facts.append(Fact(label: "Program", value: program)) }
        if command.count > 1 { facts.append(Fact(label: "Arguments", value: command.dropFirst().joined(separator: " "), secret: true)) }
        for (key, label) in [("env", "Variable"), ("environment", "Variable"), ("headers", "Header"), ("http_headers", "Header")] {
            for (name, value) in (server[key] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) { facts.append(Fact(label: "\(label) \(name)", value: "\(value)", secret: true)) }
        }
        return facts
    }
    let mcpRemoval = "Removes it from the config. The file is backed up first. Open sessions keep it until restarted."
    let claudeConfig = "\(home)/.claude.json", claudeJSON = json("\(home)/.claude.json") ?? [:]
    func addClaude(_ servers: Any?, scope: String, cwd: String, owner: String) {
        for (name, server) in servers as? [String: Any] ?? [:] {
            let exists = isDirectory(cwd)
            var install = Install(owner: owner, path: claudeConfig, note: exists ? nil : "Its project folder is gone, so it is never used", removal: mcpRemoval, facts: facts(server), server: readServer(server))
            if let claude {
                install.remove = {
                    guard backup(claudeConfig) else { return "Could not back up \(claudeConfig), nothing changed" }
                    // Claude finds the entry by folder, so a missing one is recreated empty for a moment.
                    var made: [String] = [], folder = cwd
                    while !isDirectory(folder) { made.append(folder); folder = (folder as NSString).deletingLastPathComponent }
                    if !made.isEmpty, (try? files.createDirectory(atPath: cwd, withIntermediateDirectories: true)) == nil { return "Could not reach \(cwd)" }
                    defer { made.forEach { rmdir($0) } }
                    return change([claude, "mcp", "remove", "-s", scope, name], cwd: cwd)
                }
                if scope == "user", let entry = server as? [String: Any], let remove = install.remove {
                    nonisolated(unsafe) let entry = entry
                    install.toggle = { _ in Parked.turnOff(name, in: "Claude servers", entry) { remove() } }
                }
            }
            add(.mcp, name, describe(server), install)
        }
    }
    addClaude(claudeJSON["mcpServers"], scope: "user", cwd: home, owner: "Claude")
    if let claude {
        for (name, server) in Parked.all("Claude servers") {
            var install = Install(owner: "Claude", path: Parked.file, removal: "Forgets its settings.", enabled: false, facts: facts(server), server: readServer(server))
            install.toggle = { _ in
                Parked.turnOn(name, in: "Claude servers") { entry in
                    guard let data = try? JSONSerialization.data(withJSONObject: entry) else { return "Could not read its settings" }
                    return change([claude, "mcp", "add-json", "-s", "user", name, String(decoding: data, as: UTF8.self)], timeout: 60)
                }
            }
            install.remove = { Parked.set(name, in: "Claude servers", to: nil) }
            add(.mcp, name, describe(server), install)
        }
    }
    for (project, value) in claudeJSON["projects"] as? [String: Any] ?? [:] {
        addClaude((value as? [String: Any])?["mcpServers"], scope: "local", cwd: project, owner: "Claude in \((project as NSString).lastPathComponent)")
    }
    for (owner, folder, file, key) in jsonApps {
        let path = "\(home)/\(folder)/\(file)"
        for (name, server) in json(path)?[key] as? [String: Any] ?? [:] {
            var install = Install(owner: owner, path: path, removal: mcpRemoval, facts: facts(server), server: readServer(server), remove: { removeFromJSON(name, key: key, file: path) })
            if let entry = server as? [String: Any] {
                nonisolated(unsafe) let entry = entry
                install.toggle = { _ in Parked.turnOff(name, in: "\(owner) servers", entry) { removeFromJSON(name, key: key, file: path) } }
            }
            add(.mcp, name, describe(server), install)
        }
        for (name, server) in Parked.all("\(owner) servers") {
            add(.mcp, name, describe(server), Install(owner: owner, path: Parked.file, removal: "Forgets its settings.", enabled: false, facts: facts(server), server: readServer(server), remove: { Parked.set(name, in: "\(owner) servers", to: nil) },
                                                      toggle: { _ in Parked.turnOn(name, in: "\(owner) servers") { addToJSON(name, $0, key: key, file: path) } }))
        }
    }
    var codexPlugins: [[String: Any]] = []
    if let codex, let root = try? JSONSerialization.jsonObject(with: ask("Codex", [codex, "plugin", "list", "--json"])) as? [String: Any] {
        codexPlugins = root["installed"] as? [[String: Any]] ?? []
    }
    let pluginTurnOff = "It is built in, so it gets turned off instead. You can turn it on again under Plugins."
    func codexPlugin(providing server: String) -> String? {
        codexPlugins.first { plugin in
            guard let path = (plugin["source"] as? [String: Any])?["path"] as? String, let config = json("\(path)/.mcp.json") else { return false }
            return (config["mcpServers"] as? [String: Any] ?? config)[server] != nil
        }?["pluginId"] as? String
    }
    if let codex, let list = try? JSONSerialization.jsonObject(with: ask("Codex", [codex, "mcp", "list", "--json"])) as? [[String: Any]] {
        for server in list {
            guard let name = server["name"] as? String else { continue }
            var about = describe(server["transport"])
            let own = codexText.contains("[mcp_servers.\(name)]") || codexText.contains("[mcp_servers.\"\(name)\"]")
            var install = Install(owner: "Codex", path: codexConfig, removal: mcpRemoval, enabled: server["enabled"] as? Bool ?? true, facts: facts(server["transport"]), server: readServer(server["transport"]))
            if own {
                install.remove = {
                    guard backup(codexConfig) else { return "Could not back up \(codexConfig), nothing changed" }
                    return change([codex, "mcp", "remove", name])
                }
                let section = codexText.contains("[mcp_servers.\"\(name)\"]") ? "mcp_servers.\"\(name)\"" : "mcp_servers.\(name)"
                install.toggle = { on in editCodex(codex) { settingEnabled(on, section: section, in: $0) } }
            } else if let plugin = codexPlugin(providing: name) {
                about += ", part of the Codex plugin \(plugin.components(separatedBy: "@")[0])"
                if install.enabled {
                    install.removal = "Turns off the whole plugin \(plugin) that it belongs to. You can turn it on again under Plugins."
                    install.remove = { editCodex(codex) { settingEnabled(false, section: "plugins.\"\(plugin)\"", in: $0) } }
                }
            }
            add(.mcp, name, about, install)
        }
    }

    // Skills and agents
    let claudeSettings = "\(home)/.claude/settings.json", overrides = json(claudeSettings)?["skillOverrides"] as? [String: Any] ?? [:]
    let codexOff = codexSkillsOff(codexText)
    for (owner, folder) in skillFolders {
    for (suffix, isOn) in [("", true), ("-off", false)] {
        let skills = "\(home)/\(folder)/skills\(suffix)", agents = "\(home)/\(folder)/agents\(suffix)"
        for name in names(skills) where isDirectory("\(skills)/\(name)") {
            let path = "\(skills)/\(name)", isEmpty = names(path).isEmpty
            let works = files.fileExists(atPath: "\(path)/SKILL.md")
            // Some keep a set of skills in one folder.
            let inner = works || isEmpty ? 0 : search([path], for: ["SKILL.md"], skip: [], depth: 4).count
            var install = Install(owner: owner, path: path, note: isEmpty ? "Empty folder, does nothing" : works || inner > 0 ? nil : "Has no SKILL.md, so it does not load",
                                  enabled: isOn, isEmpty: isEmpty, contents: isEmpty ? nil : path, remove: { trash(path) })
            // Claude Code has its own switch for skills.
            if owner == "Claude", isOn {
                install.enabled = overrides[name] as? String != "off"
                install.toggle = { on in
                    if !files.fileExists(atPath: claudeSettings) { files.createFile(atPath: claudeSettings, contents: Data("{}\n".utf8)) }
                    return editJSON(claudeSettings) { root in
                        var list = root["skillOverrides"] as? [String: Any] ?? [:]
                        list[name] = on ? nil : "off"
                        root["skillOverrides"] = list
                        return nil
                    }
                }
            } else if let codex, owner == "Codex", codexOff.contains("\(path)/SKILL.md") {
                install.enabled = false
                install.toggle = { _ in editCodex(codex) { codexSkillOn("\(path)/SKILL.md", in: $0) } }
            } else if works { install.toggle = { moveAside(path, on: $0) } }
            add(.skill, name, inner > 0 ? "A folder with \(inner) skills" : summary("\(path)/SKILL.md"), install)
        }
        for file in names(agents) where file.hasSuffix(owner == "Codex" ? ".toml" : ".md") {
            let path = "\(agents)/\(file)", name = (file as NSString).deletingPathExtension
            var install = Install(owner: owner, path: path, enabled: isOn, contents: path, remove: { trash(path) }, toggle: { moveAside(path, on: $0) })
            var about = summary(path)
            // Codex lists agents in config.toml too; trashing only the file would leave a broken entry.
            if let codex, owner == "Codex", let entry = codexText.range(of: "[agents.\(name)]\n") {
                about = codexText[entry.upperBound...].prefix { $0 != "\n" }.split(separator: "\"").dropFirst().first.map(String.init) ?? about
                install.toggle = nil
                install.removal = "Takes it out of Codex's config (backed up first) and moves its files to the Trash."
                install.remove = {
                    if let error = editCodex(codex, { removingSection("agents.\(name)", from: $0) }) { return error }
                    let notes = "\(agents)/\(name).md"
                    return trash(path) ?? (files.fileExists(atPath: notes) ? trash(notes) : nil)
                }
            }
            add(.agent, name, about, install)
        }
    }
    }

    scanHooks { add($0, $1, $2, $3) }

    // Plugins, named plugin@marketplace
    func pluginFacts(_ plugin: [String: Any]) -> [Fact] {
        (plugin["version"] as? String).flatMap { $0 == "unknown" ? nil : [Fact(label: "Version", value: $0)] } ?? []
    }
    func from(_ id: String) -> String { "From \(id.components(separatedBy: "@").last ?? "")" }
    if let claude, let list = try? JSONSerialization.jsonObject(with: ask("Claude", [claude, "plugin", "list", "--json"])) as? [[String: Any]] {
        for plugin in list {
            guard let id = plugin["id"] as? String else { continue }
            let scope = plugin["scope"] as? String
            let source = id.hasSuffix("@builtin") ? "Built into Claude Code" : scope == "synced" ? "Synced from your claude.ai account" : nil
            var install = Install(owner: "Claude", path: plugin["installPath"] as? String, enabled: plugin["enabled"] as? Bool ?? true,
                                  contents: plugin["installPath"] as? String, facts: pluginFacts(plugin))
            if scope == "user" || scope == "synced" {
                install.toggle = { change([claude, "plugin", $0 ? "enable" : "disable", id]) }
            }
            if scope == "user", source == nil { 
                install.removal = "Uninstalls it. To get it back you install it again."
                install.remove = { change([claude, "plugin", "uninstall", "--yes", id]) }
            } else if install.enabled, let toggle = install.toggle {
                install.removal = scope == "synced" ? "It comes from your claude.ai account, so it gets turned off here. To delete it fully, remove it on claude.ai." : pluginTurnOff
                install.remove = { toggle(false) }
            }
            add(.plugin, id, source ?? from(id), install)
        }
    }
    if let codex {
        for plugin in codexPlugins {
            guard let id = plugin["pluginId"] as? String else { continue }
            let bundled = id.hasSuffix("@openai-bundled")
            let parts = id.components(separatedBy: "@"), cached = "\(home)/.codex/plugins/cache/\(parts.last ?? "")/\(parts[0])/\(plugin["version"] as? String ?? "")"
            let path = [cached, (plugin["source"] as? [String: Any])?["path"] as? String ?? ""].first { $0.hasPrefix("/") && isDirectory($0) }
            var install = Install(owner: "Codex", path: path, enabled: plugin["enabled"] as? Bool ?? true, contents: path, facts: pluginFacts(plugin))
            let toggle: @Sendable (Bool) -> String? = { on in editCodex(codex) { settingEnabled(on, section: "plugins.\"\(id)\"", in: $0) } }
            install.toggle = toggle
            if !bundled {
                install.removal = "Uninstalls it. To get it back you install it again."
                install.remove = { change([codex, "plugin", "remove", id]) }
            } else if install.enabled {
                install.removal = pluginTurnOff
                install.remove = { toggle(false) }
            }
            add(.plugin, id, bundled ? "Built into Codex" : from(id), install)
        }
    }
    // Plugins bring their own hooks. Those stop with the plugin.
    for plugin in found.values where plugin.kind == .plugin {
        for install in plugin.installs where install.enabled {
            let hooks = install.contents.map { readHooks(json("\($0)/hooks/hooks.json")) } ?? []
            let moments = hooks.map(\.when).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            if !hooks.isEmpty {
                add(.hook, plugin.title, "Part of the plugin. " + moments.joined(separator: ". "),
                    Install(owner: install.owner, path: install.contents.map { "\($0)/hooks" }, note: nil, contents: install.contents.map { "\($0)/hooks" },
                            facts: hooks.map { Fact(label: $0.when, value: $0.command) } + [Fact(label: "To stop it", value: "Turn off the plugin \(plugin.title)")]))
            }
        }
    }
    return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}
