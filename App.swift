import SwiftUI

@main
enum Main {
    static func main() {
        switch CommandLine.arguments.dropFirst().first {
        case "cli": exit(CLI.run(Array(CommandLine.arguments.dropFirst(2))))
        case "--clean": AutoClean.clean()
        case "--self-test": selfTest()
        case "--list":
            for item in scan() {
                print(isAutoCleanable(item) ? "AUTO" : item.group.rawValue,
                      "frees \(bytes(item.usage.frees)) of \(bytes(item.usage.size))", item.name, item.detail, item.verdict.text, separator: " | ")
            }
        case "--tools":
            for tool in scanTools() {
                print(tool.kind.rawValue, tool.name, tool.summary.prefix(60),
                      tool.installs.map { "\($0.owner)\($0.enabled ? "" : " off")\($0.remove == nil ? "" : " removable")\($0.note.map { " (\($0))" } ?? "")" }.joined(separator: ", "), separator: " | ")
            }
        case "--icon": MainActor.assumeIsolated { writeIcon(to: CommandLine.arguments.last!) }
        case "--details": // Versions and sign-in state, without the private values.
            for tool in scanTools() where tool.kind == .harness {
                for install in tool.installs {
                    let version = install.version?()
                    print(tool.name, install.owner, version?.installed ?? "?", "latest \(version?.latest ?? "?")", version?.hasUpdate.map { $0 ? "UPDATE" : "ok" } ?? "?", install.updateCommand ?? "-", separator: " | ")
                }
                print("  ", account(tool.name).map { "signed in: \($0.signedIn), " + $0.facts.map { $0.secret ? "\($0.label): hidden" : "\($0.label): \($0.value)" }.joined(separator: ", ") } ?? "login not visible")
            }
        case "--chatgpt-catalog": printChatGPTCatalog(CommandLine.arguments.last!)
        case "--stores": // What each store offers.
            for (kind, offers) in [("plugins", combined([ownPlugins(fresh: false), cursorPlugins(fresh: false), geminiExtensions(fresh: false)] + storeRepos.map { repoPlugins($0.0, format: $0.1, store: $0.2, fresh: false) })), ("connectors", combined([officialConnectors, claudeStore(fresh: false).connectors, githubServers(fresh: false)]))] {
                for (store, list) in storeOrder(offers) { print(kind, store, list.count, "logos \(list.count { $0.logo != nil })", "first: \(sorted(list, by: .popular).prefix(6).map(\.title).joined(separator: ", "))", separator: " | ") }
            }
        case "--inspect": // The safety check for one folder.
            let report = inspect(CommandLine.arguments.last!)
            print(report.verdict, report.filesRead, report.unread)
            report.findings.forEach { print("   ", $0.level, $0.title, "\($0.file):\($0.line)", $0.text.prefix(120)) }
        default: ShedApp.main()
        }
    }
}

struct ShedApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @State private var cleanup = CleanupModel()
    @State private var tools = ToolsModel()
    @State private var market = MarketModel()
    @AppStorage("menuBar") private var showsMenu = true

    var body: some Scene {
        Window("Shed", id: "main") { RootView(cleanup: cleanup, tools: tools, market: market) }
            .defaultSize(width: 1180, height: 780)
        MenuBarExtra(isInserted: $showsMenu) { MenuView(model: cleanup) } label: { MenuLabel(model: cleanup) }
            .menuBarExtraStyle(.window)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["menuBar": true])
        // Opened at login, only the menu bar is wanted.
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            DispatchQueue.main.async { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.close() }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !UserDefaults.standard.bool(forKey: "menuBar") }
}

enum Page: Hashable {
    enum Clean: String, CaseIterable { case worktrees = "Worktrees", builds = "Build Folders", dev = "Dev Tools", temp = "Temp Folders", data = "AI App Data" }
    case overview, check, clean(Clean), history, installed(Tool.Kind), market(Tool.Kind), settings

