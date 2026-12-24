import Foundation

// One look at everything that is installed: updates, red flags and leftovers.

struct Update: Identifiable {
    let name: String, icon: String, from: String, to: String
    /// The command it runs. nil when only the app itself can do it.
    var command: String?, run: (@Sendable () -> String?)?
    var path: String?
    /// Updates that use the same package manager or app take turns.
    var lane = "Claude"
    /// The Mac app to open, when only it can update itself. A command's path is not one.
    var app: String? { run == nil && path?.hasSuffix(".app") == true ? path : nil }
    var id: String { "\(name) \(command ?? path ?? "")" }
}

func findUpdates(_ tools: [Tool]) -> [Update] {
    let apps = tools.filter { $0.kind == .harness }.flatMap { tool in tool.installs.map { (tool, $0) } }
    let found = parallel(apps) { tool, install -> Update? in
        guard let version = install.version?(), version.hasUpdate == true, let from = version.installed, let to = version.latest else { return nil }
        return Update(name: tool.name, icon: tool.iconName, from: from, to: to, command: install.updateCommand, run: install.update, path: install.path, lane: install.lane)
    }
    return found.compactMap { $0 } + pluginUpdates(tools)
}

/// Claude Code keeps a copy of each marketplace, which says what the newest version is.
private func pluginUpdates(_ tools: [Tool]) -> [Update] {
    guard let claude = commands("claude").first else { return [] }
    let known = json("\(home)/.claude/plugins/known_marketplaces.json") ?? [:]
    var newest: [String: String] = [:]
    for (market, place) in known {
        guard let root = (place as? [String: Any])?["installLocation"] as? String else { continue }
        for plugin in json("\(root)/.claude-plugin/marketplace.json")?["plugins"] as? [[String: Any]] ?? [] {
            guard let name = plugin["name"] as? String else { continue }
            let own = (plugin["source"] as? String).flatMap { $0.contains("..") ? nil : json("\(root)/\($0)/.claude-plugin/plugin.json")?["version"] as? String }
            newest["\(name)@\(market)"] = own ?? plugin["version"] as? String
        }
    }
    return tools.filter { $0.kind == .plugin }.compactMap { tool in
        guard let install = tool.installs.first(where: { $0.owner == "Claude" && $0.remove != nil && $0.enabled }), let to = newest[tool.name], let from = install.facts.first(where: { $0.label == "Version" })?.value,
              from.firstMatch(of: #/^\d+\.\d+/#) != nil, to.firstMatch(of: #/^\d+\.\d+/#) != nil, isNewer(to, than: from) else { return nil }
        let id = tool.name
        return Update(name: tool.title, icon: tool.iconName, from: from, to: to, command: "claude plugin update \(id)", run: { change([claude, "plugin", "update", id], timeout: 300) })
    }
}

/// A red flag in something installed.
struct Flag: Identifiable {
    let tool: Tool, finding: Finding
    var id: String { "\(tool.id) \(finding.title) \(finding.file) \(finding.text)" }
}

/// Reads the files of everything that is on. Only red flags count, smaller things are on each tool's own page.
func findFlags(_ tools: [Tool]) -> (flags: [Flag], checked: Int) {
    let readable = tools.compactMap { tool in tool.installs.first { $0.enabled && $0.contents != nil }?.contents.map { (tool, $0) } }
    let reports = parallel(readable) { tool, path in inspect(path).findings.filter { $0.level == .danger }.map { Flag(tool: tool, finding: $0) } }
    return (reports.flatMap { $0 }.sorted { $0.tool.title < $1.tool.title }, readable.count)
}

/// Flags the user looked at and found fine. A changed line counts as a new one.
var acceptedFlags: Set<String> {
    get { Set(UserDefaults.standard.stringArray(forKey: "acceptedFlags") ?? []) }
    set { UserDefaults.standard.set(newValue.sorted(), forKey: "acceptedFlags") }
}

/// Left behind and never used: empty skill folders, and servers of projects that are gone.
func leftovers(_ tools: [Tool]) -> [(tool: Tool, install: Install)] {
    tools.flatMap { tool in tool.installs.filter { $0.remove != nil && ($0.isEmpty || $0.note?.contains("never used") == true) }.map { (tool, $0) } }
}
