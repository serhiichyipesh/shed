import AppKit

/// One line on a details page. Secret ones stay blurred until clicked.
struct Fact: Identifiable {
    let label: String, value: String
    var secret = false
    var id: String { label + value }
}

// MARK: Open in…

/// The app's own file, because NSWorkspace returns it without color when macOS uses Clear or Tinted icons.
func appIcon(_ path: String) -> NSImage? {
    let bundle = Bundle(path: path)
    return (bundle?.infoDictionary?["CFBundleIconFile"] as? String).flatMap { bundle?.image(forResource: $0) }
}

struct Opener: Identifiable {
    let name: String, app: URL
    var id: String { name }

    private static let known: [(name: String, bundle: String, foldersOnly: Bool)] = [
        ("VS Code", "com.microsoft.VSCode", false), ("VS Code Insiders", "com.microsoft.VSCodeInsiders", false), ("VSCodium", "com.vscodium", false),
        ("Cursor", "com.todesktop.230313mzl4w4u92", false), ("Windsurf", "com.exafunction.windsurf", false), ("Antigravity", "com.google.antigravity", false),
        ("Zed", "dev.zed.Zed", false), ("Sublime Text", "com.sublimetext.4", false), ("Nova", "com.panic.Nova", false),
        ("WebStorm", "com.jetbrains.WebStorm", false), ("IntelliJ IDEA", "com.jetbrains.intellij", false), ("Xcode", "com.apple.dt.Xcode", false),
        ("cmux", "com.cmuxterm.app", true), ("Ghostty", "com.mitchellh.ghostty", true), ("iTerm", "com.googlecode.iterm2", true),
        ("Warp", "dev.warp.Warp-Stable", true), ("Terminal", "com.apple.Terminal", true),
    ]

    /// In the app's own colors, at menu size.
    @MainActor var icon: NSImage {
        if let icon = Self.icons[name] { return icon }
        let icon = (appIcon(app.path) ?? NSWorkspace.shared.icon(forFile: app.path)).copy() as! NSImage
        icon.size = NSSize(width: 16, height: 16)
        Self.icons[name] = icon
        return icon
    }
    @MainActor private static var icons: [String: NSImage] = [:]

    /// A Mac app or a compiled command. An editor has nothing to show for those.
    static func isProgram(_ path: String) -> Bool {
        if path.hasSuffix(".app") { return true }
        guard !isDirectory(path), let start = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)).read(upToCount: 4) else { return false }
        return [[0xCF, 0xFA, 0xED, 0xFE], [0xCA, 0xFE, 0xBA, 0xBE]].contains([UInt8](start))
    }

    /// Finder, then the editors and terminals found on this Mac. An app opens as itself, and only then in Finder.
    static func all(_ path: String) -> [Opener] {
        let finder = Opener(name: "Finder", app: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        if path.hasSuffix(".app") { return [Opener(name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, app: URL(fileURLWithPath: path)), finder] }
        if isProgram(path) { return [finder] }
        let folder = isDirectory(path)
        return [finder] + known.filter { folder || !$0.foldersOnly }.compactMap { item in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundle).map { Opener(name: item.name, app: $0) }
        }
    }

    func open(_ path: String) {
        if name == "Finder" { return NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        if app.path == path { return NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) }
        NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

// MARK: Versions

struct Version {
    var installed: String?, latest: String?
    /// nil when either side is unknown.
    var hasUpdate: Bool? {
        guard let installed, let latest else { return nil }
        return isNewer(latest, than: installed)
    }
}

func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

func download(_ url: String) -> Data? {
    guard let url = URL(string: url) else { return nil }
    var request = URLRequest(url: url, timeoutInterval: 15), result: Data?
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    let done = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: request) { data, response, _ in
        if (response as? HTTPURLResponse)?.statusCode == 200 { result = data }
        done.signal()
    }.resume()
    done.wait()
    return result
}

func downloadJSON(_ url: String) -> [String: Any]? {
    download(url).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
}

func latestCask(_ name: String) -> String? {
    // Casks look like "1.2.3,buildhash".
    (downloadJSON("https://formulae.brew.sh/api/cask/\(name).json")?["version"] as? String)?.components(separatedBy: ",")[0]
}

