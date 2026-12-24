import Foundation

/// An AI app or coding tool that Shed knows. The same list finds installed ones and offers new ones.
struct Harness {
    /// Where it comes from. Homebrew casks download from the maker and check the file's fingerprint;
    /// npm packages are published by the maker.
    enum Package: Equatable { case cask(String), formula(String), npm(String) }

    let name: String, group: String, about: String, site: String
    var cli = "", command: Package?
    var app = "", cask = ""
}

let harnesses: [Harness] = {
    let agent = "Coding agents", ide = "Editors", chat = "Assistants", space = "Workspaces and terminals", local = "Local models", basics = "Essentials"
    func jetbrains(_ name: String, _ about: String, _ page: String, _ cask: String, app: String? = nil) -> Harness {
        Harness(name: name, group: ide, about: about, site: "https://www.jetbrains.com/\(page)/", app: app ?? name, cask: cask)
    }
    return [
        Harness(name: "Claude Code", group: agent, about: "Anthropic's coding agent for the terminal.", site: "https://claude.com/product/claude-code", cli: "claude", command: .cask("claude-code")),
        Harness(name: "Codex", group: agent, about: "OpenAI's coding agent for the terminal. Its Mac app is now part of ChatGPT.", site: "https://github.com/openai/codex", cli: "codex", command: .cask("codex"), app: "Codex"),
        Harness(name: "Cursor", group: agent, about: "Cursor's coding agent for the terminal. Get the editor from its website.", site: "https://cursor.com/download", cli: "cursor-agent", command: .cask("cursor-cli"), app: "Cursor"),
        Harness(name: "OpenCode", group: agent, about: "Open source coding agent that works with any model.", site: "https://opencode.ai", cli: "opencode", command: .formula("opencode"), app: "OpenCode", cask: "opencode-desktop"),
        Harness(name: "Antigravity", group: agent, about: "Google's coding agent, as a Mac app and for the terminal. It replaced Gemini CLI.", site: "https://antigravity.google", cli: "agy", command: .cask("antigravity-cli"), app: "Antigravity", cask: "antigravity"),
        Harness(name: "Gemini CLI", group: agent, about: "Google's older coding agent for the terminal. Antigravity replaced it.", site: "https://geminicli.com", cli: "gemini"), // Homebrew calls it unsupported. Only found, not offered.
        Harness(name: "Copilot", group: agent, about: "GitHub's coding agent for the terminal.", site: "https://github.com/features/copilot/cli", cli: "copilot", command: .cask("copilot-cli")),
        Harness(name: "Devin", group: agent, about: "Editor with a command center for agents (formerly Windsurf), and an agent for the terminal.", site: "https://devin.ai/desktop", cli: "devin", command: .cask("devin-cli"), app: "Devin", cask: "devin-desktop"),
        Harness(name: "Grok Build", group: agent, about: "xAI's coding agent for the terminal.", site: "https://grok.com/product/build", cli: "grok", command: .cask("grok-build")),
        Harness(name: "Kimi Code", group: agent, about: "Moonshot's coding agent for the terminal.", site: "https://github.com/MoonshotAI/kimi-code", cli: "kimi", command: .npm("@moonshot-ai/kimi-code")),
        Harness(name: "Amp", group: agent, about: "Coding agent by Sourcegraph's Amp team.", site: "https://ampcode.com", cli: "amp", command: .npm("@sourcegraph/amp"), app: "Amp", cask: "amp-app"),
        Harness(name: "Droid", group: agent, about: "Factory's coding agent.", site: "https://www.factory.ai", cli: "droid", command: .cask("droid"), app: "Factory", cask: "factory"),
        Harness(name: "Goose", group: agent, about: "Block's open source agent.", site: "https://block.github.io/goose/", cli: "goose", command: .formula("block-goose-cli"), app: "Goose", cask: "block-goose"),
        Harness(name: "Junie", group: agent, about: "JetBrains' coding agent for the terminal.", site: "https://junie.jetbrains.com", cli: "junie", command: .cask("junie")),
        Harness(name: "Auggie", group: agent, about: "Augment's coding agent for the terminal.", site: "https://www.augmentcode.com", cli: "auggie", command: .npm("@augmentcode/auggie")),
        Harness(name: "CodeMie", group: agent, about: "EPAM's launcher for coding agents.", site: "https://github.com/codemie-ai/codemie-code", cli: "codemie", command: .npm("@codemieai/code")),
        Harness(name: "Cline", group: agent, about: "Open source coding agent.", site: "https://cline.bot", app: "Cline", cask: "cline-app"),
        Harness(name: "Qwen Code", group: agent, about: "Alibaba's coding agent for the terminal.", site: "https://github.com/QwenLM/qwen-code", cli: "qwen", command: .formula("qwen-code")),
        Harness(name: "Mistral Vibe", group: agent, about: "Mistral's chat and coding agent.", site: "https://mistral.ai/products/vibe/", app: "Vibe", cask: "mistral-vibe-app"),
        Harness(name: "DeepSeek Harness", group: agent, about: "DeepSeek's agent for the Mac.", site: "https://www.deepseek.com/harness/", app: "DeepSeek Harness", cask: "deepseek-harness"),
        Harness(name: "Pi", group: agent, about: "Small open source coding agent.", site: "https://github.com/earendil-works/pi", cli: "pi", command: .npm("@earendil-works/pi-coding-agent")),
        Harness(name: "Aider", group: agent, about: "Open source pair programmer for the terminal.", site: "https://aider.chat", cli: "aider", command: .formula("aider")),

        Harness(name: "Claude", group: chat, about: "Anthropic's app for the Mac.", site: "https://claude.com/download", app: "Claude", cask: "claude"),
        Harness(name: "ChatGPT", group: chat, about: "OpenAI's app for the Mac, with Codex inside.", site: "https://chatgpt.com", app: "ChatGPT", cask: "chatgpt"),
        Harness(name: "Gemini", group: chat, about: "Google's app for the Mac.", site: "https://gemini.google/", app: "Gemini", cask: "google-gemini"),
        Harness(name: "Grok Bot", group: chat, about: "xAI's AI teammates that work across your apps.", site: "https://x.ai/bot", app: "Grok Bot", cask: "grok-bot"),

        Harness(name: "VS Code", group: ide, about: "Microsoft's code editor.", site: "https://code.visualstudio.com", app: "Visual Studio Code", cask: "visual-studio-code"),
        Harness(name: "VSCodium", group: ide, about: "VS Code without Microsoft's branding and tracking.", site: "https://vscodium.com", app: "VSCodium", cask: "vscodium"),
        Harness(name: "Zed", group: ide, about: "Fast editor with built-in agents.", site: "https://zed.dev", app: "Zed", cask: "zed"),
        Harness(name: "Kiro", group: ide, about: "Amazon's editor that works from specs.", site: "https://kiro.dev", cli: "kiro-cli", command: .cask("kiro-cli"), app: "Kiro", cask: "kiro"),
        Harness(name: "Antigravity IDE", group: ide, about: "Google's editor with agents.", site: "https://antigravity.google", app: "Antigravity IDE", cask: "antigravity-ide"),
        Harness(name: "Trae", group: ide, about: "ByteDance's AI editor.", site: "https://www.trae.ai", app: "Trae", cask: "trae"),
        jetbrains("JetBrains Toolbox", "Installs and updates all JetBrains editors.", "toolbox-app", "jetbrains-toolbox"),
        jetbrains("IntelliJ IDEA", "JetBrains editor for Java and Kotlin.", "idea", "intellij-idea"),
        jetbrains("WebStorm", "JetBrains editor for JavaScript and TypeScript.", "webstorm", "webstorm"),
        jetbrains("PyCharm", "JetBrains editor for Python.", "pycharm", "pycharm"),
        jetbrains("GoLand", "JetBrains editor for Go.", "go", "goland"),
        jetbrains("PhpStorm", "JetBrains editor for PHP.", "phpstorm", "phpstorm"),
        jetbrains("Rider", "JetBrains editor for .NET and games.", "rider", "rider"),
        jetbrains("RubyMine", "JetBrains editor for Ruby.", "ruby", "rubymine"),
        jetbrains("CLion", "JetBrains editor for C and C++.", "clion", "clion"),
        Harness(name: "Android Studio", group: ide, about: "Google's editor for Android apps.", site: "https://developer.android.com/studio", app: "Android Studio", cask: "android-studio"),
        Harness(name: "Windsurf", group: ide, about: "", site: "", app: "Windsurf"), // Now Devin. Only found, not offered.

        Harness(name: "T3 Code", group: space, about: "One simple window for Codex, Claude and other agents.", site: "https://t3.codes", app: "T3 Code (Beta)", cask: "t3-code"),
        Harness(name: "T3 Code Nightly", group: space, about: "T3 Code with the newest changes every night.", site: "https://t3.codes", app: "T3 Code (Nightly)", cask: "t3-code@nightly"),
        Harness(name: "cmux", group: space, about: "Terminal with tabs and alerts for agents.", site: "https://www.cmux.dev", app: "cmux", cask: "cmux"),
        Harness(name: "Conductor", group: space, about: "Runs many Claude Code and Codex sessions side by side.", site: "https://conductor.build", app: "Conductor", cask: "conductor"),
        Harness(name: "JetBrains Air", group: space, about: "JetBrains' workspace for agents.", site: "https://air.dev", app: "Air", cask: "jetbrains-air"),
        Harness(name: "Warp", group: space, about: "Terminal with a built-in agent.", site: "https://www.warp.dev", app: "Warp", cask: "warp"),
        Harness(name: "Ghostty", group: space, about: "Fast native terminal.", site: "https://ghostty.org", app: "Ghostty", cask: "ghostty"),

        Harness(name: "LM Studio", group: local, about: "Runs open models on your Mac.", site: "https://lmstudio.ai", app: "LM Studio", cask: "lm-studio"),
        Harness(name: "Ollama", group: local, about: "Runs open models on your Mac, for other tools to use.", site: "https://ollama.com", app: "Ollama", cask: "ollama-app"),

        // Not AI, but AI tools lean on them. Offered and detected, never listed for removal: other programs need them too.
        Harness(name: "Homebrew", group: basics, about: "Installs and updates command line tools and apps. Shed uses it for most installs here.", site: "https://brew.sh", cli: "brew"),
        Harness(name: "Node.js and npm", group: basics, about: "Runs JavaScript tools and most MCP servers. Comes with npm and npx.", site: "https://nodejs.org", cli: "node", command: .formula("node")),
        Harness(name: "pnpm", group: basics, about: "Faster npm that shares packages between projects.", site: "https://pnpm.io", cli: "pnpm", command: .formula("pnpm")),
        Harness(name: "Bun", group: basics, about: "Fast JavaScript runtime and package manager in one.", site: "https://bun.com", cli: "bun", command: .formula("bun")),
        Harness(name: "Deno", group: basics, about: "JavaScript and TypeScript runtime that asks before it touches your files.", site: "https://deno.com", cli: "deno", command: .formula("deno")),
        Harness(name: "uv", group: basics, about: "Fast Python package manager. Its uvx runs most Python MCP servers.", site: "https://docs.astral.sh/uv/", cli: "uv", command: .formula("uv")),
        Harness(name: "Python", group: basics, about: "Runs the scripts many skills come with.", site: "https://www.python.org", cli: "python3", command: .formula("python@3.14")),
        Harness(name: "Git", group: basics, about: "Keeps the history of your code. Agents use it for commits and worktrees.", site: "https://git-scm.com", cli: "git", command: .formula("git")),
        Harness(name: "GitHub CLI", group: basics, about: "Lets agents work with pull requests and issues. Shed uses it to see what is merged.", site: "https://cli.github.com", cli: "gh", command: .formula("gh")),
        Harness(name: "GitLab CLI", group: basics, about: "Lets agents work with GitLab merge requests, issues and pipelines.", site: "https://gitlab.com/gitlab-org/cli", cli: "glab", command: .formula("glab")),
        Harness(name: "RTK", group: basics, about: "Rust Token Killer. Shortens command output before the AI reads it, to save tokens.", site: "https://www.rtk-ai.app", cli: "rtk", command: .formula("rtk")),
        Harness(name: "CodeGraph", group: basics, about: "Map of your code that agents can ask, so they read fewer files.", site: "https://github.com/colbymchenry/codegraph", cli: "codegraph", command: .npm("@colbymchenry/codegraph")),
        Harness(name: "ripgrep", group: basics, about: "Fast search through code. Many agents use it.", site: "https://github.com/BurntSushi/ripgrep", cli: "rg", command: .formula("ripgrep")),
        Harness(name: "fd", group: basics, about: "Finds files fast.", site: "https://github.com/sharkdp/fd", cli: "fd", command: .formula("fd")),
        Harness(name: "jq", group: basics, about: "Reads and changes JSON in the terminal.", site: "https://jqlang.org", cli: "jq", command: .formula("jq")),
        Harness(name: "ast-grep", group: basics, about: "Searches and rewrites code by its structure, not its text.", site: "https://ast-grep.github.io", cli: "ast-grep", command: .formula("ast-grep")),
        Harness(name: "fzf", group: basics, about: "Pick from any list by typing a few letters.", site: "https://junegunn.github.io/fzf/", cli: "fzf", command: .formula("fzf")),
        Harness(name: "tmux", group: basics, about: "Keeps terminal sessions running, handy for long agent runs.", site: "https://github.com/tmux/tmux", cli: "tmux", command: .formula("tmux")),
        Harness(name: "mise", group: basics, about: "Installs and switches versions of Node, Python and other languages.", site: "https://mise.jdx.dev", cli: "mise", command: .formula("mise")),
        Harness(name: "FFmpeg", group: basics, about: "Converts and edits video and audio.", site: "https://ffmpeg.org", cli: "ffmpeg", command: .formula("ffmpeg")),
        Harness(name: "OrbStack", group: basics, about: "Light way to run Docker containers and Linux on a Mac.", site: "https://orbstack.dev", app: "OrbStack", cask: "orbstack"),
        Harness(name: "Docker Desktop", group: basics, about: "Runs containers, which some MCP servers come in.", site: "https://www.docker.com/products/docker-desktop/", app: "Docker", cask: "docker-desktop"),
    ]
}()

