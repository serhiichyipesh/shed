import SwiftUI

extension Tool.Kind {
    var symbol: String {
        switch self {
        case .harness: "app"
        case .mcp: "net"
        case .skill: "book"
        case .agent: "user"
        case .plugin: "puzzle"
        case .hook: "hook"
        }
    }
}

extension Tool {
    var title: String { kind == .plugin ? name.components(separatedBy: "@")[0] : name }
    /// Plugins that come with an app have no logo of their own.
    var iconName: String { name.hasSuffix("@builtin") ? "Claude Code" : name.hasSuffix("@openai-bundled") || name.hasSuffix("@openai-primary-runtime") ? "Codex" : title + (kind == .mcp ? " mcp" : "") }
}

extension Install {
    var symbol: String { owner == "App" ? "macwindow" : owner == "Shared" ? "person.2" : "terminal" }
}

extension View {
    /// Details in a modal over the window. Wide ones have room for files next to the text.
    /// It also shows the result message, because a window cannot show one while a modal covers it.
    func detailModal<Data: Identifiable, Content: View>(_ selected: Binding<Data.ID?>, items: [Data], message: Binding<String?>, isWide: @escaping (Data) -> Bool, @ViewBuilder content: @escaping (Data) -> Content) -> some View {
        modifier(DetailModal(selected: selected, items: items, message: message, isWide: isWide, detail: content))
    }
}

private struct DetailModal<Data: Identifiable, Detail: View>: ViewModifier {
    @Binding var selected: Data.ID?
    let items: [Data]
    @Binding var message: String?
    let isWide: (Data) -> Bool
    @ViewBuilder let detail: (Data) -> Detail
    @State private var window = CGSize(width: 1120, height: 700)
    @State private var clicks: Any?

    func body(content: Content) -> some View {
        let item = items.first { $0.id == selected }
        content
            .onGeometryChange(for: CGSize.self) { let frame = $0.frame(in: .global); return CGSize(width: frame.maxX, height: frame.maxY) } action: { window = $0 }
            .messageAlert(item == nil ? $message : .constant(nil))
            .sheet(item: Binding(get: { item }, set: { if $0 == nil { selected = nil } })) { item in
                detail(item).id(item.id)
                    .frame(width: isWide(item) ? min(window.width - 60, 1180) : 560, height: min(window.height - 50, isWide(item) ? 860 : 500))
                    .overlay(alignment: .topTrailing) {
                        Button("Close", systemImage: "xmark") { selected = nil }
                            .buttonStyle(IconButtonStyle()).keyboardShortcut(.cancelAction).help("Close").padding(12)
                    }
                    .messageAlert($message)
                    .onAppear {
                        // A click next to the modal closes it, unless it is asking something.
                        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                            if let sheet = event.window?.attachedSheet, sheet.attachedSheet == nil, sheet.childWindows?.isEmpty ?? true { selected = nil; return nil }
                            return event
                        }
                    }
                    .onDisappear { if let clicks { NSEvent.removeMonitor(clicks) }; clicks = nil }
            }
    }
}

/// The text of a modal, and its files on the right when it has any.
struct DetailPage<Info: View, Side: View>: View {
    var hasSide = true
    @ViewBuilder let info: Info
    @ViewBuilder let side: Side

    var body: some View {
        HStack(spacing: 0) {
            ScrollView { VStack(alignment: .leading, spacing: 20) { info }.padding(18).frame(maxWidth: .infinity, alignment: .leading) }
                .frame(width: hasSide ? 370 : nil)
            if hasSide {
                Divider()
                side.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .textBackgroundColor))
            }
        }
    }
}

// MARK: Pieces

/// A row with a path and a button to open it.
struct PathRow: View {
    let path: String
    var body: some View {
        HStack {
            Text((path as NSString).abbreviatingWithTildeInPath).font(.caption.monospaced()).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            Spacer()
            OpenButton(path: path)
        }
    }
}

struct FactRow: View {
    let fact: Fact
    @State private var isShown = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(fact.label).foregroundStyle(.secondary)
            Spacer(minLength: 16)
            if fact.secret {
                Button { isShown.toggle() } label: {
                    // The length of the hidden text must not give anything away either.
                    Text(isShown ? fact.value : "hidden until click").blur(radius: isShown ? 0 : 5)
                        .multilineTextAlignment(.trailing).contentShape(.rect)
                }
                .buttonStyle(.plain).pointerStyle(.link)
                .accessibilityLabel(isShown ? fact.value : "\(fact.label) hidden").accessibilityHint(isShown ? "Click to hide" : "Click to show")
            } else {
                Text(fact.value).multilineTextAlignment(.trailing).textSelection(.enabled)
            }
        }
        .font(.callout)
    }
}

struct InfoBox<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 8) { content }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.07), in: .rect(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.1)) }
        }
    }
}

struct DetailHeader: View {
    var offer: Offer?
    let icon: String, symbol: String, title: String, subtitle: String, summary: String
    @State private var showsAll = false
    /// Some skills describe themselves in half a page, which would push the safety check out of sight.
    private var isLong: Bool { summary.count > 220 }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let offer { OfferLogo(offer: offer, size: 48) } else { BrandIcon(name: icon, fallback: symbol, size: 40) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title2.bold()).textSelection(.enabled)
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.trailing, 20)
            if !summary.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(described(summary)).lineLimit(isLong && !showsAll ? 4 : nil).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if isLong { Button(showsAll ? "Show less" : "Show more") { showsAll.toggle() }.buttonStyle(.plain).foregroundStyle(.tint).linkHover() }
                }
            }
        }
    }
}