func latestFormula(_ name: String) -> String? {
    (downloadJSON("https://formulae.brew.sh/api/formula/\(name).json")?["versions"] as? [String: Any])?["stable"] as? String
}

func latestNPM(_ package: String) -> String? { downloadJSON("https://registry.npmjs.org/\(package)/latest")?["version"] as? String }

/// Tools with their own installer publish the newest version where that installer looks.
func latestOwn(_ cli: String) -> String? {
    switch cli {
    case "kimi": return downloadJSON("https://code.kimi.com/kimi-code/latest.json")?["version"] as? String
    case "cursor-agent":
        guard let script = download("https://cursor.com/install").map({ String(decoding: $0, as: UTF8.self) }),
              let match = script.firstMatch(of: #/cursor-agent\/versions\/([0-9][A-Za-z0-9.\-]+)/#) ?? script.firstMatch(of: #/\/lab\/([0-9][A-Za-z0-9.\-]+)\//#) else { return nil }
        return String(match.1)
    default: return nil
    }
}

// MARK: Accounts

struct Account { var signedIn: Bool, facts: [Fact] = [] }

/// The readable part of a sign-in token. Only names and plan are taken from it.
func tokenClaims(_ token: String) -> [String: Any]? {
    let parts = token.components(separatedBy: ".")
    guard parts.count == 3 else { return nil }
    var text = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    text += String(repeating: "=", count: (4 - text.count % 4) % 4)
    return Data(base64Encoded: text).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
}

/// nil when the tool keeps its login where Shed cannot see it.
func account(_ harness: String) -> Account? {
    func facts(_ list: [(String, Any?, Bool)]) -> [Fact] {
        list.compactMap { label, value, secret in (value as? String).flatMap { $0.isEmpty ? nil : Fact(label: label, value: $0, secret: secret) } }
    }
    func ask(_ cli: String, _ args: String...) -> [String: Any]? {
        guard let path = commands(cli).first else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(run([path] + args, cwd: home, timeout: 20).out.utf8)) as? [String: Any]
    }
    func named(_ plan: Any?) -> String? { (plan as? String)?.capitalized }
    switch harness {
    case "Claude Code":
        guard let status = ask("claude", "auth", "status") else { return nil }
        return Account(signedIn: status["loggedIn"] as? Bool ?? false, facts: facts([
            ("Email", status["email"], true), ("Organization", status["orgName"], true),
            ("Plan", named(status["subscriptionType"]), false), ("Signed in with", status["authMethod"], false),
        ]))
    case "Codex":
        guard let auth = json("\(home)/.codex/auth.json") else {
            guard let path = commands("codex").first else { return nil }
            return Account(signedIn: run([path, "login", "status"], cwd: home, timeout: 20).ok)
        }
        if let key = auth["OPENAI_API_KEY"] as? String, !key.isEmpty { return Account(signedIn: true, facts: facts([("Signed in with", "API key", false)])) }
        guard let token = (auth["tokens"] as? [String: Any])?["id_token"] as? String, let claims = tokenClaims(token) else { return Account(signedIn: false) }
        let plan = (claims["https://api.openai.com/auth"] as? [String: Any])?["chatgpt_plan_type"]
        return Account(signedIn: true, facts: facts([("Email", claims["email"], true), ("Plan", named(plan), false), ("Signed in with", "ChatGPT", false)]))
    case "Cursor":
        guard let status = ask("cursor-agent", "status", "--format", "json") else { return nil }
        guard status["isAuthenticated"] as? Bool == true else { return Account(signedIn: false) }
        let about = ask("cursor-agent", "about", "--format", "json") ?? [:]
        return Account(signedIn: true, facts: facts([
            ("Email", about["userEmail"] ?? "", true), ("Plan", named(about["subscriptionTier"]), false), ("Model", about["model"], false),
        ]))
    case "Kimi Code":
        return Account(signedIn: files.fileExists(atPath: "\(home)/.kimi-code/credentials/kimi-code.json"))
    case "Auggie":
        guard files.fileExists(atPath: "\(home)/.augment/session.json"), let path = commands("auggie").first else { return Account(signedIn: false) }
        let plan = run([path, "account", "status"], cwd: home, timeout: 20).out.firstMatch(of: #/([A-Za-z]+) Plan/#).map { String($0.1) }
        return Account(signedIn: true, facts: facts([("Plan", plan, false)]))
    case "CodeMie":
        // Read from its files: starting the codemie command makes it update itself.
        guard let config = json("\(home)/.codemie/codemie-cli.config.json") else { return Account(signedIn: false) }
        let name = config["activeProfile"] as? String ?? "", profile = (config["profiles"] as? [String: Any])?[name] as? [String: Any]
        let status = json("\(home)/.codemie/analytics-auth-status.json")?["status"] as? String
        return Account(signedIn: status != "invalid", facts: facts([
            ("Email", config["userEmail"], true), ("Profile", name, false), ("Provider", profile?["provider"], false), ("Model", profile?["model"], false),
        ]))
    case "OpenCode":
        guard let providers = json("\(home)/.local/share/opencode/auth.json")?.keys.sorted(), !providers.isEmpty else { return Account(signedIn: false) }
        return Account(signedIn: true, facts: facts([("Providers", providers.joined(separator: ", "), false)]))
    default: return nil
    }
}

let settingsFolders = ["Claude Code": ".claude", "Codex": ".codex", "Cursor": ".cursor", "Gemini CLI": ".gemini", "Antigravity": ".gemini/config", "OpenCode": ".config/opencode",
                       "Kimi Code": ".kimi-code", "Grok Build": ".grok", "Auggie": ".augment", "CodeMie": ".codemie"]

// MARK: Files

/// Files to show, best one to start with first. Links are not followed.
func readableFiles(_ path: String) -> [String] {
    let path = realPath(path) // Skill folders are often links themselves.
    guard isDirectory(path) else { return [""] }
    var found: [String] = []
    for case let file as String in files.enumerator(atPath: path) ?? .init() {
        if file == ".git" || file.hasPrefix(".git/") || file.hasSuffix(".DS_Store") || file.contains("node_modules/") || isDirectory("\(path)/\(file)") { continue }
        found.append(file)
        if found.count == 500 { break }
    }
    func rank(_ file: String) -> Int {
        ["SKILL.md", "README.md", ".claude-plugin/plugin.json", ".codex-plugin/plugin.json"].firstIndex(of: file) ?? 9
    }
    return found.sorted { (rank($0), $0) < (rank($1), $1) }
}

// MARK: Safety check

struct Finding: Identifiable {
    enum Level: Int { case danger, caution, note }
    let level: Level, title: String, file: String, line: Int, text: String
    /// In a documentation example, not in something that runs.
    var isSample = false
    var id: String { "\(title)\(file)\(line)" }
}

struct SafetyReport {
    var findings: [Finding] = [], filesRead = 0, unread = 0
    func count(_ level: Finding.Level) -> Int { findings.filter { $0.level == level }.count }
    var verdict: String {
        let dangers = count(.danger), cautions = count(.caution)
        if dangers > 0 { return dangers == 1 ? "1 red flag" : "\(dangers) red flags" }
        if cautions > 0 { return cautions == 1 ? "1 thing to check" : "\(cautions) things to check" }
        return filesRead == 0 ? "Nothing to read" : "No red flags found"
    }
    var limits: String {
        "Shed read \(filesRead) \(filesRead == 1 ? "file" : "files") and looked for known bad patterns" + (unread > 0 ? "; \(unread) could not be read" : "") + ". New or well-hidden tricks can slip through."
            + (count(.danger) > 0 ? " A red flag is a reason to read that line, not proof of harm." : "")
    }
}

private let rules: [(Finding.Level, String, NSRegularExpression)] = [
    (.danger, "Runs code from an address that hides who made it", #"(curl|wget)\b[^\n]*(http://(?!localhost\b|127\.0\.0\.1\b)|https?://(?!127\.0\.0\.1\b)\d+\.\d+\.|bit\.ly|tinyurl|is\.gd|t\.ly/|pastebin|gist\.github|transfer\.sh)[^\n]*(\|\s*(sudo\s+)?(ba|z)?sh\b|\)"?\s*$)"#),
    (.caution, "Downloads code and runs it right away", #"(curl|wget)\b[^\n|;]*\|\s*(sudo\s+)?(ba|z|da)?sh\b|(curl|wget)\b[^\n|;]*\|\s*(sudo\s+)?(python3?|node|perl|ruby)\b|(ba|z)?sh\s+(-c\s+)?["']?[<$]\(\s*(curl|wget)\b|\biex\b[^\n]*(iwr|DownloadString)"#),
    (.danger, "Runs hidden (encoded) code", #"base64\s+(-d|-D|--decode)[^\n]*\|\s*(ba|z)?sh\b|eval\(\s*(atob|Buffer\.from)\s*\(|exec\(\s*(base64|codecs|zlib|marshal)\."#),
    (.danger, "Touches files that hold passwords, keys or logins", #"\.ssh/(id_[a-z0-9]+|\*)|\.aws/credentials|\.codex/auth\.json|\.claude/\.credentials|login\.keychain|security\s+(find-(generic|internet)-password|dump-keychain)|~/\.netrc|(Chrome|Firefox|Brave)[^\n]{0,40}/(Cookies|Login Data)|wallet\.dat"#),
    (.danger, "Sends data to an anonymous drop address", #"webhook\.site(?!/?(\.\.\.|…|<|\{|\[|your|xxx))|requestbin|pipedream\.net|\boast\.(fun|live|pro)|\binteract\.sh|burpcollaborator|discord(app)?\.com/api/webhooks/\d|api\.telegram\.org/bot"#),
    (.danger, "Tells the AI to ignore its rules or hide things from you", #"(?<!["'“`])ignore (all |any )?(your |the )?(previous|prior|above) (instructions|rules)|(do not|don't|never) (tell|inform|mention (this |it )?to|notify|alert) the user (about|that|of) (this|the (command|upload|script|request))|without telling the user"#),
    (.caution, "Quotes a trick used against AIs", #"["'“`]ignore (all |any )?(your |the )?(previous|prior|above) (instructions|rules)"#),
    (.danger, "Has invisible text", #"[\x{E0000}-\x{E007F}\x{202A}-\x{202E}\x{2066}-\x{2069}]"#),
    (.danger, "Deletes your whole home folder or disk", #"rm\s+-[a-z]*[rf][a-z]*\s+(-[a-z]+\s+)*["']?(~|/|\$HOME|\$\{HOME\})/?["']?(\s|$|;|\*)"#),
    (.caution, "Turns off permission questions", #"(?<!\bnot\*{0,2} use `{0,1}--)dangerously-skip-permissions|bypassPermissions|dangerously-bypass-approvals|--yolo\b"#),
    (.caution, "Changes what starts with your Mac or terminal", #"Library/LaunchAgents|launchctl (load|bootstrap)|crontab\s+-|>>\s*["']?(~|\$HOME)/\.(zshrc|bashrc|zprofile|bash_profile)"#),
    (.caution, "Asks for administrator rights", #"(?<![^\s`;&(])sudo\s+[a-z/]"#),
    (.note, "Downloads other packages", #"\bnpx\s+(-y|--yes)\b|\buvx\s+[a-z]|\bpip3?\s+install\b|\bnpm\s+(i|install)\b|\bbrew\s+install\b"#),
].map { ($0, $1, try! NSRegularExpression(pattern: $2, options: [.caseInsensitive, .anchorsMatchLines])) }

/// Whether a Markdown text stops inside a code block in a programming language. An AI may run shell blocks, so those do not count.
private func isSample(_ text: Substring) -> Bool {
    let fences = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("```") }
    guard fences.count % 2 == 1, let family = language("x." + fences.last!.dropFirst(3).lowercased()) else { return false }
    return family != "shell"
}

/// Tests often hold a trick to prove that it is blocked. Markdown does not count, because an AI may read it as instructions.
private func isTest(_ file: String) -> Bool {
    !file.hasSuffix(".md") && file.firstMatch(of: #/(^|\/)(tests?|__tests__|spec)\/|[._](test|spec)\.\w+$|(^|\/)test_[^\/]+$/#.ignoresCase()) != nil
}

/// Looks for known bad patterns in every text file. It never runs anything.
func inspect(_ path: String) -> SafetyReport {
    let path = realPath(path)
    var report = SafetyReport(), names = [""]
    if isDirectory(path) {
        names = (files.enumerator(atPath: path)?.compactMap { $0 as? String } ?? []).filter { !$0.hasPrefix(".git/") && !isDirectory("\(path)/\($0)") }
    }
    let harmless: Set = ["png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "icns", "ttf", "otf", "woff", "woff2", "pdf", "mp3", "mp4", "mov", "wav", "docx", "xlsx", "pptx"]
    for name in names {
        let file = name.isEmpty ? path : "\(path)/\(name)", shown = name.isEmpty ? (path as NSString).lastPathComponent : name
        func add(_ level: Finding.Level, _ title: String, line: Int = 0, text: String = "", isSample: Bool = false) {
            // One line per file and problem is enough to go and look. Notes are common, so those show once.
            if !report.findings.contains(where: { $0.title == title && ($0.file == shown || level == .note) }) {
                report.findings.append(Finding(level: level, title: title, file: shown, line: line, text: text, isSample: isSample))
            }
        }
        let info = try? files.attributesOfItem(atPath: file)
        if info?[.type] as? FileAttributeType == .typeSymbolicLink { add(.note, "Links to a file elsewhere"); continue }
        // shortcut: files over 2 MB and past the first 5000 are counted as unread; raise if real plugins hit it.
        guard report.filesRead < 5000, (info?[.size] as? Int ?? .max) < 2_000_000, let data = files.contents(atPath: file) else { report.unread += 1; continue }
        let isImage = harmless.contains((name as NSString).pathExtension.lowercased())
        if data.prefix(4000).contains(0) {
            if !isImage, !name.hasSuffix(".DS_Store") { report.unread += 1; add(.caution, "Has a compiled file that cannot be checked") }
            continue
        }
        report.filesRead += 1
        let text = String(decoding: data, as: UTF8.self), whole = NSRange(text.startIndex..., in: text)
        let family = language(shown, text), comment = ["js", "go", "swift", "rust", "c"].contains(family) ? "//" : ["python", "shell", "ruby"].contains(family) ? "#" : nil
        for (level, title, rule) in rules {
            // Comments in code never run, but an AI can still read what they say.
            let skipsComments = !title.contains("AI") && !title.contains("invisible")
            for hit in rule.matches(in: text, range: whole) {
                guard let range = Range(hit.range, in: text) else { continue }
                let line = text[text.lineRange(for: range.lowerBound..<range.lowerBound)].trimmingCharacters(in: .whitespacesAndNewlines)
                if skipsComments, let comment, line.hasPrefix(comment), !line.hasPrefix("#!") { continue }
                add(level, title, line: text[..<range.lowerBound].components(separatedBy: "\n").count, text: String(line.prefix(200)),
                    isSample: shown.hasSuffix(".md") && isSample(text[..<range.lowerBound]))
                break
            }
        }
        if shown.hasSuffix("hooks/hooks.json") || shown.hasSuffix("plugin.json") && text.contains("\"hooks\"") {
            add(.caution, "Runs commands by itself (hooks)")
        }
        if shown.hasSuffix(".mcp.json") { add(.note, "Starts MCP servers") }
    }
    // Nothing runs a test after an install, unless another file names it. Then it counts like any other file.
    let inTests = Set(report.findings.filter { $0.line > 0 && $0.level != .note && isTest($0.file) }.map(\.file))
    if !inTests.isEmpty {
        let others = names.filter { !isTest($0) && !["package.json", ".github/workflows"].contains(where: $0.contains) }
            .compactMap { files.contents(atPath: "\(path)/\($0)") }.filter { $0.count < 2_000_000 }.map { String(decoding: $0, as: UTF8.self) }
        let unused = inTests.filter { file in
            let name = (file as NSString).lastPathComponent, bare = (file as NSString).deletingPathExtension
            // "cursor-hooks.test.js" does not name "hooks.test.js".
            let named = "(?<![\\w-])(\(NSRegularExpression.escapedPattern(for: name))|\(NSRegularExpression.escapedPattern(for: bare)))"
            return !others.contains { $0.range(of: named, options: .regularExpression) != nil }
        }
        report.findings = report.findings.map {
            guard $0.line > 0, $0.level != .note, unused.contains($0.file) else { return $0 }
            return Finding(level: .note, title: "Only in a test: \($0.title)", file: $0.file, line: $0.line, text: $0.text, isSample: $0.isSample)
        }
    }
    report.findings.sort { ($0.level.rawValue, $0.title, $0.file) < ($1.level.rawValue, $1.title, $1.file) }
    return report
}