extension Harness {
    var isEssential: Bool { group == "Essentials" }

    /// Where a tool is on this Mac. AI Tools has more on the AI ones, so this is only used for essentials.
    var place: String? {
        if !app.isEmpty { return files.fileExists(atPath: "/Applications/\(app).app") ? "/Applications/\(app).app" : nil }
        // Apple's git and python3 in /usr/bin only ask to install the developer tools, the real ones sit elsewhere.
        let apple = ["git", "python3"].contains(cli) ? ["/Library/Developer/CommandLineTools/usr/bin", "/Applications/Xcode.app/Contents/Developer/usr/bin"] : ["/usr/bin"]
        return commands(cli).first ?? (nvmFolders + apple).map { "\($0)/\(cli)" }.first(where: files.isExecutableFile)
    }

    /// What can be installed: "Mac app", "Command", both or none.
    var parts: [String: Package] {
        var parts: [String: Package] = [:]
        if !cask.isEmpty { parts["Mac app"] = .cask(cask) }
        if let command { parts["Command"] = command }
        return parts
    }
}

func harnessOffers() -> [Offer] {
    var counts: [String: Int] = [:]
    for (kind, key) in [("cask-install/homebrew-cask", "cask"), ("install/homebrew-core", "formula")] {
        let root = download("https://formulae.brew.sh/api/analytics/\(kind)/90d.json").flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        for (name, value) in root?["formulae"] as? [String: [[String: Any]]] ?? [:] {
            counts["\(key) \(name)"] = (value.first { $0[key] as? String == name }?["count"] as? String).flatMap { Int($0.replacingOccurrences(of: ",", with: "")) }
        }
    }
    return harnesses.filter { !$0.parts.isEmpty || $0.isEssential }.map { harness in
        let installs = harness.parts.values.compactMap { part -> Int? in
            switch part {
            case .cask(let name): counts["cask \(name)"]
            case .formula(let name): counts["formula \(name)"]
            case .npm: nil
            }
        }
        var offer = Offer(kind: .harness, name: harness.name, summary: harness.about, market: harness.group, source: .harness(harness), key: harness.name)
        offer.installs = installs.isEmpty ? nil : installs.reduce(0, +)
        offer.website = harness.site
        return offer
    }
}

