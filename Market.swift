import Foundation

/// Something that can be installed.
struct Offer: Identifiable {
    enum Source {
        case folder(String)
        case repo(url: String, path: String?, ref: String?)
        case unreadable(String)
        case server(Server)
        case harness(Harness)
    }

    let kind: Tool.Kind, name: String
    var summary = "", market: String
    var app: String? = nil, version: String? = nil, installs: Int? = nil, website: String? = nil
    /// Used for filtering and sorting. Only some marketplaces have these.
    var category: String?, updated: String?, reviewer: String?
    /// How the store shows it. `store` is empty when the market is the store.
    var display: String?, logo: String?, page: String?, store = "", stars: Int?, rank: Int?
    /// Apps that install it by themselves, and what they call it. `marketRepos` is where they get a marketplace they do not know yet.
    var native: [String: String] = [:], marketRepos: [String: String] = [:]
    /// The plugin is only these skills of its folder.
    var only: [String]?
    /// The GitHub repo its files are in, when they are on this Mac already.
    var localRepo: String?
    /// Lowercase, for searching.
    var text = ""
    let source: Source
    /// What the app's own install command calls it.
    var key: String
    var id: String { "\(kind.rawValue) \(app ?? shelf) \(key)" }
    var shelf: String { store.isEmpty ? market : store }
}

// MARK: Plugins

private func plugins(_ cli: String) -> [[String: Any]] {
    guard let path = commands(cli).first,
          let root = try? JSONSerialization.jsonObject(with: Data(run([path, "plugin", "list", "--available", "--json"], cwd: home).out.utf8)) as? [String: Any]
    else { return [] }
    return root["available"] as? [[String: Any]] ?? []
}

/// Where a plugin's files are, from its marketplace entry.
func pluginSource(_ raw: Any?, marketFolder: String?, repo: String? = nil) -> Offer.Source {
    let local = (raw as? [String: Any]).flatMap { $0["source"] as? String == "local" ? $0["path"] as? String : nil }
    if let repo, let relative = raw as? String ?? local {
        let path = relative.components(separatedBy: "/").filter { !$0.isEmpty && $0 != "." }.joined(separator: "/")
        return .repo(url: "https://github.com/\(repo).git", path: path.isEmpty ? nil : path, ref: nil)
    }
    if let relative = raw as? String {
        guard let marketFolder else { return .unreadable("Its marketplace folder was not found.") }
        let root = realPath(marketFolder), path = realPath("\(root)/\(relative)")
        // A path that does not exist is not resolved, so ".." has to be refused too.
        let isInside = !relative.components(separatedBy: "/").contains("..") && (path == root || path.hasPrefix(root + "/"))
        return isInside ? .folder(path) : .unreadable("Its path points outside the marketplace.")
    }
    guard let source = raw as? [String: Any] else { return .unreadable("The marketplace does not say where its files are.") }
    let ref = source["sha"] as? String ?? source["ref"] as? String
    if let url = source["url"] as? String { return .repo(url: url, path: source["path"] as? String, ref: ref) }
    if let repo = source["repo"] as? String { return .repo(url: "https://github.com/\(repo).git", path: source["path"] as? String, ref: ref) }
    if source["source"] as? String == "local", let path = source["path"] as? String { return .folder(path) }
    if source["source"] as? String == "remote" { return .unreadable("OpenAI only sends its files when you install it.") }
    return .unreadable("It installs by running a command, so its files cannot be read first.")
}

