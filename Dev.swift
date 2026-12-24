import Foundation

// Space taken by building: folders inside projects, and what the tools keep in the home folder.

// MARK: Build folders

/// Folders a tool makes again, and the file that has to be next to them when the name alone could mean something else.
private let builders: [String: [String]] = [
    "node_modules": [], ".next": [], ".turbo": [], ".nuxt": [], ".svelte-kit": [], ".parcel-cache": [], ".expo": [], ".gradle": [],
    "target": ["Cargo.toml"], ".build": ["Package.swift"], "Pods": ["Podfile"], ".venv": ["pyproject.toml", "requirements.txt"],
]

/// Also made again, but too loosely named to clear out on its own. These only go together with their worktree.
private let projects = ["package.json", "Cargo.toml", "pyproject.toml", "setup.py", "Package.swift", "build.gradle", "build.gradle.kts", "CMakeLists.txt"]
private let outputs: [String: [String]] = [
    "dist": projects, "build": projects, "out": projects, "coverage": projects, "venv": ["pyproject.toml", "requirements.txt"],
    "__pycache__": [], ".pytest_cache": [], ".mypy_cache": [], ".ruff_cache": [],
]

/// Whether an ignored file or folder, as git names it (a folder ends in "/"), can go with its worktree without anyone missing it.
func isRemade(_ name: String, in tree: String) -> Bool {
    let path = "\(tree)/\(name)" as NSString, last = path.lastPathComponent
    let isFolder = name.hasSuffix("/")
    if !isFolder {
        if [".DS_Store", ".coverage", ".eslintcache"].contains(last) || last.hasSuffix(".log") || last.hasSuffix(".tsbuildinfo") { return true }
        if last == "next-env.d.ts" { return files.fileExists(atPath: "\(path.deletingLastPathComponent)/package.json") }
        // A linked folder, like node_modules shared with the main copy, is listed as a file.
        guard (try? files.attributesOfItem(atPath: path as String))?[.type] as? FileAttributeType == .typeSymbolicLink else { return false }
    }
    guard let needs = builders[last] ?? outputs[last] else { return false }
    return needs.isEmpty || needs.contains { files.fileExists(atPath: "\(path.deletingLastPathComponent)/\($0)") }
}

/// The ones git ignores as a whole. Anything else could be someone's work.
func regenerable(_ folders: [String], in tree: String) -> [String] {
    let good = folders.filter { folder in
        let needs = builders[(folder as NSString).lastPathComponent], parent = (folder as NSString).deletingLastPathComponent
        let isLink = (try? files.attributesOfItem(atPath: folder))?[.type] as? FileAttributeType != .typeDirectory
        return folder.hasPrefix(tree + "/") && !isLink && needs.map { $0.isEmpty || $0.contains { files.fileExists(atPath: "\(parent)/\($0)") } } == true
    }
    guard !good.isEmpty else { return [] }
    let names = good.map { String($0.dropFirst(tree.count + 1)) }
    // Names git has to quote do not match below, so those folders stay.
    let ignored = Set(run(["/usr/bin/git", "-C", tree, "check-ignore", "--"] + names).out.components(separatedBy: "\n"))
    let tracked = run(["/usr/bin/git", "-C", tree, "ls-files", "-z", "--"] + names)
    guard tracked.ok else { return [] }
    let kept = tracked.out.components(separatedBy: "\0")
    return zip(good, names).filter { _, name in ignored.contains(name) && !kept.contains { $0.hasPrefix(name + "/") } }.map(\.0)
}

/// Build folders by the checkout they belong to.
func buildFolders(_ trees: [String]) -> [String: [String]] {
    let roots = trees.filter(files.fileExists)
    guard !roots.isEmpty else { return [:] }
    let found = Set(search(roots, for: Set(builders.keys), skip: [".git", ".pnpm-store"], depth: 6))
    // A worktree can sit inside the main checkout, so the deepest one owns the folder.
    let deepest = roots.sorted { $0.count > $1.count }
    let mine = Dictionary(grouping: found) { folder in deepest.first { folder.hasPrefix($0 + "/") } ?? "" }
    return Dictionary(uniqueKeysWithValues: parallel(Array(mine)) { ($0.key, regenerable($0.value.sorted(), in: $0.key)) }).filter { !$0.value.isEmpty }
}