extension Harness.Package {
    var command: String {
        switch self {
        case .cask(let name): "brew install --cask \(name)"
        case .formula(let name): "brew install \(name)"
        case .npm(let name): "npm install -g \(name)"
        }
    }

    /// Who the file comes from, asked fresh so it is true today.
    func origin() -> (version: String?, host: String?, isChecked: Bool) {
        switch self {
        case .cask(let name):
            let cask = downloadJSON("https://formulae.brew.sh/api/cask/\(name).json")
            return ((cask?["version"] as? String)?.components(separatedBy: ",")[0], (cask?["url"] as? String).flatMap(URL.init(string:))?.host, cask?["sha256"] as? String != "no_check")
        case .formula(let name): return (latestFormula(name), "Homebrew", true)
        case .npm(let name): return (latestNPM(name), "registry.npmjs.org", true)
        }
    }

    func install() -> String? {
        switch self {
        case .cask(let name), .formula(let name):
            guard let brew = brewPath else { return "Homebrew is not installed. Get it from brew.sh, or use the app's website." }
            let isCask = self == .cask(name)
            // Homebrew skips apps it still remembers, even when the app itself is in the Trash.
            let isKnown = isDirectory("\((brew as NSString).deletingLastPathComponent)/../\(isCask ? "Caskroom" : "Cellar")/\(name)")
            return change([brew, isKnown ? "reinstall" : "install", isCask ? "--cask" : "--formula", name], timeout: 1800)
        case .npm(let name):
            guard let npm = commands("npm").first ?? nvmFolders.map({ "\($0)/npm" }).first(where: files.isExecutableFile) else { return "npm is not installed. Install Node.js first." }
            // npm is a node script, so node has to be on PATH.
            return change(["/usr/bin/env", "PATH=\((npm as NSString).deletingLastPathComponent):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", npm, "install", "-g", name], timeout: 600)
        }
    }
}

/// Node versions installed with nvm, newest first.
var nvmFolders: [String] {
    let root = "\(home)/.nvm/versions/node"
    return names(root).sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { "\(root)/\($0)/bin" }
}

var brewPath: String? { ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: files.isExecutableFile) }