extension Finding.Level {
    var symbol: String { switch self { case .danger: "exclamationmark.octagon.fill"; case .caution: "exclamationmark.triangle.fill"; case .note: "info.circle" } }
    var tint: Color { switch self { case .danger: .red; case .caution: .orange; case .note: .secondary } }
}

struct SafetyView: View {
    let report: SafetyReport?
    /// The place to show in the files on the right.
    @Binding var spot: Spot?

    var body: some View {
        InfoBox(title: "Safety check") {
            if let report {
                let worst = report.findings.map(\.level.rawValue).min()
                Label(report.verdict, systemImage: worst == 0 ? "exclamationmark.octagon.fill" : worst == 1 ? "exclamationmark.triangle.fill" : "checkmark.shield")
                    .font(.title3.weight(.semibold)).foregroundStyle(worst == 0 ? .red : worst == 1 ? .orange : report.filesRead == 0 ? .secondary : .green)
                VStack(alignment: .leading, spacing: 3) {
                    Label("This is not a 100% guarantee", systemImage: "exclamationmark.triangle.fill").fontWeight(.semibold)
                    Text(report.limits).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.orange.opacity(0.16), in: .rect(cornerRadius: 8))
                ForEach(report.findings.prefix(30)) { finding in
                    Button { spot = Spot(file: finding.file, line: finding.line) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: finding.level.symbol).foregroundStyle(finding.level.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(finding.title).fontWeight(.medium)
                                Text(finding.file + (finding.line > 0 ? ", line \(finding.line)" : "") + (finding.isSample ? ", in sample code" : "")).foregroundStyle(.secondary)
                                if !finding.text.isEmpty { Text(finding.text).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(3) }
                            }
                            .multilineTextAlignment(.leading)
                        }
                        .font(.callout).contentShape(.rect)
                    }
                    .buttonStyle(.plain).linkHover().help("Show this line")
                }
                if report.findings.count > 30 { Text("And \(report.findings.count - 30) more.").font(.caption) }
            } else {
                HStack { ProgressView().controlSize(.small); Text("Reading its files…").foregroundStyle(.secondary) }
            }
        }
    }
}

// MARK: Installed tool

struct ToolDetail: View {
    let tool: Tool
    let model: ToolsModel
    @State private var report: SafetyReport?
    @State private var spot: Spot?

    /// Copies in several apps are usually the same, so the first one is shown.
    private var contents: String? { tool.installs.compactMap(\.contents).first }

    var body: some View {
        DetailPage(hasSide: contents != nil) { info } side: { if let contents { FilesView(root: contents, spot: $spot) } }
    }

    @ViewBuilder private var info: some View {
        DetailHeader(icon: tool.iconName, symbol: tool.kind.symbol, title: tool.title,
                     subtitle: ["App", "Connector (MCP server)", "Skill", "Agent", "Plugin", "Hook"][Tool.Kind.allCases.firstIndex(of: tool.kind)!], summary: tool.kind == .harness ? "" : tool.summary)
        if tool.kind != .harness, tool.kind != .hook { AddToOthers(tool: tool, model: model) }
        if let contents {
            SafetyView(report: report, spot: $spot)
                .task { report = await Task.detached { inspect(contents) }.value }
        }
        if tool.kind == .harness { AccountView(tool: tool) }
        if tool.kind == .skill || tool.kind == .agent {
            InfoBox(title: "Installed in") {
                ForEach(tool.installs.indices, id: \.self) { index in
                    let install = tool.installs[index]
                    HStack(spacing: 8) {
                        BrandIcon(name: install.owner, fallback: install.symbol, size: 16).help(install.owner)
                        if let path = install.path { PathRow(path: path) }
                    }
                    if let note = install.note { Text(note).font(.caption).foregroundStyle(.orange) }
                }
            }
        } else { ForEach(tool.installs.indices, id: \.self) { index in
            let install = tool.installs[index]
            InfoBox(title: tool.kind == .harness ? (install.owner == "App" ? "Mac app" : "Command from \(install.owner)") : install.enabled ? "In \(install.owner)" : "In \(install.owner) (off)") {
                if let note = install.note { Label(note, systemImage: "info.circle").font(.callout).foregroundStyle(.orange) }
                if install.version != nil { VersionView(name: tool.name, install: install, model: model) }
                ForEach(install.facts) { FactRow(fact: $0) }
                if let path = install.path { PathRow(path: path) }
            }
        } }
        if tool.kind == .harness { related }
    }

    @ViewBuilder private var related: some View {
        // "Claude" is the Mac app here, while the skills of "Claude" belong to Claude Code.
        let owner = tool.name == "Claude" ? "Claude app" : tool.name.components(separatedBy: " ")[0]
        let counts = Tool.Kind.allCases.dropFirst().map { kind in
            (kind, model.tools.filter { $0.kind == kind && $0.installs.contains { $0.owner == owner || $0.owner.hasPrefix(owner + " in ") } }.count)
        }.filter { $0.1 > 0 }
        let settings = settingsFolders[tool.name].map { "\(home)/\($0)" }.flatMap { files.fileExists(atPath: $0) ? $0 : nil }
        if !counts.isEmpty || settings != nil {
            InfoBox(title: "Set up in it") {
                ForEach(counts, id: \.0) { kind, count in FactRow(fact: Fact(label: kind.title, value: "\(count)")) }
                if let settings { PathRow(path: settings) }
            }
        }
    }
}

/// A button that asks in which apps, with a checkbox for each.
struct AppPicker: View {
    let title: String, verb: String, apps: [String]
    /// Apps that have it already.
    var owned: [String] = []
    var isRisky = false, isProminent = false
    let note: ([String]) -> String
    let action: ([String]) -> Void
    @State private var isOpen = false
    @State private var picked = Set<String>()

