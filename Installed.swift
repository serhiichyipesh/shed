import SwiftUI

@MainActor @Observable
final class ToolsModel {
    struct Listing { let tools: [Tool], owners: [(name: String, count: Int)] }
    struct Leftover: Identifiable { let tool: Tool, installs: [Install]; var id: String { tool.id } }
    struct Checkup { var updates: [Update], flags: [Flag], leftovers: [Leftover], checked: Int, date = Date() }

    private(set) var tools: [Tool] = [] { didSet { sortOut() } }
    /// Worked out once when the tools change, so the pages only have to draw.
    private(set) var pages: [Tool.Kind: Listing] = [:]
    /// What the marketplace marks as installed.
    private(set) var installed: [Tool.Kind: Set<String>] = [:]
    /// Installed essentials and where they are.
    private(set) var essentials: [String: String] = [:]
    private(set) var checkup: Checkup?
    /// Logos of installed plugins, as their marketplace shows them. Kept, because finding them means reading every catalog.
    private(set) var logos = UserDefaults.standard.dictionary(forKey: "logos") as? [String: String] ?? [:]
    private(set) var isChecking = false
    private(set) var busy = false
    /// What is on disk is shown, and the AI apps have yet to answer.
    private(set) var isAsking = false
    /// What is being changed, by tool, update or offer.
    private(set) var stages: [String: Stage] = [:]
    var message: String? { get { Notice.shared.text } set { Notice.shared.text = newValue } }
    private let lanes = Lanes()
    private var scan: Task<Void, Never>?
    private var isStale = false
    /// Updated since the check began, so its result does not list them again.
    private var updated: Set<String> = []

    private func sortOut() {
        pages = Dictionary(grouping: tools, by: \.kind).mapValues { tools in
            let owners = Dictionary(grouping: tools.flatMap { Set($0.installs.map(\.app)) }) { $0 }.map { ($0.key, $0.value.count) }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }
            return Listing(tools: tools, owners: owners)
        }
        installed = Dictionary(grouping: tools, by: \.kind).mapValues { Set($0.map(\.name)) }
        installed[.harness, default: []].formUnion(essentials.keys)
    }

    /// Looks again. Asked while it is looking, it starts over, because something may have changed since.
    func refresh() async {
        isStale = true
        if let scan { return await scan.value }
        busy = true
        let task = Task {
            // The first time, what is on disk is shown at once, because an AI app can be slow to answer.
            if tools.isEmpty {
                isAsking = true
                await look(askApps: false)
            }
            while isStale {
                isStale = false
                await look(askApps: true)
                isAsking = false
            }
            scan = nil; busy = false
        }
        scan = task
        await task.value
    }

    private func look(askApps: Bool) async {
        let (essentials, tools, silent) = await Task.detached {
            var silent: [String] = []
            let essentials = Dictionary(uniqueKeysWithValues: harnesses.filter(\.isEssential).compactMap { tool in tool.place.map { (tool.name, $0) } })
            let tools = scanTools(askApps: askApps) { silent.append($0) }
            return (essentials, tools, silent)
        }.value
        withAnimation(self.tools.isEmpty ? nil : .smooth(duration: 0.3)) { self.essentials = essentials; self.tools = tools; tidy() }
        Notice.shared.add(silent.map(silentText).filter { message?.contains($0) != true })
    }

    /// What went away since the last check-up needs no row there.
    private func tidy() {
        guard checkup != nil else { return }
        checkup?.leftovers = left(tools)
        // A tool that is off or gone needs no warning.
        let on = Set(tools.filter { $0.installs.contains(where: \.enabled) }.map(\.id))
        checkup?.flags.removeAll { !on.contains($0.tool.id) }
        checkup?.updates.removeAll { updated.contains($0.id) }
    }

    /// Looks for updates online and reads the files of everything that is on. It takes a while, so it stays out of the way.
    func check() async {
        guard !isChecking, !tools.isEmpty else { return }
        isChecking = true
        updated = []
        let tools = tools
        let (updates, flags) = await Task.detached(priority: .utility) { (findUpdates(tools), findFlags(tools)) }.value
        let accepted = acceptedFlags
        checkup = Checkup(updates: updates, flags: flags.flags.filter { !accepted.contains($0.id) }, leftovers: left(tools), checked: flags.checked)
        tidy()
        isChecking = false
    }
    private func left(_ tools: [Tool]) -> [Leftover] { Dictionary(grouping: leftovers(tools)) { $0.tool.id }.values.map { Leftover(tool: $0[0].tool, installs: $0.map(\.install)) }.sorted { $0.tool.name < $1.tool.name } }

    func findLogos() async {
        let wanted = Set(tools.filter { $0.kind == .plugin }.map(\.name)).subtracting(logos.keys)
        guard !wanted.isEmpty else { return }
        let found = await Task.detached(priority: .utility) { pluginLogos(wanted, in: parallel(offerSources(.plugin, fresh: false)) { $0().offers }.flatMap { $0 }, repos: marketRepos()) }.value
        // An empty one means there is none, so it is not looked for each time.
        logos.merge(wanted.map { ($0, found[$0] ?? "") }) { _, new in new }
        UserDefaults.standard.set(logos, forKey: "logos")
    }

    func accept(_ flag: Flag) {
        acceptedFlags.insert(flag.id)
        withAnimation(.smooth(duration: 0.3)) { checkup?.flags.removeAll { $0.id == flag.id } }
    }

    /// Ones that fail stay on the list.
    func update(_ update: Update) async {
        guard let run = update.run else { return }
        await perform(update.id, [Job(lane: update.lane) { run().map { "\(update.name): \($0)" } }]) { self.updated.insert(update.id) }
    }

    /// Does all jobs of one thing and looks again. Other things can be busy at the same time.
    @discardableResult
    func perform(_ id: String, _ jobs: [Job], then: () -> Void = {}) async -> Bool {
        guard stages[id] == nil, !jobs.isEmpty else { return false }
        stages[id] = .working
        var errors: [String] = []
        for task in jobs.map({ job in Task { await lanes.run(job) } }) { if let error = await task.value { errors.append(error) } }
        if errors.isEmpty { stages[id] = .done; then() }
        async let seen: Void = showDone()
        await refresh()
        if errors.isEmpty { await seen }
        withAnimation(.smooth(duration: 0.3)) { stages[id] = nil }
        Notice.shared.add(errors)
        return errors.isEmpty
    }
}

