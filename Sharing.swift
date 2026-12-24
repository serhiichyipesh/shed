import Foundation

// Adding things you already have to another AI app.

// MARK: MCP servers

/// An MCP server: a web address, or a program with its arguments.
struct Server {
    var url: String?, command: [String] = [], env: [String: String] = [:], headers: [String: String] = [:]
    /// Values the user still has to fill in.
    var keys: [(name: String, about: String)] = []
}

/// Reads any app's config entry. nil when copying it would lose something, such as a token kept elsewhere.
func readServer(_ raw: Any?) -> Server? {
    guard let raw = raw as? [String: Any] else { return nil }
    let external = ["bearer_token_env_var", "env_http_headers", "http_headers_helper", "headersHelper", "envFile"]
    guard external.allSatisfy({ raw[$0] == nil || raw[$0] is NSNull }), (raw["env_vars"] as? [Any] ?? []).isEmpty,
          raw["cwd"] == nil || raw["cwd"] is NSNull, raw["type"] as? String != "sse", raw["transport"] as? String != "sse" else { return nil }
    var server = Server()
    server.url = ["url", "httpUrl", "serverUrl"].compactMap { raw[$0] as? String }.first
    server.command = raw["command"] as? [String] ?? [raw["command"] as? String].compactMap { $0 } + (raw["args"] as? [String] ?? [])
    server.env = (raw["env"] ?? raw["environment"]) as? [String: String] ?? [:]
    server.headers = (raw["headers"] ?? raw["http_headers"]) as? [String: String] ?? [:]
    return server.url == nil && server.command.isEmpty ? nil : server
}

/// Apps that keep MCP servers in a JSON file, and the key they are under.
let jsonApps: [(owner: String, folder: String, file: String, key: String)] = [
    ("Claude app", "Library/Application Support/Claude", "claude_desktop_config.json", "mcpServers"),
    ("Cursor", ".cursor", "mcp.json", "mcpServers"), ("Gemini", ".gemini", "settings.json", "mcpServers"),
    ("Antigravity", ".gemini/config", "mcp_config.json", "mcpServers"), ("Windsurf", ".codeium/windsurf", "mcp_config.json", "mcpServers"),
    ("Kimi", ".kimi-code", "mcp.json", "mcpServers"), ("OpenCode", ".config/opencode", "opencode.json", "mcp"),
    ("VS Code", "Library/Application Support/Code/User", "mcp.json", "servers"),
]

/// The entry in the form each app reads.
func entry(_ server: Server, for app: String) -> [String: Any]? {
    var entry: [String: Any] = [:]
    if let url = server.url {
        switch app {
        case "Claude app": return nil // Its config only takes programs.
        case "Gemini": entry = ["httpUrl": url]
        case "Antigravity", "Windsurf": entry = ["serverUrl": url]
        case "OpenCode": entry = ["type": "remote", "url": url, "enabled": true]
        case "VS Code": entry = ["type": "http", "url": url]
        case "Kimi": entry = ["transport": "http", "url": url]
        default: entry = ["url": url]
        }
        if !server.headers.isEmpty { entry["headers"] = server.headers }
    } else if app == "OpenCode" {
        entry = ["type": "local", "command": server.command, "enabled": true]
        if !server.env.isEmpty { entry["environment"] = server.env }
    } else {
        entry = ["command": server.command[0], "args": Array(server.command.dropFirst())]
        if app == "VS Code" { entry["type"] = "stdio" }
        if !server.env.isEmpty { entry["env"] = server.env }
    }
    return entry
}

func addToJSON(_ name: String, _ entry: [String: Any], key: String, file: String, backups: String = backupFolder) -> String? {
    if !files.fileExists(atPath: file) {
        guard files.createFile(atPath: file, contents: Data("{}".utf8), attributes: [.posixPermissions: 0o600]) else { return "Could not create \(file)" }
    }
    return editJSON(file, backups: backups) { root in
        var servers = root[key] as? [String: Any] ?? [:]
        guard servers[name] == nil else { return "It already has a server named \(name)." }
        servers[name] = entry
        root[key] = servers
        return nil
    }
}