func scanPlugins() -> [Offer] {
    let folder = "\(home)/.claude/plugins"
    let known = json("\(folder)/known_marketplaces.json") ?? [:]
    // Claude Code keeps these for its own plugin browser. Without them there is just less to filter by.
    let catalog = (json("\(folder)/plugin-catalog-cache.json")?["catalog"] as? [String: Any])?["plugins"] as? [String: [String: Any]] ?? [:]
    let directory = json("\(folder)/plugin-directory-cache-v2.json"), entryNames = directory?["entryNames"] as? [String: String] ?? [:]
    var listings: [String: [String: Any]] = [:]
    for listing in directory?["listings"] as? [[String: Any]] ?? [] {
        if let name = (listing["id"] as? String).flatMap({ entryNames[$0] }) { listings[name] = listing }
    }
    var categories: [String: String] = [:]
    for (market, place) in known {
        guard let root = (place as? [String: Any])?["installLocation"] as? String else { continue }
        for plugin in json("\(root)/.claude-plugin/marketplace.json")?["plugins"] as? [[String: Any]] ?? [] {
            if let name = plugin["name"] as? String { categories["\(name)@\(market)"] = plugin["category"] as? String }
        }
    }
    return [("Claude", "claude"), ("Codex", "codex")].flatMap { app, cli in
        plugins(cli).compactMap { plugin in
            guard let id = plugin["pluginId"] as? String, let name = plugin["name"] as? String, let market = plugin["marketplaceName"] as? String else { return nil }
            let folder = (known[market] as? [String: Any])?["installLocation"] as? String
            let listing = market == "anthropic-plugin-directory" ? listings[name] : nil
            let review = (listing?["checks"] as? [String: Any])?["review"] as? [String: Any]
            var offer = Offer(kind: .plugin, name: name, market: market, app: app, source: pluginSource(plugin["source"], marketFolder: folder), key: id)
            offer.summary = plugin["description"] as? String ?? ""
            offer.version = plugin["version"] as? String
            if case .folder = offer.source { offer.localRepo = ((known[market] as? [String: Any])?["source"] as? [String: Any])?["repo"] as? String }
            offer.installs = plugin["installCount"] as? Int ?? catalog[id]?["unique_installs"] as? Int
            offer.category = categories[id]?.replacingOccurrences(of: "-", with: " ").capitalized
            offer.updated = listing?["updated_time"] as? String ?? catalog[id]?["last_updated"] as? String
            offer.reviewer = review?["state"] as? String == "done" ? ((review?["by"] as? [String: Any])?["type"] as? String)?.capitalized : nil
            return offer
        }
    }
}

enum Sorting: String, CaseIterable { case popular = "Most Popular", updated = "Recently Updated", name = "Name" }

/// What the user picked in the filter menu.
struct Filter: Equatable {
    var category: String?, reviewedOnly = false, hideInstalled = false, online: Bool?
    var isOn: Bool { category != nil || reviewedOnly || hideInstalled || online != nil }

    func allows(_ offer: Offer, isInstalled: (Offer) -> Bool) -> Bool {
        if let category, offer.category != category { return false }
        if reviewedOnly, offer.reviewer == nil { return false }
        if let online, case .server(let server) = offer.source, (server.url != nil) != online { return false }
        return !(hideInstalled && isInstalled(offer))
    }
}

/// Offers that lack what is sorted by go last, by name.
func sorted(_ offers: [Offer], by sorting: Sorting) -> [Offer] {
    func byName(_ a: Offer, _ b: Offer) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
    return offers.sorted { a, b in
        switch sorting {
        // Each store's own order first. Only some have one.
        case .popular: a.rank != b.rank ? (a.rank ?? .max) < (b.rank ?? .max) : a.installs == b.installs ? byName(a, b) : (a.installs ?? -1) > (b.installs ?? -1)
        // The first ten letters are the day, which reads the same in every time zone format.
        case .updated: a.updated?.prefix(10) == b.updated?.prefix(10) ? (a.rank ?? .max, a.name) < (b.rank ?? .max, b.name) : (a.updated?.prefix(10) ?? "") > (b.updated?.prefix(10) ?? "")
        case .name: byName(a, b)
        }
    }
}

func marketplace(_ action: String, _ app: String, _ name: String? = nil) -> String? {
    guard let cli = commands(app.lowercased()).first else { return "\(app) was not found" }
    if let name, name.isEmpty || name.hasPrefix("-") { return "Enter a GitHub repo such as owner/repo, or a link." }
    return change([cli, "plugin", "marketplace", app == "Codex" && action == "update" ? "upgrade" : action] + (name.map { [$0] } ?? []), timeout: 180)
}

// MARK: Downloads for reading

private let cache = "\(home)/Library/Caches/Shed"