    /// In the order they are listed.
    private var chosen: [String] { apps.filter(picked.contains) }

    var body: some View {
        Group {
            if isProminent { button.buttonStyle(.borderedProminent) } else { button }
        }
        .pointerStyle(.link)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    if apps.count > 1 {
                        row("Select All", isOn: Binding(get: { picked.count == apps.count }, set: { picked = $0 ? Set(apps) : [] })) { EmptyView() }
                        Divider().padding(.vertical, 4)
                    }
                    ForEach(apps, id: \.self) { app in
                        row(app == "Shared" ? "Shared folder (~/.agents)" : app, isOn: Binding(get: { picked.contains(app) }, set: { if $0 { picked.insert(app) } else { picked.remove(app) } })) { icon(app) }
                    }
                    ForEach(Set(owned).subtracting(apps).sorted(), id: \.self) { app in
                        HStack { row(app, isOn: .constant(true)) { icon(app) }; Text("Has it").font(.callout).foregroundStyle(.secondary) }.disabled(true)
                    }
                }
                Divider()
                Text(note(chosen)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(role: isRisky ? .destructive : nil) { isOpen = false; action(chosen) } label: {
                    Text(verb + (picked.count > 1 ? " in \(picked.count) Apps" : "") + (isRisky ? " Anyway" : "")).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(isRisky ? .red : nil).controlSize(.large).pointerStyle(.link).keyboardShortcut(.defaultAction).disabled(picked.isEmpty)
            }
            .padding(14).frame(width: 290)
        }
    }

    private var button: some View {
        Button { picked = apps.count == 1 ? Set(apps) : []; isOpen = true } label: {
            HStack(spacing: 6) { Text(title); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)) }
        }
    }

    private func icon(_ app: String) -> some View {
        BrandIcon(name: app, fallback: app == "Mac app" ? "macwindow" : app == "Command" ? "terminal" : "person.2", size: 18)
    }

    private func row(_ name: String, isOn: Binding<Bool>, @ViewBuilder icon: () -> some View) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 8) { icon(); Text(name).lineLimit(1).truncationMode(.middle) }.frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(.rect)
        }
        .toggleStyle(.checkbox).padding(.horizontal, 6).rowHover()
    }
}

/// Copies a tool to an AI app that does not have it yet.
struct AddToOthers: View {
    let tool: Tool, model: ToolsModel
    /// The same plugin in the other app's marketplace.
    @State private var twins: [Offer] = []

    private var choices: [(app: String, add: @Sendable () -> String?)] {
        let owners = Set(tool.installs.map(\.owner)), name = tool.name, about = tool.summary
        switch tool.kind {
        case .skill:
            guard let folder = tool.installs.compactMap(\.contents).first else { return [] }
            return skillApps().filter { !owners.contains($0) }.map { app in (app, { addSkill(name, from: folder, to: app) }) }
        case .agent:
            guard let file = tool.installs.compactMap(\.contents).first else { return [] }
            return skillApps().filter { agentApps.contains($0) && !owners.contains($0) }.map { app in (app, { addAgent(name, about: about, from: file, to: app) }) }
        case .mcp:
            guard let server = tool.installs.compactMap(\.server).first else { return [] }
            return serverApps(server).filter { !owners.contains($0) }.map { app in (app, { addServer(name, server, to: app) }) }
        case .plugin: return twins.map { twin in (twin.app ?? "", { twin.install(in: twin.app ?? "", folder: nil, keys: [:]) }) }
        case .harness, .hook: return []
        }
    }
    private var note: String {
        switch tool.kind {
        case .mcp: "Copies its settings, keys included. Online servers ask you to sign in again."
        case .agent: "Copies the instructions. Its own model and tool limits stay behind, so the copy may do more than the original."
        case .plugin: "Installs the same plugin from that app's marketplace."
        default: "Makes a copy. Later changes to one do not reach the other."
        }
    }

    var body: some View {
        let choices = choices
        HStack {
            if !choices.isEmpty {
                AppPicker(title: "Add to…", verb: "Add", apps: choices.map(\.app), owned: tool.kind == .plugin ? [] : tool.installs.map(\.owner), note: { _ in note }) { picked in
                    Task { await model.perform(choices.filter { picked.contains($0.app) }.map(\.add)) }
                }
                .disabled(model.busy)
            }
            if model.busy { ProgressView().controlSize(.small) }
        }
        .task {
            guard tool.kind == .plugin else { return }
            let key = tool.name, owners = Set(tool.installs.map(\.owner))
            twins = await Task.detached { scanPlugins().filter { $0.key == key && !owners.contains($0.app ?? "") } }.value
        }
    }
}

struct AccountView: View {
    let tool: Tool
    @State private var state: Account??