    var title: String {
        switch self {
        case .overview: "Overview"
        case .check: "Check-up"
        case .clean(let page): page.rawValue
        case .history: "History"
        case .installed(let kind), .market(let kind): kind.title
        case .settings: "Settings"
        }
    }
    /// A drawing from Icons/line-….
    var symbol: String {
        switch self {
        case .overview: "gauge"
        case .check: "shield"
        case .clean(let page): switch page { case .worktrees: "branch"; case .builds: "hammer"; case .dev: "wrench"; case .temp: "clock"; case .data: "folder" }
        case .history: "hist"
        case .installed(let kind), .market(let kind): kind.symbol
        case .settings: "gear"
        }
    }
}

/// Shed's own line icons. Each has one color everywhere, so a kind of thing is recognized before its name is read.
struct LineIcon: View {
    let name: String
    var size: CGFloat = 18
    @Environment(\.backgroundProminence) private var prominence

    static let colors: [String: Color] = {
        func color(_ hex: Int, dark: Int) -> Color {
            func shade(_ value: Int) -> NSColor { NSColor(srgbRed: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255, alpha: 1) }
            return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? shade(dark) : shade(hex) })
        }
        let pink = color(0xD9327A, dark: 0xF45C9C), green = color(0x21924A, dark: 0x5FCB7C), purple = color(0x7E4BD6, dark: 0xAE82F5), orange = color(0xC96A0C, dark: 0xF5A04E)
        let teal = color(0x14867C, dark: 0x66C7BE), yellow = color(0x9C7A08, dark: 0xEBC55C), blue = color(0x2470D8, dark: 0x62A5F7)
        return ["gauge": pink, "shield": green, "branch": purple, "hammer": orange, "wrench": teal, "clock": yellow, "folder": blue, "app": blue, "net": teal, "book": orange, "user": purple, "puzzle": pink, "hook": yellow, "phone": blue, "down": teal]
    }()

    var body: some View {
        if let image = BrandIcon.image("line-\(name)") {
            Image(nsImage: image).resizable().scaledToFit().foregroundStyle(prominence == .increased ? .white : Self.colors[name] ?? .secondary).frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

struct RootView: View {
    let cleanup: CleanupModel, tools: ToolsModel, market: MarketModel
    @State private var page = Page.overview

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { page }, set: { if let next = $0 { page = next } } as (Page?) -> Void)) {
                row(.overview)
                row(.check, count: tools.checkup.map { $0.updates.count + $0.flags.count })
                Section("Clean Up") {
                    ForEach(Page.Clean.allCases, id: \.self) { row(.clean($0), text: cleanup.sizes[$0]) }
                    row(.history)
                }
                Section("Installed") { ForEach([Tool.Kind.harness, .plugin, .skill, .mcp, .agent, .hook], id: \.self) { row(.installed($0), count: tools.pages[$0]?.tools.count) } }
                Section("Marketplace") { ForEach([Tool.Kind.plugin, .skill, .mcp, .harness], id: \.self) { row(.market($0)) } }
                Section { row(.settings) }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 10) {
                    LiveShed(isWorking: cleanup.busy != nil || !cleanup.stages.isEmpty || tools.busy || !tools.stages.isEmpty || tools.isChecking || market.busy != nil || !market.loading.isEmpty).frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Shed").font(.headline)
                        Text("\(bytes(cleanup.free)) free").font(.caption).foregroundStyle(cleanup.isLow ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).monospacedDigit()
                    }
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown")")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 8)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            detail.id(page).navigationTitle(page.title).frame(minWidth: 640, minHeight: 480)
        }
        .task { await cleanup.refresh() }
        .task { await tools.refresh(); await tools.check(); await tools.findLogos() }
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case .overview: Overview(model: cleanup, tools: tools) { page = $0 }
        case .check: CheckView(model: tools)
        case .clean(let clean): CleanupView(model: cleanup, page: clean)
        case .history: HistoryView(model: cleanup)
        case .installed(let kind): InstalledView(model: tools, kind: kind) { page = .market(kind == .agent || kind == .hook ? .plugin : kind) }
        case .market(let kind): MarketView(model: market, tools: tools, kind: kind) { page = .market($0) }
        case .settings: SettingsView(model: cleanup, tools: tools)
        }
    }

    private func row(_ page: Page, count: Int? = nil, text: String? = nil) -> some View {
        Label { Text(page.title) } icon: { LineIcon(name: page.symbol) }.badge(text.map { Text($0).monospacedDigit() } ?? count.flatMap { $0 > 0 ? Text("\($0)").monospacedDigit() : nil }).tag(page)
    }
}