/// The logo of the plugin itself, or else of whoever runs its marketplace.
func pluginLogos(_ names: Set<String>, in offers: [Offer], repos: [String: String]) -> [String: String] {
    var found: [String: String] = [:]
    func avatar(_ repo: String?) -> String? { repo.map { "https://github.com/\($0.components(separatedBy: "/")[0]).png?size=160" } }
    // Plugins synced from an account do not say which store they are from, so only that app's own store counts.
    let synced = Dictionary(names.compactMap { name in
        let parts = name.components(separatedBy: "@")
        return parts.last == "synced" ? ("Claude \(parts[0])", name) : parts.last == "openai-curated-remote" ? ("ChatGPT \(parts[0])", name) : nil
    }) { a, _ in a }
    for offer in offers {
        guard let logo = offer.logo ?? avatar(offer.repo) else { continue }
        for name in Set(offer.native.values).union([offer.key]).intersection(names).union([synced["\(offer.shelf) \(offer.name)"]].compactMap { $0 }) where found[name] == nil || offer.logo != nil { found[name] = logo }
    }
    for name in names where found[name] == nil {
        let market = name.components(separatedBy: "@").last ?? ""
        found[name] = avatar(repos["Claude \(market)"] ?? repos["Codex \(market)"])
    }
    return found
}

struct Removal {
    let name: String
    /// By the id of the tool.
    var parts: [(id: String, installs: [Install])]
    var installs: [Install] { parts.flatMap(\.installs) }
}

extension View {
    func removalAlert(_ pending: Binding<Removal?>, model: ToolsModel) -> some View {
        alert("Remove \(pending.wrappedValue?.name ?? "")?", isPresented: Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } }), presenting: pending.wrappedValue) { removal in
            Button("Remove", role: .destructive) { for part in removal.parts { Task { await model.perform(part.id, part.installs.compactMap { install in install.remove.map { Job(lane: install.lane, run: $0) } }) } } }
            Button("Cancel", role: .cancel) {}
        } message: { removal in
            let notes = Dictionary(grouping: removal.installs, by: \.removal).map { note, installs in "\(Set(installs.map(\.owner)).sorted().joined(separator: ", ")): \(note)" }
            Text(notes.sorted().joined(separator: "\n\n"))
        }
    }
}