/// Fetches files to read them. Nothing in them is run, and links are written as plain text so they cannot point elsewhere.
func fetch(_ url: String, path: String?, ref: String?, into root: String = cache, fresh: Bool = false) -> (folder: String?, error: String?) {
    guard url.wholeMatch(of: #/https:\/\/[A-Za-z0-9.\-]+\/[A-Za-z0-9._~\/\-]+/#) != nil, ref?.hasPrefix("-") != true, path?.hasPrefix("-") != true,
          path?.components(separatedBy: "/").contains("..") != true else { return (nil, "Shed only reads plugins from normal https links.") }
    let key = "\(url)-\(path ?? "")-\(ref ?? "")".replacing(#/[^A-Za-z0-9]+/#, with: "-"), folder = "\(root)/\(key)"
    let result = path.map { "\(folder)/\($0)" } ?? folder
    // Only an exact commit can never change.
    let pinned = ref?.wholeMatch(of: #/[0-9a-f]{40}/#) != nil
    if files.fileExists(atPath: "\(folder)/.git/shed-done"), pinned || !fresh { return (result, nil) }
    try? files.removeItem(atPath: folder)
    try? files.createDirectory(atPath: folder, withIntermediateDirectories: true)
    var steps = [["init", "-q", "--template="], ["config", "core.symlinks", "false"], ["remote", "add", "origin", url]]
    if let path { steps.append(["sparse-checkout", "set", path]) }
    steps += [["fetch", "-q", "--depth", "1", "--filter=blob:none", "origin", ref ?? "HEAD"], ["checkout", "-q", "FETCH_HEAD"]]
    for step in steps {
        let done = run(["/usr/bin/git", "-C", folder] + step, errors: true, timeout: 120)
        if !done.ok { try? files.removeItem(atPath: folder); return (nil, "Could not download it: \(done.out.suffix(200))") }
    }
    guard files.fileExists(atPath: result) else { return (nil, "The folder it names is not in the repo.") }
    files.createFile(atPath: "\(folder)/.git/shed-done", contents: nil)
    return (result, nil)
}

func contents(_ offer: Offer, fresh: Bool = false) -> (folder: String?, error: String?) {
    switch offer.source {
    case .folder(let path): files.fileExists(atPath: path) ? (path, nil) : (nil, "Its files were not found.")
    case .repo(let url, let path, let ref): fetch(url.hasSuffix("/") ? String(url.dropLast()) : url, path: path, ref: ref, fresh: fresh)
    case .unreadable(let reason): (nil, reason)
    case .server, .harness: (nil, nil)
    }
}

// MARK: Skills

let officialSkillRepos = ["anthropics/skills": "Claude", "openai/skills": "ChatGPT", "github/awesome-copilot": "Copilot", "google/skills": "Gemini", "microsoft/skills": "Microsoft",
                          "vercel-labs/agent-skills": "Vercel", "huggingface/skills": "Hugging Face"]
/// Repos the user added, for plugins and skills.
var addedRepos: [String] {
    get { UserDefaults.standard.stringArray(forKey: "skillRepos") ?? [] }
    set { UserDefaults.standard.set(newValue, forKey: "skillRepos") }
}

/// "owner/repo" from that or a GitHub link.
func githubRepo(_ text: String) -> String? {
    text.trimmingCharacters(in: .whitespaces).wholeMatch(of: #/(?:https:\/\/github\.com\/)?([A-Za-z0-9][A-Za-z0-9\-]*\/[A-Za-z0-9._\-]+?)(?:\.git)?\/?/#).map { String($0.1) }
}

func scanSkills(_ repo: String, fresh: Bool) -> (offers: [Offer], error: String?) {
    let (folder, error) = fetch("https://github.com/\(repo)", path: nil, ref: nil, fresh: fresh)
    guard let folder else { return ([], "\(repo): \(error ?? "")") }
    var known = Set<String>()
    // Repos that are also plugin marketplaces have the same skill in two places.
    return (skills(in: folder, repo: repo).filter { known.insert($0.name).inserted }.map { offer in
        var offer = offer
        offer.store = officialSkillRepos[repo] ?? ""
        return offer
    }, nil)
}

func skills(in folder: String, repo: String) -> [Offer] {
    let all = files.enumerator(atPath: folder)?.compactMap { $0 as? String } ?? []
    return all.filter { ($0 as NSString).lastPathComponent == "SKILL.md" && !$0.contains(".system/") }.map { file in
        let relative = (file as NSString).deletingLastPathComponent
        // A repo can also be one skill, with SKILL.md at the top.
        let name = ((relative.isEmpty ? repo : relative) as NSString).lastPathComponent, path = relative.isEmpty ? folder : "\(folder)/\(relative)"
        return Offer(kind: .skill, name: name, summary: summary("\(folder)/\(file)"), market: repo, website: "https://github.com/\(repo)",
                     source: .folder(path), key: "\(repo)/\(relative)")
    }.sorted { $0.name < $1.name }
}

func installSkill(_ name: String, from folder: String, to skills: String) -> String? {
    let target = "\(skills)/\(name)"
    guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { return "The skill has no usable name." }
    guard !files.fileExists(atPath: target) else { return "\(name) is already there. Remove it first." }
    do {
        try files.createDirectory(atPath: skills, withIntermediateDirectories: true)
        try files.copyItem(atPath: folder, toPath: target)
        try? files.removeItem(atPath: "\(target)/.git")
        return nil
    } catch { return error.localizedDescription }
}

// MARK: MCP servers

/// Run by the companies themselves. Each address was checked to answer as an MCP server.
let officialServers: [Offer] = [
    ("github", "Repos, issues, pull requests and Actions on GitHub.", "https://api.githubcopilot.com/mcp/"),
    ("linear", "Find, create and update Linear issues and projects.", "https://mcp.linear.app/mcp"),
    ("sentry", "Errors, traces and performance issues from Sentry.", "https://mcp.sentry.dev/mcp"),
    ("notion", "Search, read and write your Notion pages.", "https://mcp.notion.com/mcp"),
    ("figma", "Read Figma designs and turn them into code.", "https://mcp.figma.com/mcp"),
    ("vercel", "Projects, deployments and logs on Vercel.", "https://mcp.vercel.com"),
    ("atlassian", "Jira issues and Confluence pages.", "https://mcp.atlassian.com/v1/mcp"),
    ("stripe", "Payments, customers and Stripe docs.", "https://mcp.stripe.com"),
    ("supabase", "Databases, logs and docs of your Supabase projects.", "https://mcp.supabase.com/mcp"),
    ("huggingface", "Search models, datasets, Spaces and papers.", "https://huggingface.co/mcp"),
    ("context7", "Up-to-date docs for thousands of libraries.", "https://mcp.context7.com/mcp"),
    ("openai-docs", "Search the OpenAI developer docs.", "https://developers.openai.com/mcp"),
    ("cloudflare-docs", "Search the Cloudflare docs.", "https://docs.mcp.cloudflare.com/mcp"),
    ("microsoft-learn", "Search the Microsoft and Azure docs.", "https://learn.microsoft.com/api/mcp"),
].map { name, about, url in Offer(kind: .mcp, name: name, summary: about, market: "Official", source: .server(.init(url: url)), key: name) } + [
    ("chrome-devtools", "Lets the AI inspect and control Chrome. Made by the Chrome team.", "chrome-devtools-mcp@latest"),
    ("playwright", "Lets the AI click through websites. Made by Microsoft.", "@playwright/mcp@latest"),
].map { name, about, package in Offer(kind: .mcp, name: name, summary: about, market: "Official", source: .server(.init(command: ["npx", "-y", package])), key: name) }

/// The same, as their makers write them. A GitHub account gives the logo where Shed has none.
let officialConnectors = officialServers.map { offer in
    var offer = offer
    let (title, account) = ["github": ("GitHub", nil), "huggingface": ("Hugging Face", nil), "context7": ("Context7", "upstash"), "openai-docs": ("OpenAI Docs", nil), "cloudflare-docs": ("Cloudflare Docs", "cloudflare"),
                            "microsoft-learn": ("Microsoft Learn", "microsoft"), "chrome-devtools": ("Chrome DevTools", "ChromeDevTools"), "playwright": ("Playwright", "microsoft"), "notion": ("Notion", "makenotion"),
                            "stripe": ("Stripe", "stripe"), "supabase": ("Supabase", "supabase")][offer.name] ?? (offer.name.capitalized, nil)
    offer.display = title
    offer.logo = account.map { "https://github.com/\($0).png?size=160" }
    return offer
}

/// Searches the public MCP registry. Anyone can publish there.
func searchServers(_ query: String) -> [Offer]? {
    var url = URLComponents(string: "https://registry.modelcontextprotocol.io/v0/servers")!
    url.queryItems = [URLQueryItem(name: "limit", value: "100"), URLQueryItem(name: "version", value: "latest"), URLQueryItem(name: "search", value: query)]
    guard let data = url.string.flatMap(download), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return (root["servers"] as? [[String: Any]] ?? []).compactMap { ($0["server"] as? [String: Any]).flatMap(registryOffer) }
}

func registryOffer(_ entry: [String: Any]) -> Offer? {
    guard let id = entry["name"] as? String else { return nil }
    // "com.sentry/mcp" should become "sentry", not "mcp".
    let parts = id.components(separatedBy: "/"), last = parts.last ?? id
    let generic = ["mcp", "server", "mcp-server"].contains(last.lowercased())
    let name = (generic ? parts[0].components(separatedBy: ".").last ?? last : last).replacing(#/[^A-Za-z0-9_\-]+/#, with: "-")
    func required(_ list: Any?) -> [[String: Any]] { (list as? [[String: Any]] ?? []).filter { $0["isRequired"] as? Bool == true } }
    var source = Offer.Source.unreadable("It needs a manual setup. See its website.")
    let remote = (entry["remotes"] as? [[String: Any]])?.first { $0["type"] as? String == "streamable-http" && required($0["headers"]).isEmpty }
    if let url = remote?["url"] as? String, url.hasPrefix("https://"), !url.contains("{") {
        source = .server(.init(url: url))
    } else {
        for package in entry["packages"] as? [[String: Any]] ?? [] {
            guard let type = package["registryType"] as? String, type == "npm" || type == "pypi", (package["packageArguments"] as? [Any] ?? []).isEmpty,
                  (package["runtimeArguments"] as? [Any] ?? []).isEmpty, (package["transport"] as? [String: Any])?["type"] as? String == "stdio",
                  let package = (package["identifier"] as? String).map({ id in (id, package["version"] as? String, package["environmentVariables"]) }),
                  package.0.wholeMatch(of: #/(@[A-Za-z0-9._\-]+\/)?[A-Za-z0-9_][A-Za-z0-9._\-]*/#) != nil,
                  package.1?.wholeMatch(of: #/[A-Za-z0-9.+\-]+/#) != nil || package.1 == nil else { continue }
            let full = package.0 + (package.1.map { "@\($0)" } ?? "")
            source = .server(.init(command: type == "npm" ? ["npx", "-y", full] : ["uvx", full], keys: required(package.2).compactMap { key in
                (key["name"] as? String).flatMap { $0.wholeMatch(of: #/[A-Za-z_][A-Za-z0-9_]*/#) == nil ? nil : ($0, key["description"] as? String ?? "") }
            }))
            break
        }
    }
    return Offer(kind: .mcp, name: name, summary: entry["description"] as? String ?? "", market: "MCP registry", version: entry["version"] as? String,
                 website: (entry["websiteUrl"] as? String) ?? ((entry["repository"] as? [String: Any])?["url"] as? String), source: source, key: id)
}

extension Offer {
    /// `app` is where it goes, or for a harness which part of it.
    func install(in app: String, folder: String?, keys: [String: String]) -> String? {
        switch source {
        case .harness(let harness): return harness.parts[app].map { $0.install() } ?? "There is nothing to install."
        case .server(var server):
            server.env = keys
            return addServer(name, server, to: app)
        default: break
        }
        if kind == .skill { return folder.map { addSkill(name, from: $0, to: app) } ?? "Its files are missing." }
        // An app can be here without its command, like Claude's folder without Claude Code. It still takes the parts.
        let whole = native[app] ?? (self.app == app ? key : nil)
        guard let key = whole, folder == nil || commands(app.lowercased()).first != nil else { return folder.map { PluginParts($0, only: only).install(in: app) } ?? "Its files are missing." }
        guard let cli = commands(app.lowercased()).first else { return "\(app) was not found" }
        // Gemini takes the repo itself. The question it would ask is what Shed's safety check and button are for.
        if app == "Gemini" { return change([cli, "extensions", "install", key, "--consent", "--skip-settings"], timeout: 300) }
        if let repo = marketRepos[app], let market = key.components(separatedBy: "@").last, !run([cli, "plugin", "marketplace", "list"], cwd: home, timeout: 60).out.contains(market),
           let error = marketplace("add", app, repo) { return error }
        return change([cli, "plugin"] + (app == "Claude" ? ["install", "-s", "user", key] : app == "Copilot" ? ["install", key] : ["add", key]), timeout: 300)
    }
}