/// JSON text is also valid TOML text.
private func quoted(_ value: Any) -> String {
    (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
}

func serverTOML(_ name: String, _ server: Server) -> String {
    let key = name.wholeMatch(of: #/[A-Za-z0-9_\-]+/#) != nil ? name : quoted(name)
    var text = "\n[mcp_servers.\(key)]\n"
    if let url = server.url { text += "url = \(quoted(url))\n" }
    else { text += "command = \(quoted(server.command[0]))\nargs = \(quoted(Array(server.command.dropFirst())))\n" }
    for (table, values) in [("env", server.env), ("http_headers", server.headers)] where !values.isEmpty {
        text += "\n[mcp_servers.\(key).\(table)]\n" + values.sorted { $0.key < $1.key }.map { "\(quoted($0.key)) = \(quoted($0.value))\n" }.joined()
    }
    return text
}

/// Apps on this Mac that can take this server.
func serverApps(_ server: Server) -> [String] {
    ["Claude", "Codex"].filter { commands($0.lowercased()).first != nil }
        + jsonApps.filter { isHere($0.owner, $0.folder) && entry(server, for: $0.owner) != nil }.map(\.owner)
}

func addServer(_ name: String, _ server: Server, to app: String) -> String? {
    if app == "Claude" {
        guard let claude = commands("claude").first else { return "Claude Code was not found" }
        // Values follow the name, because -e and -H take everything after them.
        var args = ["mcp", "add", name, "-s", "user"]
        if let url = server.url { args += ["--transport", "http", url] + server.headers.sorted { $0.key < $1.key }.flatMap { ["-H", "\($0.key): \($0.value)"] } }
        else { args += server.env.sorted { $0.key < $1.key }.flatMap { ["-e", "\($0.key)=\($0.value)"] } + ["--"] + server.command }
        return change([claude] + args, timeout: 60)
    }
    if app == "Codex" {
        guard let codex = commands("codex").first else { return "Codex was not found" }
        let list = run([codex, "mcp", "list", "--json"], cwd: home, timeout: 60)
        guard list.ok, let known = try? JSONSerialization.jsonObject(with: Data(list.out.utf8)) as? [[String: Any]] else { return "Codex could not read its config" }
        guard !known.contains(where: { $0["name"] as? String == name }) else { return "Codex already has a server named \(name)." }
        // A fresh Codex has no config file yet.
        if !files.fileExists(atPath: codexConfig) { files.createFile(atPath: codexConfig, contents: nil, attributes: [.posixPermissions: 0o600]) }
        return editCodex(codex) { $0 + ($0.hasSuffix("\n") ? "" : "\n") + serverTOML(name, server) }
    }
    guard let place = jsonApps.first(where: { $0.owner == app }), let entry = entry(server, for: app) else { return "\(app) cannot use this server" }
    return addToJSON(name, entry, key: place.key, file: "\(home)/\(place.folder)/\(place.file)")
}

// MARK: Skills

let skillFolders = [("Claude", ".claude"), ("Codex", ".codex"), ("Shared", ".agents"), ("Cursor", ".cursor"), ("Gemini", ".gemini"), ("Antigravity", ".gemini/config"), ("OpenCode", ".config/opencode")]

/// Antigravity keeps its things in Gemini CLI's folder, so the folder alone does not mean Gemini CLI is here.
private func isHere(_ app: String, _ folder: String) -> Bool {
    isDirectory("\(home)/\(folder)") && (app != "Gemini" || commands("gemini").first != nil)
}

func skillApps() -> [String] { skillFolders.filter { isHere($0.0, $0.1) }.map(\.0) }

func addSkill(_ name: String, from folder: String, to app: String) -> String? {
    guard let place = skillFolders.first(where: { $0.0 == app })?.1 else { return "\(app) has no skills folder" }
    return installSkill(name, from: realPath(folder), to: "\(home)/\(place)/skills")
}

// MARK: Agents

/// What every app's agent file has in common. Model and tool limits differ too much to carry over.
struct AgentFile {
    var name: String, about: String, prompt: String

    init?(_ file: String, name: String, about: String) {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return nil }
        self.name = name; self.about = about
        if file.hasSuffix(".toml") {
            guard let match = text.firstMatch(of: #/(?s)developer_instructions\s*=\s*(?:'''\n?(.*?)'''|"""\n?(.*?)""")/#), let found = match.1 ?? match.2 else { return nil }
            prompt = String(found)
        } else if text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) {
            prompt = String(text[end.upperBound...])
        } else {
            prompt = text
        }
        prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if prompt.isEmpty { return nil }
    }

    func text(for app: String) -> String {
        if app == "Codex" { return "name = \(quoted(name))\ndescription = \(quoted(about))\ndeveloper_instructions = \(quoted(prompt))\n" }
        // JSON text is valid YAML text too.
        return "---\nname: \(name)\ndescription: \(quoted(about))\n\(app == "OpenCode" ? "mode: subagent\n" : "")---\n\n\(prompt)\n"
    }
}

let agentApps = ["Claude", "Codex", "Cursor", "Gemini", "OpenCode"]

func addAgent(_ name: String, about: String, from file: String, to app: String) -> String? {
    guard let place = skillFolders.first(where: { $0.0 == app })?.1, let agent = AgentFile(file, name: name, about: about) else { return "Could not read \(file)" }
    let folder = "\(home)/\(place)/agents", target = "\(folder)/\(name).\(app == "Codex" ? "toml" : "md")"
    guard !files.fileExists(atPath: target) else { return "\(app) already has an agent named \(name)." }
    do {
        try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try agent.text(for: app).write(toFile: target, atomically: true, encoding: .utf8)
        return nil
    } catch { return error.localizedDescription }
}