struct InstalledView: View {
    @Bindable var model: ToolsModel
    let kind: Tool.Kind
    let findMore: () -> Void
    @State private var search = ""
    @State private var owner = ""
    @State private var pending: Removal?
    @State private var selected: String?

    private var plural: String { kind.title.lowercased() }
    private var shown: [Tool] {
        (model.pages[kind]?.tools ?? []).filter {
            (owner.isEmpty || $0.installs.contains { $0.app == owner }) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.summary.localizedCaseInsensitiveContains(search))
        }
    }
    /// Apps are listed by what they are for, like in the marketplace.
    private func groups(_ tools: [Tool]) -> [(name: String, tools: [Tool])] {
        guard kind == .harness else { return [("", tools)] }
        let group = Dictionary(harnesses.map { ($0.name, $0.group) }) { a, _ in a }
        var order: [String] = []
        for harness in harnesses where !order.contains(harness.group) { order.append(harness.group) }
        let sorted = Dictionary(grouping: tools) { group[$0.name] ?? "Other" }
        return (order + ["Other"]).compactMap { name in sorted[name].map { (name, $0) } }
    }

    var body: some View {
        let shown = shown, owners = model.pages[kind]?.owners ?? []
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SearchField(prompt: "Search your \(plural)", text: $search)
                Button("Find More", systemImage: "plus", action: findMore).pointerStyle(.link)
            }
            .centeredColumn().padding(.top, 14).padding(.bottom, 10)
            if kind != .harness, owners.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        Chip(title: "All", count: model.pages[kind]?.tools.count ?? 0, isOn: owner.isEmpty) { owner = "" } icon: { EmptyView() }
                        ForEach(owners, id: \.name) { item in
                            Chip(title: item.name, count: item.count, isOn: owner == item.name) { owner = item.name } icon: { BrandIcon(name: item.name, fallback: "person.2", size: 16) }
                        }
                    }
                    .fixedSize().padding(.horizontal, 20)
                }
                .scrollIndicators(.never).frame(maxWidth: 860).frame(height: 32).padding(.bottom, 10)
            }
            Divider()
            if shown.isEmpty, model.isAsking || model.tools.isEmpty && model.busy { Loading(text: "Looking for your AI tools…") }
            else if shown.isEmpty { EmptyShed(title: search.isEmpty ? "No \(plural) yet" : "No matches", text: search.isEmpty ? "Find some in the marketplace." : "Try another word.", isLit: false) }
            else {
                let stages = model.stages, logos = model.logos, selected = selected
                TileList(parts: groups(shown), id: \.name, margin: 18, gap: 24, items: \.tools, look: { look($0, stage: stages[$0.id], logo: logos[$0.name], isSelected: selected == $0.id) }, open: { self.selected = $0.id },
                         menu: { tool in NSHostingMenu(rootView: ToolMenu(tool: tool, model: model, show: { self.selected = tool.id }) { pending = $0 }.labelStyle(.titleAndIcon)) }) { group in
                    if !group.name.isEmpty { Text(group.name).font(.title3.weight(.semibold)).padding(.horizontal, 10).accessibilityAddTraits(.isHeader) }
                }
                .id(owner)
            }
        }
        .toolbar { RefreshButton(isBusy: model.busy) { await model.refresh() } }
        .removalAlert($pending, model: model)
        .detailModal($selected, items: model.tools, message: $model.message) { $0.installs.contains { $0.contents != nil } } content: { ToolDetail(tool: $0, model: model) }
    }

    private func look(_ tool: Tool, stage: Stage?, logo: String?, isSelected: Bool) -> TileLook {
        let note = tool.installs.lazy.compactMap(\.note).first
        // The logo Shed knows, or else the one from the marketplace.
        let address = tool.kind == .plugin && logo?.isEmpty == false && BrandIcon.image(tool.iconName) == nil ? logo : nil
        return TileLook(title: tool.title, about: note ?? tool.summary, icon: tool.iconName, fallback: tool.kind.symbol, address: address,
                        badges: kind == .harness ? [] : tool.owners.map { .init(name: $0.name, alpha: $0.isOn ? 0.85 : 0.3, tip: $0.isOn ? $0.name : "Off in \($0.name)") },
                        isOff: !tool.installs.contains(where: \.enabled), isWarning: note != nil, isSelected: isSelected, stage: stage)
    }
}

