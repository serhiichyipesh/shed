import Foundation

// The catalogs of the big AI apps, read into one list.

// MARK: Reading catalogs

/// A download that is kept for a day, and longer when you are offline.
func cached(_ url: String, fresh: Bool = false) -> Data? {
    let folder = "\(home)/Library/Caches/Shed/lists", file = "\(folder)/\(url.replacing(#/[^A-Za-z0-9]+/#, with: "-"))"
    let day = (try? files.attributesOfItem(atPath: file))?[.modificationDate] as? Date
    if !fresh, let day, day.timeIntervalSinceNow > -86400, let data = files.contents(atPath: file) { return data }
    guard let data = download(url) else { return files.contents(atPath: file) }
    try? files.createDirectory(atPath: folder, withIntermediateDirectories: true)
    try? data.write(to: URL(fileURLWithPath: file), options: .atomic)
    return data
}

/// The data inside a Next.js page. Claude and Cursor publish their stores only this way.
func pageData(_ html: String) -> String {
    html.components(separatedBy: "self.__next_f.push([1,").dropFirst().compactMap { part in
        part.range(of: "])</script>").flatMap { try? JSONSerialization.jsonObject(with: Data(part[..<$0.lowerBound].utf8), options: .fragmentsAllowed) as? String }
    }.joined()
}

/// The list that starts right after `marker`.
func list(after marker: String, in text: String) -> [[String: Any]] {
    guard let start = text.range(of: marker)?.upperBound else { return [] }
    let bytes = Array(text[start...].utf8)
    guard bytes.first == UInt8(ascii: "[") else { return [] }
    var depth = 0, isText = false, isEscaped = false
    for (index, byte) in bytes.enumerated() {
        if isEscaped { isEscaped = false; continue }
        switch byte {
        case UInt8(ascii: "\\"): isEscaped = isText
        case UInt8(ascii: "\""): isText.toggle()
        case UInt8(ascii: "["), UInt8(ascii: "{"): if !isText { depth += 1 }
        case UInt8(ascii: "]"), UInt8(ascii: "}"):
            if !isText { depth -= 1 }
            if depth == 0 { return (try? JSONSerialization.jsonObject(with: Data(bytes[...index]))) as? [[String: Any]] ?? [] }
        default: break
        }
    }
    return []
}

