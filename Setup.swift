import Foundation

// Your setup in one file, to take to another Mac. Keys never go in.

struct Setup: Codable {
    struct Server: Codable { var name: String, url: String?, command: [String], env: [String], headers: [String], apps: [String] }
    struct Skill: Codable { var name: String, apps: [String] }
    struct Agent: Codable { var name: String, about: String, file: String, apps: [String] }
    struct Plugin: Codable { var id: String, app: String, repo: String? }
    struct App: Codable { var name: String, parts: [String] }
    var version = 1
    var apps: [App] = [], servers: [Server] = [], skills: [Skill] = [], agents: [Agent] = [], plugins: [Plugin] = []
    /// What had to stay behind, and why.
    var left: [String] = []

    var text: String {
        [(apps.count, "app"), (plugins.count, "plugin"), (skills.count, "skill"), (agents.count, "agent"), (servers.count, "connector")].filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.formatted(.list(type: .and))
    }
}

/// Whether a server has a key in its address or arguments, where it cannot be left out.
func holdsKey(_ server: Server) -> Bool {
    if let url = server.url, let parts = URLComponents(string: url), parts.query != nil || parts.user != nil || parts.password != nil { return true }
    let words = server.command + [server.url].compactMap { $0 }
    return words.contains { word in
        word.firstMatch(of: #/(?i)(key|token|secret|passw|auth|bearer|credential)/#) != nil && !word.hasPrefix("@") && !word.hasPrefix("/")
            || word.firstMatch(of: #/:\/\/[^\/\s]*@/#) != nil
            || word.firstMatch(of: #/(sk-|ghp_|gho_|github_pat_|xox[abp]-|AKIA|glpat-|eyJ)/#) != nil
            || word.wholeMatch(of: #/(?=.*[0-9])(?=.*[A-Za-z])[A-Za-z0-9+=_\-]{24,}/#) != nil
    }
}

func marketRepos() -> [String: String] {
    var repos: [String: String] = [:]
    for (name, place) in json("\(home)/.claude/plugins/known_marketplaces.json") ?? [:] {
        let source = (place as? [String: Any])?["source"] as? [String: Any]
        repos["Claude \(name)"] = (source?["repo"] ?? source?["url"]).flatMap { $0 as? String }.flatMap(githubRepo)
    }
    if let codex = commands("codex").first, let list = try? JSONSerialization.jsonObject(with: Data(run([codex, "plugin", "marketplace", "list", "--json"], cwd: home, timeout: 30).out.utf8)) as? [String: Any] {
        for market in list["marketplaces"] as? [[String: Any]] ?? [] {
            if let name = market["name"] as? String, let source = (market["marketplaceSource"] as? [String: Any])?["source"] as? String { repos["Codex \(name)"] = githubRepo(source) }
        }
    }
    return repos
}

func exportSetup(_ tools: [Tool], to file: String) -> (setup: Setup, error: String?) {
    var setup = Setup()
    let work = "\(NSTemporaryDirectory())shed-export-\(UUID().uuidString)", repos = marketRepos()
    defer { try? files.removeItem(atPath: work) }
    do {
        for folder in ["skills", "agents"] { try files.createDirectory(atPath: "\(work)/\(folder)", withIntermediateDirectories: true) }
        for tool in tools {
            let on = tool.installs.filter(\.enabled), owners = Array(Set(on.map(\.owner))).sorted()
            guard !on.isEmpty else { continue }
            switch tool.kind {
            case .harness: setup.apps.append(.init(name: tool.name, parts: Array(Set(on.map { $0.owner == "App" ? "Mac app" : "Command" })).sorted()))
            case .mcp:
                // Servers of one project stay with that project.
                let apps = owners.filter { !$0.hasPrefix("Claude in ") }
                guard !apps.isEmpty, !tool.summary.contains("part of the Codex plugin") else { continue }
                guard let server = on.compactMap(\.server).first else { setup.left.append("\(tool.name): its settings only work on this Mac"); continue }
                guard !holdsKey(server) else { setup.left.append("\(tool.name): it may have a key in its address or arguments"); continue }
                guard !server.command.contains(where: { $0.hasPrefix(home) }) else { setup.left.append("\(tool.name): it runs a program in your home folder"); continue }
                setup.servers.append(.init(name: tool.name, url: server.url, command: server.command, env: server.env.keys.sorted(), headers: server.headers.keys.sorted(), apps: apps))
            case .skill:
                guard let folder = on.compactMap(\.contents).first, files.fileExists(atPath: "\(folder)/SKILL.md") else { continue }
                let target = "\(work)/skills/\(tool.name)"
                try files.copyItem(atPath: realPath(folder), toPath: target)
                for case let name as String in files.enumerator(atPath: target) ?? .init() {
                    let path = "\(target)/\(name)", last = (name as NSString).lastPathComponent
                    let isLink = (try? files.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeSymbolicLink
                    if isLink || last.hasPrefix(".env") || [".git", "node_modules", ".DS_Store"].contains(last) { try? files.removeItem(atPath: path) }
                }
                setup.skills.append(.init(name: tool.name, apps: owners))
            case .agent:
                guard let source = on.compactMap(\.contents).first else { continue }
                let name = (source as NSString).lastPathComponent
                if files.fileExists(atPath: "\(work)/agents/\(name)") { continue }
                try files.copyItem(atPath: realPath(source), toPath: "\(work)/agents/\(name)")
                setup.agents.append(.init(name: tool.name, about: tool.summary, file: name, apps: owners))
            case .plugin:
                for install in on where install.remove != nil && !tool.summary.hasPrefix("Built into") && !tool.summary.hasPrefix("Synced") {
                    let repo = repos["\(install.owner) \(tool.name.components(separatedBy: "@").last ?? "")"]
                    setup.plugins.append(.init(id: tool.name, app: install.owner, repo: repo))
                }
            case .hook: if on.contains(where: { $0.remove != nil }) { setup.left.append("Hook \(tool.name): hooks run commands by themselves, so set them up yourself") }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(setup).write(to: URL(fileURLWithPath: "\(work)/setup.json"))
        let draft = "\(work).zip"
        defer { try? files.removeItem(atPath: draft) }
        if let error = change(["/usr/bin/ditto", "-c", "-k", "--norsrc", work, draft], timeout: 300) { return (setup, error) }
        if files.fileExists(atPath: file) { try files.removeItem(atPath: file) }
        try files.moveItem(atPath: draft, toPath: file)
        return (setup, nil)
    } catch { return (setup, error.localizedDescription) }
}

/// One thing from a setup file that is not on this Mac yet.
struct Import: Identifiable {
    let kind: Tool.Kind, name: String, apps: [String]
    /// Values the user has to fill in.
    var needs: [String] = []
    var report: SafetyReport?
    let add: @Sendable (String, [String: String]) -> String?
    var id: String { "\(kind.rawValue) \(name) \(apps.joined())" }
    /// Apps are big and anything with a red flag needs a decision, so neither is picked at first.
    var isPicked: Bool { kind != .harness && (report?.count(.danger) ?? 0) == 0 }

    func jobs(_ keys: [String: String]) -> [Job] {
        apps.map { app in Job(lane: kind == .harness ? harnesses.first { $0.name == name }?.parts[app]?.lane ?? app : app) { add(app, keys).map { "\(name) in \(app): \($0)" } } }
    }

    func install(_ keys: [String: String]) -> String? {
        let errors = apps.compactMap { app in add(app, keys).map { "\(name) in \(app): \($0)" } }
        return errors.isEmpty ? nil : errors.joined(separator: "\n")
    }
}

/// Unpacks a setup file and says what it would add. Nothing is installed yet.
func readSetup(_ file: String, tools: [Tool]) -> (items: [Import], error: String?) {
    let root = "\(home)/Library/Caches/Shed/import"
    try? files.removeItem(atPath: root)
    try? files.createDirectory(atPath: root, withIntermediateDirectories: true)
    guard change(["/usr/bin/ditto", "-x", "-k", file, root], timeout: 300) == nil, let data = files.contents(atPath: "\(root)/setup.json"), let setup = try? JSONDecoder().decode(Setup.self, from: data) else {
        return ([], "This is not a setup file from Shed.")
    }
    for case let name as String in files.enumerator(atPath: root) ?? .init() where (try? files.attributesOfItem(atPath: "\(root)/\(name)"))?[.type] as? FileAttributeType == .typeSymbolicLink {
        return ([], "The file has links to other places in it, so Shed does not open it.")
    }
    func isPlain(_ name: String) -> Bool { !name.isEmpty && !name.hasPrefix(".") && !name.hasPrefix("-") && !name.contains("/") }
    func missing(_ kind: Tool.Kind, _ name: String, _ apps: [String]) -> [String] {
        let owners = Set(tools.first { $0.kind == kind && $0.name == name }?.installs.map(\.owner) ?? [])
        return apps.filter { !owners.contains($0) }
    }
    var items: [Import] = []
    for app in setup.apps {
        guard let harness = harnesses.first(where: { $0.name == app.name }), !tools.contains(where: { $0.kind == .harness && $0.name == app.name }) else { continue }
        let parts = app.parts.filter { harness.parts[$0] != nil }
        if !parts.isEmpty { items.append(Import(kind: .harness, name: app.name, apps: parts) { part, _ in harness.parts[part]?.install() }) }
    }
    for plugin in setup.plugins where isPlain(plugin.id) {
        guard commands(plugin.app.lowercased()).first != nil, !missing(.plugin, plugin.id, [plugin.app]).isEmpty, plugin.repo.map({ githubRepo($0) != nil }) ?? true else { continue }
        var offer = Offer(kind: .plugin, name: plugin.id, market: "", source: .unreadable(""), key: plugin.id)
        offer.native = [plugin.app: plugin.id]
        offer.marketRepos = plugin.repo.map { [plugin.app: $0] } ?? [:]
        nonisolated(unsafe) let ready = offer
        items.append(Import(kind: .plugin, name: plugin.id, apps: [plugin.app]) { app, _ in ready.install(in: app, folder: nil, keys: [:]) })
    }
    for skill in setup.skills where isPlain(skill.name) {
        let folder = "\(root)/skills/\(skill.name)", apps = missing(.skill, skill.name, skill.apps).filter(skillApps().contains)
        if !apps.isEmpty, isDirectory(folder) { items.append(Import(kind: .skill, name: skill.name, apps: apps, report: inspect(folder)) { app, _ in addSkill(skill.name, from: folder, to: app) }) }
    }
    for agent in setup.agents where isPlain(agent.name) && isPlain(agent.file) {
        let file = "\(root)/agents/\(agent.file)", apps = missing(.agent, agent.name, agent.apps).filter { skillApps().contains($0) && agentApps.contains($0) }
        if !apps.isEmpty, files.fileExists(atPath: file) { items.append(Import(kind: .agent, name: agent.name, apps: apps, report: inspect(file)) { app, _ in addAgent(agent.name, about: agent.about, from: file, to: app) }) }
    }
    for saved in setup.servers where isPlain(saved.name) && (saved.url?.hasPrefix("https://") ?? !saved.command.isEmpty) {
        var server = Server(url: saved.url, command: saved.command)
        let apps = missing(.mcp, saved.name, saved.apps).filter(serverApps(server).contains)
        guard !apps.isEmpty else { continue }
        server.keys = []
        nonisolated(unsafe) let base = server
        items.append(Import(kind: .mcp, name: saved.name, apps: apps, needs: saved.env + saved.headers) { app, keys in
            var server = base
            for name in saved.env { server.env[name] = keys[name] }
            for name in saved.headers { server.headers[name] = keys[name] }
            guard server.env.count == saved.env.count, server.headers.count == saved.headers.count else { return "It needs \((saved.env + saved.headers).formatted(.list(type: .and)))." }
            return addServer(saved.name, server, to: app)
        })
    }
    return (items, nil)
}

// MARK: Self-test

func testSetup(root: String) {
    let skill = "\(root)/export/demo"
    try! files.createDirectory(atPath: skill, withIntermediateDirectories: true)
    for (name, text) in ["SKILL.md": "---\nname: demo\n---\nHi", ".env": "K=1", "a.sh": "ls"] { try! text.write(toFile: "\(skill)/\(name)", atomically: true, encoding: .utf8) }
    try! files.createSymbolicLink(atPath: "\(skill)/link", withDestinationPath: "/etc/passwd")
    func server(_ name: String, _ server: Server) -> Tool { Tool(kind: .mcp, name: name, installs: [Install(owner: "Cursor", server: server)]) }
    let tools = [Tool(kind: .skill, name: "demo", installs: [Install(owner: "Nowhere", contents: skill)]),
                 server("web", Server(url: "https://a.io/mcp", headers: ["X-Key": "hunter2"])), server("run", Server(command: ["npx", "-y", "p"], env: ["TOKEN": "hunter2"])),
                 server("query", Server(url: "https://a.io/mcp?k=hunter2")), server("arg", Server(command: ["npx", "p", "--api-key", "hunter2"])), server("db", Server(command: ["npx", "p", "postgres://u:hunter2@h/d"]))]
    let zip = "\(root)/setup.zip", (setup, error) = exportSetup(tools, to: zip)
    precondition(error == nil, error ?? "")
    precondition(setup.servers.map(\.name) == ["web", "run"] && setup.left.count == 3 && setup.skills.count == 1, "\(setup)")
    _ = change(["/usr/bin/ditto", "-x", "-k", zip, "\(root)/unzipped"])
    let all = run(["/usr/bin/grep", "-rl", "hunter2", "\(root)/unzipped"]).out
    precondition(all.isEmpty && !files.fileExists(atPath: "\(root)/unzipped/skills/demo/.env") && files.fileExists(atPath: "\(root)/unzipped/skills/demo/a.sh"), "a key got out: \(all)")
    precondition((try? files.attributesOfItem(atPath: "\(root)/unzipped/skills/demo/link")) == nil, "a link got out")
    precondition(!holdsKey(Server(command: ["npx", "-y", "@playwright/mcp@latest"])) && !holdsKey(Server(url: "https://mcp.linear.app/mcp")) && holdsKey(Server(command: ["x", "sk-abc"])))
    precondition(readSetup("\(root)/export/demo/a.sh", tools: []).error != nil)
    let read = readSetup(zip, tools: tools)
    precondition(read.error == nil && read.items.allSatisfy { $0.kind == .mcp ? $0.needs.count == 1 : true })
    print("ok  setup file, no keys inside")
}