extension Tool {
    /// Each app once, and whether it is on in it.
    var owners: [(name: String, isOn: Bool)] {
        var all: [(name: String, isOn: Bool)] = []
        for install in installs { if let index = all.firstIndex(where: { $0.name == install.app }) { all[index].isOn = all[index].isOn || install.enabled } else { all.append((install.app, install.enabled)) } }
        return all
    }
}

/// The menu with everything you can do with an installed tool.
private struct ToolMenu: View {
    let tool: Tool, model: ToolsModel
    let show: () -> Void, remove: (Removal) -> Void

    var body: some View {
        let many = tool.installs.count > 1, removable = tool.installs.filter { $0.remove != nil }
        ForEach(tool.installs.indices, id: \.self) { index in
            let install = tool.installs[index]
            if let toggle = install.toggle {
                Button((install.enabled ? "Turn Off" : "Turn On") + (many ? " in \(install.owner)" : ""), systemImage: install.enabled ? "pause.circle" : "play.circle") { let on = !install.enabled; Task { await model.perform(tool.id, [Job(lane: install.lane) { toggle(on) }]) } }
            }
        }
        Button(tool.kind == .harness || tool.kind == .hook ? "Show Details" : "Add to Other Apps…", systemImage: tool.kind == .harness || tool.kind == .hook ? "info.circle" : "plus.square.on.square", action: show)
        if let path = tool.installs.lazy.compactMap(\.path).first { Menu("Open In", systemImage: "folder") { OpenItems(path: path) } }
        if !removable.isEmpty {
            Divider()
            if removable.count > 1 {
                Menu("Remove", systemImage: "trash") {
                    ForEach(removable.indices, id: \.self) { index in Button("From \(removable[index].owner)…") { remove(Removal(name: tool.title, parts: [(tool.id, [removable[index]])])) } }
                    Divider()
                    Button("From All \(removable.count)…") { remove(Removal(name: tool.title, parts: [(tool.id, removable)])) }
                }
            } else { Button("Remove…", systemImage: "trash", role: .destructive) { remove(Removal(name: tool.title, parts: [(tool.id, removable)])) } }
        }
    }
}

// MARK: Check-up

struct CheckView: View {
    @Bindable var model: ToolsModel
    @State private var confirm: [Update] = []
    @State private var pending: Removal?
    @State private var selected: String?