// MARK: Shared pieces

extension View {
    /// Keeps content in a readable column in the middle of a wide window.
    func centeredColumn() -> some View {
        frame(maxWidth: 820).padding(.horizontal, 20).frame(maxWidth: .infinity)
    }

    func messageAlert(_ message: Binding<String?>) -> some View {
        alert("Result", isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK") {}
        } message: { Text(message.wrappedValue ?? "") }
    }
}

/// A brand logo from Icons/, the icon of an installed Mac app, or an SF Symbol.
struct BrandIcon: View {
    let name: String
    var fallback = "shippingbox"
    var size: CGFloat = 18

    /// First match wins. "app:" uses the icon of an installed app.
    private static let brands: [(String, String)] = [
        ("node.js", "nodejs-color"), ("rtk", "rtk-color"), ("codegraph", "codegraph"), ("docker", "docker-color"), ("ffmpeg", "ffmpeg-color"), ("claude code", "claudecode-color"), ("claude", "claude-color"), ("openai", "openai"), ("codex", "codex-color"),
        ("chatgpt", "openai"), ("vs code", "vscode-color"), ("cursor", "cursor"), ("gemini", "gemini-color"), ("antigravity", "antigravity-color"),
        ("opencode", "opencode"), ("codemie", "codemie-color"), ("auggie", "auggie"), ("kimi", "kimi"), ("grok bot", "grokbot-color"), ("grok", "grok"), ("windsurf", "windsurf"), ("copilot", "githubcopilot"),
        ("devin", "devin-color"), ("goose", "goose"), ("t3", "app:T3 Code (Nightly)"), ("cmux", "app:cmux"), ("zed", "app:Zed"),
        ("ardia", "app:Ardia"), ("cua-driver", "app:CuaDriver"), ("huggingface", "huggingface-color"), ("hugging face", "huggingface-color"), ("hf-mcp", "huggingface-color"),
        ("coderabbit", "coderabbit-color"), ("convex", "convex-color"), ("turborepo", "turborepo-color"), ("pnpm", "pnpm-color"), ("npm", "npm-color"),
        ("homebrew", "homebrew-color"), ("gradle", "gradle"), ("rust toolchains", "rust"), ("android sdk", "android-color"), ("android emulator", "android-color"), ("uv cache", "uv-color"), ("expo", "expo"), ("linear", "linear-color"), ("atlassian", "atlassian-color"),
        ("gitlab", "gitlab-color"), ("github", "github"), ("vercel", "vercel"), ("sentry", "sentry"), ("figma", "figma-color"),
        ("vscodium", "vscodium-color"), ("jetbrains", "jetbrains-color"), ("intellij", "intellij-color"), ("webstorm", "webstorm-color"),
        ("pycharm", "pycharm-color"), ("goland", "goland-color"), ("phpstorm", "phpstorm-color"), ("rubymine", "rubymine-color"), ("clion", "clion-color"),
        ("android studio", "androidstudio-color"), ("ghostty", "ghostty"), ("ollama", "ollama"), ("lm studio", "lmstudio"), ("mistral", "mistral-color"),
        ("deepseek", "deepseek-color"), ("qwen", "qwen-color"),
        ("mcp", "mcp"),
    ]
    /// Whole-name matches: words too short to search for, and the git icons.
    private static let exact = ["cargo": "rust", "pip": "python-color", "mise": "mise-color", "jq": "jq", "fd": "fd-color", "fzf": "fzf-color", "ast-grep": "astgrep", "orbstack": "orbstack-color", "aider": "aider-color", "droid": "droid-color",
                                "conductor": "conductor-color", "git": "git-color", "python": "python-color", "bun": "bun-color", "deno": "deno", "uv": "uv-color", "tmux": "tmux-color", "amp": "amp-color", "junie": "junie-color", "kiro": "kiro-color", "warp": "warp", "trae": "trae-color", "cline": "cline", "rider": "rider-color",
                                 "pi": "pi", "git-merge": "git-merge", "git-branch": "git-branch",
                                "git-pull-request": "git-pull-request", "git-pull-request-closed": "git-pull-request-closed"]
    @MainActor private static var cache: [String: NSImage] = [:]
    /// What a name leads to. Lists ask for the same few names thousands of times.
    @MainActor private static var known: [String: NSImage?] = [:]