/// "topic-code" and "DEVELOPER_TOOLS" as people write them.
func categoryName(_ raw: String) -> String {
    let words = raw.lowercased().replacing(#/^(department|industry|topic|everyday-life)-/#, with: "").replacing(#/[_\-]+/#, with: " ")
    return ["it security": "IT and security", "hr": "HR", "apis": "APIs", "software saas": "Software", "retail ecommerce": "Retail"][words] ?? words.prefix(1).uppercased() + words.dropFirst()
}

private func bestCategory(_ all: [String]) -> String? {
    (all.first { $0.hasPrefix("department-") } ?? all.first { $0.hasPrefix("industry-") } ?? all.first { $0.hasPrefix("topic-") } ?? all.first { $0 != "other" }).map(categoryName)
}

func githubRepoName(_ url: String) -> String? { url.firstMatch(of: #/^https:\/\/github\.com\/([^\/]+\/[^\/]+?)(?:\.git)?(?:\/|$)/#).map { String($0.1) } }

extension Offer {
    /// The GitHub repo its files are in.
    var repo: String? { if let localRepo { localRepo } else if case .repo(let url, _, _) = source { githubRepoName(url) } else { githubRepoName(website ?? "") } }
    var title: String { display ?? name }
}

// MARK: Claude

private let claudePage = "https://claude.com/marketplace/plugins"

/// Claude's store page: logos, categories and order for plugins, and all connectors.
func claudeStore(fresh: Bool) -> (connectors: [Offer], plugins: [String: [String: Any]]) {
    let text = cached(claudePage, fresh: fresh).map { pageData(String(decoding: $0, as: UTF8.self)) } ?? ""
    let connectors = list(after: "\"data\":{\"items\":", in: text).compactMap(claudeConnector)
    let plugins = Dictionary(list(after: "\"plugins\":", in: text).compactMap { plugin in (plugin["manifestName"] as? String).map { ($0, plugin) } }) { a, _ in a }
    return (connectors, plugins)
}

func claudeConnector(_ item: [String: Any]) -> Offer? {
    guard let title = item["title"] as? String, let slug = item["slug"] as? String, let name = serverName(slug.replacing(#/-connector$/#, with: "")) else { return nil }
    let source: Offer.Source
    if let url = item["serverUrl"] as? String, url.hasPrefix("https://"), !url.contains("{"), !url.hasSuffix("/sse") { source = .server(.init(url: url)) }
    else if item["type"] as? String == "local" { source = .unreadable("It is an extension for the Claude app, so it can only be added there.") }
    else { source = .unreadable("It needs an address of your own, such as your company's. Set it up in Claude.") }
    var offer = Offer(kind: .mcp, name: name, summary: item["oneLiner"] as? String ?? "", market: "Claude", website: item["authorUrl"] as? String, source: source, key: "claude/\(slug)")
    offer.display = title; offer.logo = item["iconUrl"] as? String; offer.page = item["directoryUrl"] as? String
    offer.category = bestCategory(item["categories"] as? [String] ?? [])
    offer.rank = item["rank"] as? Int
    offer.updated = item["addedAt"] as? String
    return offer
}

/// A name every app accepts for an MCP server.
func serverName(_ raw: String) -> String? {
    let name = raw.replacing(#/[^A-Za-z0-9_\-]+/#, with: "-").trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    return name.isEmpty ? nil : name
}

// MARK: ChatGPT

/// The ChatGPT and Codex apps keep their store in one file of about 300 MB. This prints the few parts Shed shows.
/// It runs as its own process, so the memory it takes is given back.
func printChatGPTCatalog(_ file: String) {
    let plugins = json(file)?["plugins"] as? [[String: Any]] ?? []
    let short: [[String: Any]] = plugins.compactMap { plugin in
        guard plugin["scope"] as? String == "GLOBAL", plugin["discoverability"] as? String == "LISTED", let name = plugin["name"] as? String,
              let release = plugin["release"] as? [String: Any], let face = release["interface"] as? [String: Any] else { return nil }
        var item = ["name": name]
        item["title"] = release["display_name"] as? String
        item["about"] = (face["short_description"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? release["description"] as? String
        item["logo"] = face["logo_url"] as? String; item["category"] = face["category"] as? String
        item["site"] = face["website_url"] as? String; item["app"] = plugin["canonical_app_id"] as? String
        return item
    }
    if let data = try? JSONSerialization.data(withJSONObject: short) { FileHandle.standardOutput.write(data) }
}

/// ChatGPT's store by plugin name, in its own order.
func chatGPTCatalog() -> [String: (item: [String: String], rank: Int)] {
    let folder = "\(home)/.codex/cache/remote_plugin_catalog", short = "\(home)/Library/Caches/Shed/lists/chatgpt.json"
    func day(_ path: String) -> Date { (try? files.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? .distantPast }
    guard let source = names(folder).filter({ $0.hasSuffix(".json") }).map({ "\(folder)/\($0)" }).max(by: { day($0) < day($1) }) else { return [:] }
    if day(short) < day(source), let me = Bundle.main.executablePath {
        let made = run([me, "--chatgpt-catalog", source], timeout: 120)
        if made.ok, made.out.hasPrefix("[") {
            try? files.createDirectory(atPath: (short as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? Data(made.out.utf8).write(to: URL(fileURLWithPath: short), options: .atomic)
        }
    }
    let items = files.contents(atPath: short).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [[String: String]] ?? []
    return Dictionary(items.enumerated().map { ($1["name"] ?? "", ($1, $0)) }) { a, _ in a }
}

// MARK: Plugins of Claude Code and Codex

let claudeMarkets: Set = ["claude-plugins-official", "claude-code-plugins", "anthropic-plugin-directory", "claude-community", "knowledge-work-plugins"]

/// Everything the two apps can install by themselves, with the names and logos from their stores.
func ownPlugins(fresh: Bool) -> [Offer] {
    let page = claudeStore(fresh: fresh).plugins, directory = json("\(home)/.claude/plugins/plugin-directory-cache-v2.json"), names = directory?["entryNames"] as? [String: String] ?? [:]
    // The page and the plugin command use different ids for the same plugin. Claude Code's own cache knows both.
    var faces: [String: [String: Any]] = [:]
    for listing in directory?["listings"] as? [[String: Any]] ?? [] {
        if let id = listing["id"] as? String, let name = names[id], var face = (listing["manifest_name"] as? String).flatMap({ page[$0] }) ?? Optional([:]) {
            face["title"] = face["title"] ?? listing["name"]
            face["subheading"] = face["subheading"] ?? listing["summary"]
            faces[name] = face
        }
    }
    let gpt = chatGPTCatalog()
    return scanPlugins().compactMap { offer in
        var offer = offer
        offer.native = [offer.app ?? "": offer.key]
        offer.app = nil
        if claudeMarkets.contains(offer.market) {
            offer.store = "Claude"
            if let face = faces[offer.name] {
                offer.display = face["title"] as? String; offer.logo = face["iconUrl"] as? String; offer.page = face["directoryUrl"] as? String
                if offer.summary.isEmpty { offer.summary = face["subheading"] as? String ?? "" }
                offer.rank = face["rank"] as? Int; offer.installs = offer.installs ?? face["installs"] as? Int
                offer.category = bestCategory(face["categories"] as? [String] ?? []) ?? offer.category
            }
        } else if offer.market.hasPrefix("openai-") {
            offer.store = "ChatGPT"
            if let (item, rank) = gpt[offer.name] {
                offer.display = item["title"]; offer.summary = item["about"] ?? ""; offer.logo = item["logo"]; offer.category = item["category"]; offer.website = item["site"]; offer.rank = rank
                offer.page = item["app"].flatMap { id in id.wholeMatch(of: #/[A-Za-z0-9_\-]+/#) == nil ? nil : "https://chatgpt.com/apps/\(offer.name)/\(id)" }
            } else if offer.market == "openai-curated-remote" { return nil } // Hidden in the store, or only a bare id.
        } else {
            offer.store = offer.market
        }
        return offer
    }
}

// MARK: Marketplaces on GitHub

/// Every app looks for the same kind of file in a different folder.
private let formats = [(".claude-plugin", ["Claude", "Codex"]), (".agents/plugins", ["Codex"]), (".cursor-plugin", []), (".github/plugin", ["Copilot"])]

let storeRepos = [("anthropics/claude-plugins-community", ".claude-plugin", "Claude"), ("anthropics/knowledge-work-plugins", ".claude-plugin", "Claude"), ("openai/plugins", ".agents/plugins", "ChatGPT"),
                  ("github/copilot-plugins", ".github/plugin", "Copilot"), ("github/awesome-copilot", ".github/plugin", "Copilot"), ("microsoft/skills", ".claude-plugin", "Microsoft"), ("google/skills", ".claude-plugin", "Gemini")]

/// A repo's plugins. Without a format, the first one it has.
func repoPlugins(_ repo: String, format: String? = nil, store: String, fresh: Bool) -> [Offer] {
    for (folder, apps) in formats where format == nil || format == folder {
        guard let data = cached("https://raw.githubusercontent.com/\(repo)/HEAD/\(folder)/marketplace.json", fresh: fresh),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
        return marketOffers(root, repo: repo, apps: apps, store: store)
    }
    return []
}

func marketOffers(_ root: [String: Any], repo: String, apps: [String], store: String) -> [Offer] {
    let market = root["name"] as? String ?? repo
    return (root["plugins"] as? [[String: Any]] ?? []).compactMap { plugin in
        guard let name = plugin["name"] as? String, !name.isEmpty, !name.hasPrefix("-") else { return nil }
        var offer = Offer(kind: .plugin, name: name, summary: plugin["description"] as? String ?? "", market: market, version: plugin["version"] as? String,
                          website: plugin["homepage"] as? String ?? plugin["repository"] as? String, source: pluginSource(plugin["source"], marketFolder: nil, repo: repo), key: "\(name)@\(market)")
        offer.display = plugin["displayName"] as? String; offer.store = store; offer.marketRepos = Dictionary(uniqueKeysWithValues: apps.map { ($0, repo) })
        offer.category = (plugin["category"] as? String).map(categoryName)
        offer.only = plugin["skills"] as? [String]
        offer.native = Dictionary(uniqueKeysWithValues: apps.map { ($0, offer.key) })
        return offer
    }
}

// MARK: Cursor and Gemini

func cursorPlugins(fresh: Bool) -> [Offer] {
    let text = cached("https://cursor.com/marketplace", fresh: fresh).map { pageData(String(decoding: $0, as: UTF8.self)) } ?? ""
    let listed = list(after: "\"initialPlugins\":", in: text).compactMap(cursorPlugin)
    // The repo has fewer of them and no logos, but its form will not change.
    return listed.isEmpty ? repoPlugins("cursor/plugins", format: ".cursor-plugin", store: "Cursor", fresh: fresh) : listed.enumerated().map { index, offer in
        var offer = offer
        offer.rank = (offer.rank ?? 1000) + index
        return offer
    }
}

func cursorPlugin(_ item: [String: Any]) -> Offer? {
    guard let name = item["name"] as? String, !name.isEmpty, let url = item["gitUrl"] as? String else { return nil }
    let path = (item["gitPath"] as? String).flatMap { [".", "", "/"].contains($0) ? nil : $0 }, tags = item["curatedCategoryKeys"] as? [String] ?? []
    var offer = Offer(kind: .plugin, name: name, summary: item["description"] as? String ?? "", market: "Cursor", website: (item["publisher"] as? [String: Any])?["websiteUrl"] as? String,
                      source: .repo(url: url, path: path, ref: item["gitRef"] as? String), key: "\(name)@cursor")
    offer.display = item["displayName"] as? String; offer.logo = item["logoUrl"] as? String; offer.store = "Cursor"; offer.page = "https://cursor.com/marketplace"
    offer.category = tags.first { $0 != "FEATURED" }.map(categoryName)
    offer.rank = tags.contains("FEATURED") ? 0 : nil
    offer.updated = (item["updatedAt"] as? String).flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000).ISO8601Format() }
    return offer
}

func geminiExtensions(fresh: Bool) -> [Offer] {
    let root = cached("https://geminicli.com/extensions.json", fresh: fresh).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [[String: Any]] ?? []
    return root.compactMap { item in
        guard let url = item["url"] as? String, githubRepoName(url) != nil, let name = item["extensionName"] as? String ?? (item["fullName"] as? String)?.components(separatedBy: "/").last, !name.isEmpty else { return nil }
        let about = item["extensionDescription"] as? String ?? ""
        var offer = Offer(kind: .plugin, name: name, summary: about.isEmpty ? item["repoDescription"] as? String ?? "" : about, market: "Gemini", version: item["extensionVersion"] as? String,
                          website: url, source: .repo(url: url, path: nil, ref: nil), key: item["id"] as? String ?? url)
        offer.store = "Gemini"; offer.logo = item["avatarUrl"] as? String; offer.stars = item["stars"] as? Int; offer.rank = item["rank"] as? Int; offer.updated = item["lastUpdated"] as? String
        offer.category = item["isGoogleOwned"] as? Bool == true ? "Made by Google" : nil
        offer.native = ["Gemini": url]
        return offer
    }
}

// MARK: GitHub's MCP registry

/// shortcut: the first 300 of about 1,450, because each hundred is a 6 MB download. Load the rest if GitHub ever offers them without readmes.
func githubServers(fresh: Bool) -> [Offer] {
    var found: [Offer] = [], cursor = ""
    for _ in 0..<3 {
        guard let data = cached("https://api.mcp.github.com/v0/servers?limit=100\(cursor.isEmpty ? "" : "&cursor=\(cursor)")", fresh: fresh),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { break }
        for entry in root["servers"] as? [[String: Any]] ?? [] {
            if var offer = githubServer(entry) { offer.rank = found.count; found.append(offer) }
        }
        guard let next = (root["metadata"] as? [String: Any])?["next_cursor"] as? String, next.wholeMatch(of: #/[A-Za-z0-9]+/#) != nil else { break }
        cursor = next
    }
    return found
}

func githubServer(_ entry: [String: Any]) -> Offer? {
    guard let server = entry["server"] as? [String: Any], let id = server["name"] as? String else { return nil }
    let about = entry["x-github"] as? [String: Any] ?? [:]
    func text(_ value: Any?) -> String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }
    // Rewritten into the public registry's words, so both are read by the same strict code.
    let packages: [[String: Any]] = (server["packages"] as? [[String: Any]] ?? []).compactMap { package in
        guard let hint = text(package["runtime_hint"]) ?? text(package["registry_name"]), let type = ["npx": "npm", "npm": "npm", "uvx": "pypi", "pypi": "pypi"][hint] else { return nil }
        // "-y" only tells npx not to ask, which Shed adds anyway.
        let extra = (package["runtime_arguments"] as? [[String: Any]] ?? []).filter { $0["value"] as? String != "-y" }
        let keys = (package["environment_variables"] as? [[String: Any]] ?? []).map { ["name": $0["name"] ?? "", "description": $0["description"] ?? "", "isRequired": $0["is_required"] as? Bool == true || $0["variables"] != nil] }
        return ["registryType": type, "identifier": package["name"] ?? "", "version": package["version"] ?? "latest", "packageArguments": package["package_arguments"] ?? [], "runtimeArguments": extra,
                "environmentVariables": keys, "transport": ["type": "stdio"]]
    }
    let remotes: [[String: Any]] = (server["remotes"] as? [[String: Any]] ?? []).map { remote in
        ["type": remote["transport_type"] ?? "", "url": remote["url"] ?? "", "headers": (remote["headers"] as? [[String: Any]] ?? []).map { ["isRequired": $0["is_secret"] as? Bool == true || $0["is_required"] as? Bool == true] }]
    }
    guard var offer = registryOffer(["name": id, "description": server["description"] ?? "", "packages": packages, "remotes": remotes, "repository": server["repository"] ?? [:]]) else { return nil }
    offer.market = "GitHub"; offer.key = "github/\(id)"
    offer.display = about["display_name"] as? String; offer.logo = about["preferred_image"] as? String ?? about["owner_avatar_url"] as? String; offer.stars = about["stargazer_count"] as? Int
    offer.version = (server["version_detail"] as? [String: Any])?["version"] as? String; offer.updated = about["pushed_at"] as? String
    offer.page = "https://github.com/mcp"
    return offer
}

// MARK: One list

/// The same plugin from two catalogs becomes one, which can go to the apps of both.
func combined(_ lists: [[Offer]]) -> [Offer] {
    var all: [Offer] = [], places: [String: Int] = [:], ids = Set<String>()
    for var offer in lists.joined() {
        // The same name can be someone else's plugin, except in ChatGPT's store, where names are unique but come without a repo.
        let key = "\(offer.shelf)|\(offer.name.lowercased())|\(offer.shelf == "ChatGPT" ? "" : (offer.repo ?? offer.key).lowercased())"
        if let place = places[key] {
            for (app, name) in offer.native where all[place].native[app] == nil {
                all[place].native[app] = name
                all[place].marketRepos[app] = offer.marketRepos[app]
            }
            continue
        }
        // Claude's directory lists some names twice, and its command can only install one of them.
        guard ids.insert(offer.id).inserted else { continue }
        offer.text = "\(offer.title) \(offer.name) \(offer.summary)".lowercased()
        places[key] = all.count
        all.append(offer)
    }
    return all
}

// MARK: Pages

struct Shelf: Identifiable {
    var title: String? = nil, store = "", category: String? = nil
    let offers: [Offer], count: Int
    var id: String { "\(title ?? "")|\(store)|\(category ?? "")" }
}

/// What a store page shows: shelves to browse, or one list once you search or filter.
func makeShelves(_ offers: [Offer], store: String, filter: Filter, search: String, sorting: Sorting, installed: Set<String>) -> [Shelf] {
    let words = search.lowercased().split(separator: " ").map(String.init), size = 6
    let all = offers.filter { offer in (store.isEmpty || offer.shelf == store) && filter.allows(offer) { installed.contains($0.name) || installed.contains($0.key) || $0.native.values.contains(where: installed.contains) } && words.allSatisfy(offer.text.contains) }
    if !words.isEmpty {
        // A match in the name beats one in the description.
        func score(_ offer: Offer) -> Int {
            let title = offer.title.lowercased(), query = words.joined(separator: " ")
            return title == query ? 0 : title.hasPrefix(query) ? 1 : words.allSatisfy(title.contains) ? 2 : 3
        }
        let groups = Dictionary(grouping: all, by: score)
        return [Shelf(offers: (0...3).flatMap { sorted(groups[$0] ?? [], by: sorting) }, count: all.count)]
    }
    func top(_ offers: [Offer], _ sorting: Sorting = .popular) -> [Offer] { Array(sorted(offers, by: sorting).prefix(size)) }
    let stores = storeOrder(all)
    if filter.isOn || sorting != .popular || store.isEmpty && stores.count < 2 { return [Shelf(offers: sorted(all, by: sorting), count: all.count)] }
    if store.isEmpty { return stores.map { name, list in Shelf(title: name, store: name, offers: top(list), count: list.count) } }
    let groups = Dictionary(grouping: all.filter { $0.category != nil }) { $0.category! }.filter { $0.value.count > 1 }.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
    guard all.count > size * 2, !groups.isEmpty else { return [Shelf(offers: sorted(all, by: .popular), count: all.count)] }
    let dated = all.filter { $0.updated != nil }
    let popular = top(all), shown = Set(popular.map(\.id))
    return [Shelf(title: "Popular", offers: popular, count: all.count)] + (dated.count > size * 2 ? [Shelf(title: "Recently updated", offers: top(dated, .updated), count: 0)] : [])
        + groups.prefix(12).map { Shelf(title: $0.key, store: store, category: $0.key, offers: top($0.value.filter { !shown.contains($0.id) }), count: $0.value.count) }
}

/// The big ones first, then by name.
/// Everything a page of the marketplace shows, worked out once instead of on every redraw.
struct Listing {
    let shelves: [Shelf], stores: [(name: String, count: Int)], categories: [(String, Int)], hasDates: Bool, hasReviews: Bool

    init(_ offers: [Offer], store: String, filter: Filter, search: String, sorting: Sorting, installed: Set<String>) {
        shelves = makeShelves(offers, store: store, filter: filter, search: search, sorting: sorting, installed: installed)
        stores = storeOrder(offers).map { ($0.0, $0.1.count) }
        // Choices that exist in what is listed now, so no filter leads to an empty page by itself.
        let here = offers.filter { store.isEmpty || $0.shelf == store }
        categories = store.isEmpty ? [] : Dictionary(grouping: here.compactMap(\.category)) { $0 }.map { ($0.key, $0.value.count) }.sorted { $0.0 < $1.0 }
        hasDates = offers.contains { $0.updated != nil }
        hasReviews = here.contains { $0.reviewer != nil }
    }
}

func storeOrder(_ offers: [Offer]) -> [(String, [Offer])] {
    let order = ["Official", "Claude", "ChatGPT", "Cursor", "Gemini", "Copilot", "GitHub", "Microsoft", "Vercel", "Hugging Face", "MCP registry"]
    return Dictionary(grouping: offers, by: \.shelf).sorted { a, b in
        let first = order.firstIndex(of: a.key) ?? order.count, second = order.firstIndex(of: b.key) ?? order.count
        return first == second ? a.key.localizedStandardCompare(b.key) == .orderedAscending : first < second
    }
}

// MARK: Plugins in any app

/// `skills` means something else inside PluginParts.
private func skillOffers(_ folder: String) -> [Offer] { skills(in: folder, repo: "") }

/// What a plugin is made of. Apps without plugins of this kind can still use these parts.
struct PluginParts {
    var skills: [(name: String, folder: String)] = [], servers: [(name: String, server: Server)] = [], agents: [(name: String, about: String, file: String)] = []
    /// MCP servers that only work inside the plugin's own app.
    var unusable: [String] = []

    init(_ folder: String, only: [String]? = nil) {
        let root = realPath(folder), wanted = only?.map { realPath("\(root)/\($0)") }
        var known = Set<String>()
        for skill in skillOffers(root) {
            guard case .folder(let path) = skill.source, wanted?.contains(where: { realPath(path) == $0 || realPath(path).hasPrefix($0 + "/") }) ?? true else { continue }
            // A skill at the top is named after the folder, which here is only Shed's download.
            let name = realPath(path) == root ? skillName("\(path)/SKILL.md") : skill.name
            if let name, known.insert(name).inserted { skills.append((name, path)) }
        }
        for name in names("\(root)/agents").sorted() where name.hasSuffix(".md") && name.lowercased() != "readme.md" {
            let file = "\(root)/agents/\(name)"
            // Copilot names them x.agent.md.
            agents.append((name.replacing(#/(\.agent)?\.md$/#, with: ""), summary(file), file))
        }
        var found: [String: Any] = [:]
        func read(_ raw: Any?) {
            if let servers = raw as? [String: Any] { found.merge(servers) { mine, _ in mine } }
            else if let path = raw as? String, !path.components(separatedBy: "/").contains("..") { let file = json("\(root)/\(path)"); read(file?["mcpServers"] ?? file) }
        }
        for file in [".claude-plugin/plugin.json", ".cursor-plugin/plugin.json", ".codex-plugin/plugin.json", ".github/plugin/plugin.json", "plugin.json", "gemini-extension.json"] { read(json("\(root)/\(file)")?["mcpServers"]) }
        read(".mcp.json"); read("mcp.json")
        for (name, raw) in found.sorted(by: { $0.key < $1.key }) {
            // ${…} is filled in by the plugin's own app: its folder, or a value it asked you for.
            let text = (try? JSONSerialization.data(withJSONObject: raw, options: .fragmentsAllowed)).map { String(decoding: $0, as: UTF8.self) } ?? "${"
            if !text.contains("${"), let server = readServer(raw), let name = serverName(name), server.command.first?.hasPrefix(".") != true { servers.append((name, server)) } else { unusable.append(name) }
        }
    }

    var isEmpty: Bool { skills.isEmpty && servers.isEmpty && agents.isEmpty }
    var apps: [String] {
        let some = Set((skills.isEmpty ? [] : skillApps()) + servers.flatMap { serverApps($0.server) } + (agents.isEmpty ? [] : skillApps().filter(agentApps.contains)))
        return (skillFolders.map(\.0) + jsonApps.map(\.owner)).reduce(into: []) { if some.contains($1), !$0.contains($1) { $0.append($1) } }
    }
    var text: String {
        [(skills.count, "skill"), (servers.count, "MCP server"), (agents.count, "agent")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.formatted(.list(type: .and))
    }

    func install(in app: String) -> String? {
        var added = 0, failed: [String] = []
        func note(_ error: String?) { if let error { failed.append(error) } else { added += 1 } }
        if skillApps().contains(app) {
            for skill in skills { note(addSkill(skill.name, from: skill.folder, to: app)) }
            if agentApps.contains(app) { for agent in agents { note(addAgent(agent.name, about: agent.about, from: agent.file, to: app)) } }
        }
        for item in servers where serverApps(item.server).contains(app) { note(addServer(item.name, item.server, to: app)) }
        if failed.isEmpty { return added == 0 ? "\(app) cannot use any part of it." : nil }
        return "Added \(added) of \(added + failed.count) parts. " + failed.prefix(4).joined(separator: " ") + (failed.count > 4 ? " And \(failed.count - 4) more." : "")
    }
}

/// The name a skill gives itself.
func skillName(_ file: String) -> String? {
    (try? String(contentsOfFile: file, encoding: .utf8))?.firstMatch(of: #/(?m)^name:\s*["']?([A-Za-z0-9][A-Za-z0-9_.\-]*)["']?\s*$/#).map { String($0.1) }
}