    var body: some View {
        Group {
            if let found = model.checkup {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        summary(found)
                        if !found.flags.isEmpty {
                            SectionHead(title: "Red flags", about: "Lines that can do harm. Many are harmless, such as a test or a warning about the same thing, so look before you decide.") { EmptyView() }.padding(.top, 14)
                            Card(items: found.flags, row: flag)
                        }
                        if !found.updates.isEmpty {
                            let ready = found.updates.filter { model.stages[$0.id] == nil && ($0.run != nil || $0.app != nil) }
                            SectionHead(title: "Updates") { if ready.count > 1 { Button("Update All \(ready.count)…") { confirm = ready }.pointerStyle(.link) } }.padding(.top, 14)
                            Card(items: found.updates, row: update)
                        }
                        if !found.leftovers.isEmpty {
                            SectionHead(title: "Leftovers", about: "Empty folders, and settings of projects that are gone. They do nothing.") {
                                Button("Remove All \(found.leftovers.count)…") { pending = Removal(name: "\(found.leftovers.count) leftovers", parts: found.leftovers.map { ($0.id, $0.installs) }) }.pointerStyle(.link)
                            }
                            .padding(.top, 14)
                            Card(items: found.leftovers, row: leftover)
                        }
                    }
                    .centeredColumn().padding(.vertical, 20)
                }
            } else { Loading(text: "Checking \(model.tools.isEmpty ? "your AI tools" : "\(model.tools.count) tools") for updates and red flags. This takes about 20 seconds.") }
        }
        .toolbar { RefreshButton(isBusy: model.busy || model.isChecking) { await model.refresh(); await model.check() } }
        .alert(confirm.count == 1 ? "Update \(confirm[0].name)?" : "Update \(confirm.count) tools?", isPresented: Binding(get: { !confirm.isEmpty }, set: { if !$0 { confirm = [] } }), presenting: confirm) { updates in
            Button("Update") {
                updates.compactMap(\.app).forEach(open)
                for update in updates { Task { await model.update(update) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { updates in
            let commands = updates.compactMap(\.command), apps = updates.filter { $0.app != nil }.map(\.name)
            Text([commands.isEmpty ? "" : "Runs \(commands.joined(separator: "\n")).", apps.isEmpty ? "" : "Opens \(apps.formatted()) to update \(apps.count == 1 ? "itself" : "themselves").", commands.isEmpty ? "" : "Restart open sessions afterwards."].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        }
        .removalAlert($pending, model: model)
        .detailModal($selected, items: model.tools, message: $model.message) { $0.installs.contains { $0.contents != nil } } content: { ToolDetail(tool: $0, model: model) }
    }

    private func summary(_ found: ToolsModel.Checkup) -> some View {
        let isFine = found.flags.isEmpty
        return HStack(spacing: 14) {
            Image(systemName: isFine ? "checkmark.shield.fill" : "exclamationmark.shield.fill").font(.system(size: 34)).foregroundStyle(isFine ? .green : .red)
            VStack(alignment: .leading, spacing: 2) {
                Text(isFine ? "No red flags" : found.flags.count == 1 ? "1 thing to look at" : "\(found.flags.count) things to look at").font(.title2.bold())
                Text(model.isChecking ? "Checking again…" : "Read the files of \(found.checked) tools \(found.date.formatted(.relative(presentation: .named))). This is not a 100% guarantee.").foregroundStyle(.secondary)
            }
            Spacer()
            if model.isChecking { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 4)
    }

    private func flag(_ flag: Flag) -> some View {
        HStack(spacing: 12) {
            BrandIcon(name: flag.tool.iconName, fallback: flag.tool.kind.symbol, size: 26).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(flag.tool.title).fontWeight(.medium)
                Text(flag.finding.title).font(.callout).foregroundStyle(.red)
                Text("\(flag.finding.file), line \(flag.finding.line)").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button("Look") { selected = flag.tool.id }.pointerStyle(.link)
            Button("It's Fine") { model.accept(flag) }.pointerStyle(.link).help("Hides this one until the line changes")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func update(_ update: Update) -> some View {
        HStack(spacing: 12) {
            BrandIcon(name: update.icon, size: 26).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(update.name).fontWeight(.medium)
                Text("\(update.from) → \(update.to)").font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if let stage = model.stages[update.id] { StageView(stage: stage) }
            else if update.run != nil { Button("Update…") { confirm = [update] }.pointerStyle(.link) }
            else {
                Text("Updates itself").font(.callout).foregroundStyle(.secondary)
                if let path = update.app { Button("Open App") { open(path) }.pointerStyle(.link) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    private func open(_ app: String) { NSWorkspace.shared.open(URL(fileURLWithPath: app)) }

    private func leftover(_ leftover: ToolsModel.Leftover) -> some View {
        HStack(spacing: 12) {
            BrandIcon(name: leftover.tool.iconName, fallback: leftover.tool.kind.symbol, size: 22).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(leftover.tool.title).fontWeight(.medium).lineLimit(1)
                Text(leftover.installs[0].note ?? "Empty folder").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(leftover.installs.map(\.owner).joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            if let stage = model.stages[leftover.id] { StageView(stage: stage) }
            else { Button("Remove \(leftover.tool.title)", systemImage: "trash") { pending = Removal(name: leftover.tool.title, parts: [(leftover.id, leftover.installs)]) }.buttonStyle(IconButtonStyle()).help("Remove").frame(width: 28) }
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
    }
}