    @MainActor static func image(_ name: String) -> NSImage? {
        if let image = known[name] { return image }
        let image = find(name)
        known[name] = image
        return image
    }

    @MainActor private static func find(_ name: String) -> NSImage? {
        let key = name.lowercased()
        if key.hasPrefix("line-") { return load(key) }
        // Apps without a logo here still have their own icon once they are installed.
        guard let asset = exact[key] ?? brands.first(where: { key.contains($0.0) })?.1
            ?? harnesses.first(where: { $0.name.lowercased() == key && !$0.app.isEmpty }).map({ "app:\($0.app)" }) else { return nil }
        return load(asset)
    }

    @MainActor private static func load(_ asset: String) -> NSImage? {
        if let image = cache[asset] { return image }
        let image: NSImage?
        if asset.hasPrefix("app:") {
            image = appIcon("/Applications/\(asset.dropFirst(4)).app")
        } else {
            image = ["svg", "png"].lazy.compactMap { Bundle.main.url(forResource: asset, withExtension: $0, subdirectory: "Icons") }.first.flatMap(NSImage.init(contentsOf:)).flatMap(Logos.small)
            image?.isTemplate = !asset.hasSuffix("-color") // One-color logos follow the text color, so they work in dark mode.
        }
        cache[asset] = image
        return image
    }

    var body: some View {
        Group {
            if let image = Self.image(name) {
                // Mac app icons have empty space around them.
                Image(nsImage: image).resizable().scaledToFit().scaleEffect(image.representations.count > 1 ? 1.2 : 1)
                    .clipShape(.rect(cornerRadius: image.representations.count > 1 ? size * 0.24 : 0))
            }
            else if Self.image("line-\(fallback)") != nil { LineIcon(name: fallback, size: size * 0.92) }
            else { Image(systemName: name == "ripgrep" ? "text.magnifyingglass" : fallback).resizable().scaledToFit().foregroundStyle(.secondary).padding(size * 0.08) }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct Card<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let items: Data
    @ViewBuilder let row: (Data.Element) -> Row

    var body: some View {
        if !items.isEmpty {
            Group {
                // Rows made up front scroll twice as smoothly. Hundreds of them would make the page slow to open.
                if items.count <= 40 { VStack(spacing: 0) { rows } } else { LazyVStack(spacing: 0) { rows } }
            }
            // Not a clip: that draws the whole card again at every step of a scroll.
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
        }
    }

    private var rows: some View {
        ForEach(items) { item in
            if item.id != items.first?.id { Divider() }
            row(item)
        }
    }
}

/// Content with an info icon that opens an explanation on hover or click. System tooltips (.help) did not show up reliably here.
struct Explained<Content: View>: View {
    let text: String
    @ViewBuilder let content: Content
    @State private var isShown = false

    var body: some View {
        Button { isShown = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "info.circle").font(.caption).foregroundStyle(.secondary)
                content
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).pointerStyle(.link)
        .onHover { isShown = $0 }
        .popover(isPresented: $isShown, arrowEdge: .top) {
            Text(text).font(.callout).frame(width: 260, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(12)
        }
        .accessibilityHint(text)
    }
}

struct Loading: View {
    let text: String
    var body: some View {
        VStack(spacing: 12) { ProgressView().controlSize(.small); Text(text).foregroundStyle(.secondary) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