func buildItems(_ repos: [(main: String, trees: [Worktree])], skip: Set<String>, open: Set<String>?) -> [Item] {
    var places: [String: (name: String, detail: String)] = [:]
    for (main, trees) in repos where !main.isEmpty {
        let project = (main as NSString).lastPathComponent
        places[main] = (project, main.hasPrefix(home + "/projects/") ? "" : (((main as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath))
        for tree in trees { places[tree.path] = (tree.branch ?? "detached \(tree.head.prefix(8))", project) }
    }
    return buildFolders(Array(places.keys) + skip).compactMap { tree, folders in
        guard let place = places[tree] else { return nil }
        let isOpen = open.map { open in folders.contains { open.contains($0) || open.contains(realPath($0)) } } ?? true
        let counts = Dictionary(grouping: folders) { ($0 as NSString).lastPathComponent }.map { $1.count > 1 ? "\($1.count) \($0)" : $0 }.sorted()
        // Git writes these when you commit, switch or stage.
        let git = git(tree, "rev-parse", "--absolute-git-dir").out.trimmingCharacters(in: .newlines)
        let used = ["index", "HEAD", "logs/HEAD"].compactMap { (try? files.attributesOfItem(atPath: "\(git)/\($0)"))?[.modificationDate] as? Date }.max()
        return Item(kind: .build(tree: tree), name: place.name, detail: ([place.detail] + [counts.joined(separator: ", ")]).filter { !$0.isEmpty }.joined(separator: ", "), paths: folders,
                    verdict: isOpen ? Verdict(safety: .blocked, reason: "In use by a running program") : Verdict(safety: .safe, reason: "Made again when you build"), lastUsed: used)
    }
}

// MARK: Dev tools

/// `cache` downloads itself again, `old` is for a person to decide, `used` is only shown.
enum DevGroup { case cache, old, used }

let simulatorsName = "Simulators without their iOS version"

func devItems(open: Set<String>?, stores: [(String, String)]) -> [Item] {
    func all(_ folder: String, _ keep: (String) -> Bool = { _ in true }) -> [String] { names("\(home)/\(folder)").filter(keep).map { "\(folder)/\($0)" } }
    let library = "Library/Developer", caches = "Library/Caches"
    var spots: [(group: DevGroup, name: String, about: String, paths: [String])] = [
        (.cache, "uv", "Python packages", [".cache/uv"]),
        (.cache, "Gradle", "Android and Java packages", [".gradle/caches"]),
        // npx keeps every MCP server it ever ran.
        (.cache, "npm", "JavaScript packages", [".npm/_cacache"] + all(".npm/_npx")),
        (.cache, "Bun", "JavaScript packages", [".bun/install/cache"]),
        (.cache, "pnpm", "Package lists", ["\(caches)/pnpm"]),
        (.cache, "Yarn", "JavaScript packages", ["\(caches)/Yarn"]),
        (.cache, "Cargo", "Rust packages", [".cargo/registry/cache", ".cargo/registry/src", ".cargo/git/checkouts"]),
        (.cache, "pip", "Python packages", ["\(caches)/pip"]),
        (.cache, "Go", "Build cache", ["\(caches)/go-build"]),
        (.cache, "CocoaPods", "iOS packages", ["\(caches)/CocoaPods"]),
        (.cache, "Swift packages", "Packages for Xcode projects", ["\(caches)/org.swift.swiftpm"]),
        (.cache, "Homebrew", "Old downloads", ["\(caches)/Homebrew"]),
        (.cache, "Xcode build data", "Xcode makes it again when you build", ["\(library)/Xcode/DerivedData"]),
        (.old, "iPhone debug files", "Xcode makes them again when you plug the phone in", ["\(library)/Xcode/iOS DeviceSupport"]),
        (.old, "Playwright browsers", "Get them back with npx playwright install", all("\(caches)/ms-playwright") { !$0.hasPrefix("mcp-") }),
        (.used, "Xcode archives", "Builds you made for the App Store", ["\(library)/Xcode/Archives"]),
        (.used, "Android SDK", "Remove versions in Android Studio", ["Library/Android/sdk"]),
        (.used, "Rust toolchains", "Remove them with rustup", [".rustup"]),
        (.used, "Node versions", "Remove them with nvm", [".nvm/versions"]),
        (.used, "Docker", "Clean it with docker system prune", ["Library/Containers/com.docker.docker"]),
        (.used, "OrbStack", "Containers and Linux machines", ["Library/Group Containers/HUAQ24HBR6.dev.orbstack"]),
        (.used, "Ollama models", "Remove them with ollama rm", [".ollama/models"]),
        (.used, "LM Studio models", "Remove them in LM Studio", [".lmstudio/models"]),
        (.used, "Hugging Face models", "Downloaded models and datasets", [".cache/huggingface"]),
        (.used, "pnpm store", "Shared by your projects. Clean it with pnpm store prune", ["Library/pnpm/store"]),
    ]
    // One for each virtual phone, because each has its own apps and data.
    for folder in all(".android/avd", { $0.hasSuffix(".avd") }) {
        let name = ((folder as NSString).lastPathComponent as NSString).deletingPathExtension
        spots.append((.old, "Android emulator \(name.replacingOccurrences(of: "_", with: " "))", "A virtual phone, with its apps and data", [folder, ".android/avd/\(name).ini"]))
    }
    let devices = "\(library)/CoreSimulator/Devices"
    var lost: [String] = []
    if isDirectory("\(home)/\(devices)"), files.fileExists(atPath: "/usr/bin/xcrun"),
       let list = try? JSONSerialization.jsonObject(with: Data(run(["/usr/bin/xcrun", "simctl", "list", "devices", "-j"], timeout: 30).out.utf8)) as? [String: Any] {
        lost = (list["devices"] as? [String: [[String: Any]]] ?? [:]).values.joined().filter { $0["isAvailable"] as? Bool == false }.compactMap { ($0["udid"] as? String).map { "\(devices)/\($0)" } }.sorted()
    }
    spots.append((.old, simulatorsName, "They cannot start, because you removed that version", lost))
    spots.append((.used, "Other simulators", "Remove them in Xcode", all(devices) { name in !name.hasSuffix(".plist") && !lost.contains { $0.hasSuffix(name) } }))

    // macOS keeps these where nobody can measure them, so Xcode's own number is used.
    var systems = Item(kind: .dev(.used), name: "Simulator system files", detail: "Remove versions in Xcode's settings", paths: [], verdict: Verdict(safety: .blocked, reason: "Shed only shows this"))
    if isDirectory("\(home)/\(devices)"), let list = try? JSONSerialization.jsonObject(with: Data(run(["/usr/bin/xcrun", "simctl", "runtime", "list", "-j"], timeout: 30).out.utf8)) as? [String: [String: Any]] {
        systems.usage.size = list.values.compactMap { $0["sizeBytes"] as? Int64 }.reduce(0, +)
        systems.usage.frees = systems.usage.size
    }

    return [systems] + spots.compactMap { group, name, about, paths in
        let found = paths.map { $0.hasPrefix("/") ? $0 : "\(home)/\($0)" }.filter(files.fileExists)
        // What a running program has open stays.
        let free = group == .used ? found : open.map { open in found.filter { !open.contains(realPath($0)) } } ?? []
        guard !found.isEmpty else { return nil }
        let verdict = group == .used ? Verdict(safety: .blocked, reason: "Shed only shows this") : free.isEmpty ? Verdict(safety: .blocked, reason: "In use by a running program") : Verdict(safety: .safe, reason: about)
        return Item(kind: .dev(group), name: name, detail: about, paths: free.isEmpty ? found : free, verdict: verdict)
    } + stores.map { Item(kind: .dev(.used), name: $0.0, detail: "Shared by its worktrees. Clean it with pnpm store prune", paths: [$0.1], verdict: Verdict(safety: .blocked, reason: "Shed only shows this")) }
}