    var body: some View {
        InfoBox(title: "Account") {
            switch state {
            case .none: HStack { ProgressView().controlSize(.small); Text("Checking…").foregroundStyle(.secondary) }
            case .some(.none): Text("It keeps its login to itself, so Shed cannot see it.").font(.callout).foregroundStyle(.secondary)
            case .some(.some(let account)):
                Label(account.signedIn ? "Signed in" : "Not signed in", systemImage: account.signedIn ? "checkmark.circle.fill" : "xmark.circle")
                    .foregroundStyle(account.signedIn ? .green : .secondary).fontWeight(.medium)
                ForEach(account.facts) { FactRow(fact: $0) }
                if account.signedIn, !account.facts.contains(where: \.secret) {
                    Text("It does not say which account.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .task { let name = tool.name; state = .some(await Task.detached { account(name) }.value) }
    }
}

struct VersionView: View {
    let name: String, install: Install
    let model: ToolsModel
    @State private var version: Version?
    @State private var confirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FactRow(fact: Fact(label: "Version", value: version.map { $0.installed ?? "Unknown" } ?? "Checking…"))
            HStack {
                switch version?.hasUpdate {
                case true?: Label("\(version?.latest ?? "") is available", systemImage: "arrow.up.circle.fill").foregroundStyle(.orange)
                case false?: Label("Up to date", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case nil: Text(version == nil ? " " : "Could not find the newest version").foregroundStyle(.secondary)
                }
                Spacer()
                if version?.hasUpdate == true {
                    if install.update != nil {
                        Button("Update…") { confirm = true }.pointerStyle(.link).disabled(model.busy)
                    } else {
                        Text("Update it in the app").foregroundStyle(.secondary)
                    }
                }
            }
            .font(.callout)
        }
        .task { await check() }
        .alert("Update \(name)?", isPresented: $confirm) {
            Button("Update") { Task { if let update = install.update { await model.perform([update]); await check() } } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Runs \(install.updateCommand ?? ""). Restart open \(name) sessions afterwards.") }
    }

    private func check() async {
        guard let look = install.version else { return }
        version = await Task.detached { look() }.value
    }
}

// MARK: Marketplace

/// Every list a page of the marketplace is made of.
func offerSources(_ kind: Tool.Kind, fresh: Bool) -> [() -> (offers: [Offer], error: String?)] {
    let added = addedRepos
    switch kind {
    case .plugin:
        return [{
            let error = fresh ? [marketplace("update", "Claude"), marketplace("update", "Codex")].compactMap { $0 }.joined(separator: "\n") : ""
            return (ownPlugins(fresh: fresh), error.isEmpty ? nil : error)
        }, { (cursorPlugins(fresh: fresh), nil) }, { (geminiExtensions(fresh: fresh), nil) }]
            + storeRepos.map { repo, format, store in { (repoPlugins(repo, format: format, store: store, fresh: fresh), nil) } }
            + added.map { repo in { (repoPlugins(repo, store: repo, fresh: fresh), nil) } }
    case .skill: return (officialSkillRepos.keys.sorted() + added).map { repo in { scanSkills(repo, fresh: fresh) } }
    case .mcp: return [{ (officialConnectors, nil) }, { (claudeStore(fresh: fresh).connectors, nil) }, { (githubServers(fresh: fresh), nil) }]
    case .harness: return [{ (harnessOffers(), nil) }]
    case .agent, .hook: return []
    }
}

@MainActor @Observable
final class MarketModel {
    private(set) var offers: [Tool.Kind: [Offer]] = [:]
    var busy: String?
    var message: String?
    /// The store to show first on the next page.
    var wanted: String?
    /// Lists still on their way, by kind. The page fills up while they load.
    private(set) var loading: Set<Tool.Kind> = []
    private var loaded = Set<Tool.Kind>()

    func load(_ kind: Tool.Kind, fresh: Bool = false, force: Bool = false) async {
        guard !loading.contains(kind), fresh || force || !loaded.contains(kind) else { return }
        loading.insert(kind)
        let sources = offerSources(kind, fresh: fresh)
        var results = [[Offer]](repeating: [], count: sources.count), errors: [String] = []
        await withTaskGroup(of: (Int, [Offer], String?).self) { group in
            for (index, source) in sources.enumerated() { group.addTask { let result = source(); return (index, result.offers, result.error) } }
            for await (index, found, error) in group {
                results[index] = found
                if let error { errors.append(error) }
                let lists = results
                offers[kind] = await Task.detached { combined(lists) }.value
            }
        }
        // A repo without skills is fine when it was added for its plugins.
        if !errors.isEmpty { message = errors.joined(separator: "\n") }
        loaded.insert(kind); loading.remove(kind)
    }

    /// Searches everything published to the public registry and puts it in its own store.
    func searchRegistry(_ query: String) async {
        guard busy == nil, !query.isEmpty else { return }
        busy = "Searching the public MCP registry…"
        let found = await Task.detached { searchServers(query) }.value, others = (offers[.mcp] ?? []).filter { $0.market != "MCP registry" }
        offers[.mcp] = await Task.detached { combined([others, found ?? []]) }.value
        if found == nil { message = "The MCP registry did not answer. Check your connection." }
        busy = nil
    }

    /// Adds a GitHub repo and says which page it belongs on.
    func add(_ source: String, on kind: Tool.Kind) async -> Tool.Kind? {
        guard let repo = githubRepo(source) else { message = "Enter a GitHub repo such as owner/repo."; return nil }
        guard !addedRepos.contains(repo), officialSkillRepos[repo] == nil else { message = "\(repo) is already here."; return nil }
        busy = "Reading \(repo)…"
        let (plugins, skills) = await Task.detached { (repoPlugins(repo, store: repo, fresh: true).count, scanSkills(repo, fresh: true)) }.value
        busy = nil
        guard plugins > 0 || !skills.offers.isEmpty else { message = skills.error ?? "\(repo) has no plugins and no skills."; return nil }
        addedRepos.append(repo)
        loaded.subtract([.plugin, .skill])
        let target: Tool.Kind = kind == .skill && !skills.offers.isEmpty || plugins == 0 ? .skill : .plugin
        await load(target)
        return target
    }

    func work(_ text: String, _ action: @escaping @Sendable () -> String?) async -> Bool {
        guard busy == nil else { return false }
        busy = text
        let error = await Task.detached { action() }.value
        busy = nil
        message = error
        return error == nil
    }
}

extension Offer {
    /// Servers and apps have nothing to read before you install them.
    var hasFiles: Bool { kind == .plugin || kind == .skill }
}

/// A logo from the store itself, or the closest one Shed knows.
struct OfferLogo: View {
    let offer: Offer
    var size: CGFloat = 40
    @State private var image: NSImage?

    private var address: String? { offer.logo ?? (BrandIcon.image(offer.title.lowercased().replacing("mcp", with: "")) == nil ? offer.repo.map { "https://github.com/\($0.components(separatedBy: "/")[0]).png?size=160" } : nil) }

    var body: some View {
        Group {
            if let image = image ?? address.flatMap(Logos.known) {
                Image(nsImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: size * 0.22))
            } else {
                BrandIcon(name: offer.title + (offer.kind == .mcp ? " mcp" : ""), fallback: offer.kind.symbol, size: size)
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
        .task(id: address) {
            image = nil
            if let address, Logos.known(address) == nil { image = await Logos.load(address) }
        }
    }
}

struct StoreIcon: View {
    let name: String
    var size: CGFloat = 18
    var body: some View {
        if name == "Microsoft" { OfferLogo(offer: Offer(kind: .plugin, name: name, market: name, logo: "https://github.com/microsoft.png?size=160", source: .unreadable(""), key: name), size: size) }
        else { BrandIcon(name: name, fallback: name == "Official" ? "checkmark.seal" : "square.stack.3d.up", size: size) }
    }
}

struct MarketView: View {
    @Bindable var model: MarketModel
    let tools: ToolsModel
    let kind: Tool.Kind
    /// Goes to another page of the marketplace.
    let go: (Tool.Kind) -> Void
    @State private var store = ""
    @State private var filter = Filter()
    @State private var sorting = Sorting.popular
    @State private var search = ""
    @State private var selected: String?
    @State private var adding = false
    @State private var newSource = ""
    @State private var removing = false
    @State private var page: Listing?
    @State private var limit = 60

    private var offers: [Offer] { model.offers[kind] ?? [] }
    private var isLoading: Bool { model.loading.contains(kind) }
    private var hasSources: Bool { kind == .plugin || kind == .skill }
    private var plural: String { switch kind { case .harness: "apps"; case .mcp: "connectors"; default: kind.rawValue.lowercased() } }
    /// Servers and skills come without dates.
    private var sortings: [Sorting] { page?.hasDates == true ? Sorting.allCases : [.popular, .name] }
    private var installed: Set<String> { tools.installed[kind] ?? [] }
    private func has(_ offer: Offer) -> Bool { !installed.isDisjoint(with: [offer.name, offer.key] + offer.native.values) }

    /// Everything the page depends on.
    private struct Query: Equatable { var kind: Tool.Kind, store: String, filter: Filter, search: String, sorting: Sorting, count: Int, installed: Set<String> }
    private var query: Query { Query(kind: kind, store: store, filter: filter, search: search, sorting: sorting, count: offers.count, installed: installed) }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    searchField
                    if model.busy != nil || isLoading { ProgressView().controlSize(.small) }
                    filterMenu
                    if hasSources { Button("Add Source", systemImage: "plus") { newSource = ""; adding = true }.pointerStyle(.link).popover(isPresented: $adding, arrowEdge: .bottom) { addSource } }
                }
            }
            .centeredColumn().padding(.top, 14).padding(.bottom, 10)
            stores.padding(.bottom, 10)
            Divider()
            if let page, !page.shelves.allSatisfy(\.offers.isEmpty) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 28) { ForEach(page.shelves, content: shelf) }.centeredColumn().padding(.vertical, 20)
                }
                .id("\(store)\(filter.category ?? "")\(sorting)")
            } else if isLoading || page == nil {
                Loading(text: "Loading \(plural)…")
            } else {
                EmptyShed(title: "No matches", text: filter.isOn ? "Some are hidden by the filter." : kind == .mcp ? "Press Return to search all public MCP servers." : "Try another word or store.", isLit: false)
            }
        }
        .toolbar { RefreshButton(isBusy: isLoading) { await model.load(kind, fresh: true) } }
        .task {
            store = model.wanted ?? ""; model.wanted = nil
            await model.load(kind)
        }
        .task(id: query) {
            let query = query, offers = offers
            // While typing, only the last word counts.
            if page != nil, !query.search.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }
            if Task.isCancelled { return }
            let result = await Task.detached { Listing(offers, store: query.store, filter: query.filter, search: query.search, sorting: query.sorting, installed: query.installed) }.value
            if !Task.isCancelled { page = result }
        }
        .onChange(of: [store, search, filter.category ?? "", sorting.rawValue]) { limit = 60 }
        .alert("Remove \(store)?", isPresented: $removing) {
            Button("Remove", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: { Text(addedRepos.contains(store) ? "Shed stops listing it. What you installed from it stays." : "This removes the marketplace from Claude Code. Plugins you installed from it are removed too.") }
        .detailModal($selected, items: offers, message: $model.message, isWide: \.hasFiles) { OfferDetail(offer: $0, model: model, tools: tools) }
    }

    private var searchField: some View {
        SearchField(prompt: "Search \(plural)", text: $search, hint: kind == .mcp ? "Return searches all public servers" : "") { if kind == .mcp { Task { await model.searchRegistry(search) } } }
    }

    /// Every store that has something of this kind.
    private var stores: some View {
        let all = page?.stores ?? []
        return ScrollView(.horizontal) {
            HStack(spacing: 6) {
                if all.count > 1 { chip("", title: "All", count: offers.count) }
                ForEach(all, id: \.name) { chip($0.name, title: $0.name, count: $0.count) }
                if hasSources, !store.isEmpty, canRemove {
                    Button("Remove this source", systemImage: "minus.circle") { removing = true }.buttonStyle(IconButtonStyle()).help("Remove this source")
                }
            }
            .fixedSize().padding(.horizontal, 20)
        }
        .scrollIndicators(.never).frame(maxWidth: 860).frame(height: 32)
    }
    private var canRemove: Bool { addedRepos.contains(store) || offers.contains { $0.store == $0.market && $0.market == store && $0.native["Claude"] != nil } }

    private func chip(_ id: String, title: String, count: Int) -> some View {
        Chip(title: title, count: count, isOn: store == id) { store = id; filter.category = nil } icon: { if !id.isEmpty, kind != .harness { StoreIcon(name: id, size: 16) } }
    }

    @ViewBuilder private func shelf(_ shelf: Shelf) -> some View {
        let isWhole = shelf.offers.count == shelf.count
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let title = shelf.title {
                    if shelf.category == nil, !shelf.store.isEmpty, kind != .harness { StoreIcon(name: shelf.store, size: 18).alignmentGuide(.firstTextBaseline) { $0.height * 0.82 } }
                    Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if !isWhole, !shelf.store.isEmpty { Button("Show all \(shelf.count.formatted())") { store = shelf.store; filter.category = shelf.category }.buttonStyle(.plain).foregroundStyle(.secondary).linkHover() }
                } else {
                    if let category = filter.category {
                        Button { filter.category = nil } label: { Label("All categories", systemImage: "chevron.left") }.buttonStyle(.plain).foregroundStyle(.secondary).linkHover()
                        Text(category).font(.title3.weight(.semibold))
                    }
                    Spacer()
                    Text("\(shelf.count.formatted()) \(shelf.count == 1 ? String(plural.dropLast()) : plural)").foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            let list = shelf.title == nil ? Array(shelf.offers.prefix(limit)) : shelf.offers
            LazyVGrid(columns: twoColumns, spacing: 2) {
                ForEach(list) { offer in
                    row(offer, showsStore: store.isEmpty && shelf.title == nil)
                        .onAppear { if shelf.title == nil, offer.id == list.last?.id, limit < shelf.offers.count { limit += 60 } }
                }
            }
        }
    }

    private func row(_ offer: Offer, showsStore: Bool) -> some View {
        let isInstalled = has(offer), open = { selected = offer.id }
        return Tile(title: offer.title, about: offer.summary.isEmpty ? offer.repo ?? offer.market : offer.summary, isSelected: selected == offer.id, action: open) {
            OfferLogo(offer: offer)
        } badges: {
            if offer.reviewer != nil { Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(.blue).accessibilityLabel("Reviewed") }
            if showsStore, kind != .harness { StoreIcon(name: offer.shelf, size: 12).opacity(0.8).help(offer.shelf) }
        } trailing: {
            Button(action: open) {
                Image(systemName: isInstalled ? "checkmark" : "plus").font(.system(size: 13, weight: .medium)).foregroundStyle(isInstalled ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                    .frame(width: 28, height: 28).background(.primary.opacity(isInstalled ? 0 : 0.07), in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain).accessibilityLabel(isInstalled ? "Installed" : "Not installed")
        }
    }

    private var filterMenu: some View {
        let categories = page?.categories ?? []
        return Menu {
            Picker("Sort by", selection: $sorting) { ForEach(sortings, id: \.self) { Text($0.rawValue) } }.pickerStyle(.inline)
            Divider()
            Toggle("Hide Installed", isOn: $filter.hideInstalled)
            if page?.hasReviews == true { Toggle("Reviewed by Anthropic or a Partner", isOn: $filter.reviewedOnly) }
            if kind == .mcp {
                Picker("Runs", selection: $filter.online) { Text("Anywhere").tag(Bool?.none); Text("Online").tag(Optional(true)); Text("On This Mac").tag(Optional(false)) }.pickerStyle(.inline)
            }
            if !categories.isEmpty {
                Picker("Category", selection: $filter.category) { Text("All Categories").tag(String?.none); ForEach(categories, id: \.0) { Text("\($0.0) (\($0.1))").tag(Optional($0.0)) } }
            }
            if filter.isOn || sorting != .popular { Divider(); Button("Clear") { filter = Filter(); sorting = .popular } }
        } label: { Label("Filter", systemImage: filter.isOn || sorting != .popular ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") }
        .labelStyle(.titleAndIcon).menuStyle(.button).fixedSize().pointerStyle(.link)
    }

    private var addSource: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add a source").font(.headline)
            Text("A GitHub repo with plugins or skills, made for any AI app. You pick the apps when you install something from it.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("owner/repo or link", text: $newSource).textFieldStyle(.roundedBorder).onSubmit(add)
            Text("Anyone can make one, so check what you install from it.").font(.callout).foregroundStyle(.secondary)
            Button(action: add) { Text("Add").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large).disabled(newSource.isEmpty || model.busy != nil).pointerStyle(.link)
        }
        .padding(14).frame(width: 300)
    }

    private func add() {
        let source = newSource
        adding = false
        Task {
            guard let target = await model.add(source, on: kind) else { return }
            if target == kind { store = githubRepo(source) ?? "" } else { model.wanted = githubRepo(source); go(target) }
        }
    }

    private func remove() {
        let name = store
        store = ""
        Task {
            if addedRepos.contains(name) { addedRepos.removeAll { $0 == name } }
            else if await model.work("Removing…", { marketplace("remove", "Claude", name) }) { await tools.refresh() }
            else { return }
            await model.load(kind, force: true)
        }
    }
}

struct OfferDetail: View {
    let offer: Offer
    let model: MarketModel, tools: ToolsModel
    @State private var folder: String?
    @State private var problem: String?
    @State private var report: SafetyReport?
    @State private var spot: Spot?
    @State private var keys: [String: String] = [:]
    @State private var target: String?
    /// For apps that cannot take the plugin as a whole.
    @State private var parts: PluginParts?

    private var server: Server? { if case .server(let server) = offer.source { server } else { nil } }
    private var harness: Harness? { if case .harness(let harness) = offer.source { harness } else { nil } }
    private var hasFiles: Bool { offer.hasFiles }
    /// Apps that have this skill or server already.
    private var owners: [String] {
        harness != nil ? [] : tools.tools.filter { $0.kind == offer.kind && ([offer.name, offer.key] + offer.native.values).contains($0.name) }.flatMap(\.installs).map(\.owner)
    }
    private var isRisky: Bool { (report?.count(.danger) ?? 0) > 0 }
    private var isChecking: Bool { hasFiles && problem == nil && report == nil }
    private var apps: [String] {
        if offer.kind == .plugin {
            let whole = offer.native.keys.sorted().filter { commands($0.lowercased()).first != nil }
            return (whole + (parts?.apps ?? []).filter { !whole.contains($0) }).filter { !owners.contains($0) }
        }
        if offer.kind == .skill { return skillApps().filter { !owners.contains($0) } }
        if let harness { return harness.parts.keys.filter { !isThere($0) }.sorted(by: >) }
        return (server.map(serverApps) ?? []).filter { !owners.contains($0) }
    }
    /// Whether this half of a harness is already installed.
    private func isThere(_ part: String) -> Bool {
        tools.essentials[offer.name] != nil || tools.tools.first { $0.kind == .harness && $0.name == offer.name }?.installs.contains { ($0.owner == "App") == (part == "Mac app") } ?? false
    }
    private func title(_ app: String) -> String {
        switch app { case "Mac app": "Install Mac App"; case "Command": "Install Command"; default: "Install in \(app)" }
    }

    var body: some View {
        DetailPage(hasSide: hasFiles) { info } side: {
            if let folder { FilesView(root: folder, spot: $spot) } else if problem != nil { Text("No files to show").foregroundStyle(.secondary) } else { Loading(text: "Getting its files…") }
        }
    }

    @ViewBuilder private var info: some View {
        DetailHeader(offer: offer, icon: offer.name, symbol: offer.kind.symbol, title: offer.title,
                     subtitle: harness != nil ? offer.market : offer.kind == .mcp ? (offer.market == "Official" ? "Official connector" : "Connector from \(offer.shelf)") : "From \(offer.store.isEmpty || offer.store == offer.market ? offer.market : "\(offer.store), \(offer.market)")", summary: offer.summary)
        HStack {
            if apps.count == 1 {
                Button(title(apps[0])) { target = apps[0] }.buttonStyle(.borderedProminent).pointerStyle(.link)
            } else if apps.count > 1 {
                AppPicker(title: harness == nil ? "Install in…" : "Install…", verb: "Install", apps: apps, owned: owners, isRisky: isRisky, isProminent: true, note: warning, action: install)
            } else if harness?.name == "Homebrew", !isThere("Command") {
                // It cannot install itself, and its own installer needs your password.
                Link("Get It from brew.sh", destination: URL(string: "https://brew.sh")!).buttonStyle(.borderedProminent).pointerStyle(.link)
            } else if !owners.isEmpty || harness != nil {
                Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            if let page = offer.page.flatMap(URL.init(string:)), page.scheme == "https" { Link("See it in \(offer.shelf)", destination: page).linkHover() }
            if let site = offer.website.flatMap(URL.init(string:)), site.scheme == "https" { Link("Website", destination: site).linkHover() }
            if let busy = model.busy { ProgressView().controlSize(.small); Text(busy).font(.caption).foregroundStyle(.secondary) }
        }
        .disabled(model.busy != nil || isChecking || (server?.keys ?? []).contains { (keys[$0.name] ?? "").isEmpty })
        if offer.kind == .plugin { partsBox }
        if let harness {
            if let place = tools.essentials[harness.name] { InfoBox(title: "On this Mac") { PathRow(path: place) } }
            ForEach(harness.parts.keys.sorted(by: >), id: \.self) { OriginView(title: $0, package: harness.parts[$0]!, isThere: isThere($0)) }
        } else if let server {
            if !server.keys.isEmpty {
                InfoBox(title: "It needs") {
                    ForEach(server.keys, id: \.name) { key in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(key.name).font(.callout.monospaced())
                            if !key.about.isEmpty { Text(key.about).font(.caption).foregroundStyle(.secondary) }
                            SecureField(key.name, text: Binding(get: { keys[key.name] ?? "" }, set: { keys[key.name] = $0 })).labelsHidden()
                        }
                    }
                }
            }
            InfoBox(title: "What it does on your Mac") {
                if let url = server.url {
                    Label("Runs on \(URL(string: url)?.host ?? url), not on your Mac. The AI sends it whatever it asks for.", systemImage: "cloud")
                    Text(url).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                } else {
                    Label("Downloads and runs this program on your Mac, with access to your files. Shed has not checked its code.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(server.command.joined(separator: " ")).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if offer.market == "MCP registry" { Text("Anyone can publish to this registry. Check the website before you trust it.").font(.caption).foregroundStyle(.secondary) }
            }
        } else if offer.kind == .mcp, case .unreadable(let reason) = offer.source {
            InfoBox(title: "Shed cannot add this one") { Text(reason) }
        } else if let problem {
            InfoBox(title: "Safety check") {
                Label("Not checked", systemImage: "questionmark.circle").fontWeight(.medium).foregroundStyle(.orange)
                Text(problem).font(.callout).foregroundStyle(.secondary)
            }
        } else {
            SafetyView(report: report, spot: $spot)
        }
        facts
        Color.clear.frame(height: 0).task { await look() }
            .alert(harness == nil ? "Install \(offer.title) in \(target ?? "")?" : "Install \(offer.title)?", isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }), presenting: target) { app in
                Button(isRisky ? "Install Anyway" : "Install", role: isRisky ? .destructive : nil) { install([app]) }
                Button("Cancel", role: .cancel) {}
            } message: { app in Text(warning([app])) }
    }

    private var partsBox: some View {
        let whole = offer.native.keys.sorted()
        return InfoBox(title: "Where it works") {
            if !whole.isEmpty { Text("\(whole.formatted(.list(type: .and))) \(whole.count == 1 ? "installs" : "install") the whole plugin.") }
            if let parts {
                if parts.isEmpty { Text("It has no skills, MCP servers or agents that other apps could use.").foregroundStyle(.secondary) }
                else { Text("\(whole.isEmpty ? "Your apps" : "Other apps") get its \(parts.text). Commands and hooks stay out, because each app has its own kind.").foregroundStyle(.secondary) }
                if !parts.unusable.isEmpty { Text("Left out: \(parts.unusable.joined(separator: ", ")). \(parts.unusable.count == 1 ? "This MCP server needs" : "These MCP servers need") settings only the original app fills in.").font(.callout).foregroundStyle(.secondary) }
            } else if problem != nil, !whole.isEmpty {
                Text("Other apps cannot use it, because its files cannot be read.").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var facts: some View {
        let day = offer.updated.flatMap { try? Date(String($0.prefix(10)), strategy: .iso8601.year().month().day()) }
        let all = [offer.category.map { Fact(label: "Category", value: $0) }, offer.version.map { Fact(label: "Version", value: $0) },
                   offer.installs.map { Fact(label: "Installs", value: $0.formatted() + (harness != nil ? " in 90 days" : "")) }, offer.stars.map { Fact(label: "GitHub stars", value: $0.formatted()) },
                   day.map { Fact(label: "Updated", value: $0.formatted(date: .abbreviated, time: .omitted)) },
                   offer.reviewer.map { Fact(label: "Reviewed by", value: $0 == "Partner" ? "A partner" : $0) }].compactMap { $0 }
        if !all.isEmpty { InfoBox(title: "Details") { ForEach(all) { FactRow(fact: $0) } } }
    }

    private func warning(_ apps: [String]) -> String {
        if let harness { return (apps.isEmpty ? "" : "Runs \(apps.compactMap { harness.parts[$0]?.command }.joined(separator: " and ")). ") + "Large apps can take a few minutes, and Homebrew may update shared packages it needs." }
        let check = server?.url != nil ? "The AI will be able to use this online service. It may ask you to sign in the first time."
            : report.map { "Safety check: \($0.verdict.lowercased()). This is not a 100% guarantee, new or well-hidden tricks can slip through." } ?? "Shed could not check its code. Only install it if you trust who made it."
        return check + "\n\nOpen sessions see it after a restart."
    }

    private func look() async {
        guard hasFiles else { return }
        let offer = offer
        let result = await Task.detached { let got = contents(offer); return (got, got.folder.map(inspect), offer.kind == .plugin ? got.folder.map { PluginParts($0, only: offer.only) } : nil) }.value
        folder = result.0.folder; problem = result.0.error; report = result.1; parts = result.2
    }

    private func install(_ apps: [String]) {
        let offer = offer, folder = folder, keys = keys, isApp = harness != nil
        Task {
            let done = await model.work("Installing…") {
                var added: [String] = [], failed: [String] = []
                for app in apps {
                    if let error = offer.install(in: app, folder: folder, keys: keys) { failed.append(apps.count > 1 ? "\(app): \(error)" : error) } else { added.append(app) }
                }
                if failed.isEmpty { return nil }
                return ((added.isEmpty ? [] : ["Installed in \(added.formatted(.list(type: .and)))."]) + failed).joined(separator: "\n\n")
            }
            await tools.refresh()
            if done { model.message = isApp ? "\(offer.title) is installed." : "\(offer.title) is installed in \(apps.formatted(.list(type: .and))). Restart open sessions to use it." }
        }
    }
}

/// Where an app or command is downloaded from.
struct OriginView: View {
    let title: String, package: Harness.Package, isThere: Bool
    @State private var origin: (version: String?, host: String?, isChecked: Bool)?

    var body: some View {
        InfoBox(title: title + (isThere ? " (installed)" : "")) {
            FactRow(fact: Fact(label: "Newest version", value: origin.map { $0.version ?? "Unknown" } ?? "Checking…"))
            FactRow(fact: Fact(label: "Downloads from", value: origin.map { $0.host ?? "Unknown" } ?? "Checking…"))
            Text(package.command).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            if let origin { Text(note(origin.isChecked)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .task { let package = package; origin = await Task.detached { package.origin() }.value }
    }

    private func note(_ isChecked: Bool) -> String {
        switch package {
        case .cask: "Homebrew gets it from its maker" + (isChecked ? " and checks that the file was not changed." : ". The maker replaces this file without notice, so Homebrew cannot check its fingerprint.")
        case .formula: "Built and checked by Homebrew from the maker's code."
        case .npm: "Published on npm by its maker. Needs Node.js."
        }
    }
}
