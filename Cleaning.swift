import SwiftUI

@MainActor @Observable
final class CleanupModel {
    struct Section: Identifiable { let group: Item.Group, items: [Item], frees: Int64; var id: Item.Group { group } }

    private(set) var items: [Item] = [] { didSet { sortOut() } }
    /// Worked out once when the items change, so the pages only have to draw.
    private(set) var sections: [Page.Clean: [Section]] = [:]
    private(set) var sizes: [Page.Clean: String] = [:]
    private(set) var totals: [Item.Group: Section] = [:]
    private(set) var history = History.all()
    /// Set while it looks around.
    private(set) var busy: String?
    /// What is being cleared out or brought back, by item or history entry.
    private(set) var stages: [String: Stage] = [:]
    /// What the last cleanup did.
    var result: String?
    var message: String? { get { Notice.shared.text } set { Notice.shared.text = newValue } }
    private let lanes = Lanes()
    /// Deleted since the scan began, so its result does not bring them back.
    private var gone: Set<String> = []
    private var freed: Int64 = 0
    private var isStale = false
    private(set) var free = freeSpace()
    let disk = diskSize()
    var isAutomatic = AutoClean.isOn
    var schedule = AutoClean.schedule ?? Schedule()
    /// What Clear Out takes. Old devices can hold your data, so they are off at first.
    var picked: Set<Item.Group> = [.done, .build, .cache]

    var deleting: Int { items.count { stages[$0.id] == .working } }
    var isDeleting: Bool { deleting > 0 }
    var status: String? { isDeleting ? "Clearing out, \(deleting) left…" : busy }
    var isLow: Bool { free < 25_000_000_000 }
    var ready: [Item] { Item.Group.allCases.filter(picked.contains).flatMap { totals[$0]?.items ?? [] } }
    var readySize: Int64 { picked.reduce(0) { $0 + (totals[$1]?.frees ?? 0) } }

    init() {
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.measure() } }
    }

    private func measure() {
        let now = freeSpace()
        if now != free { free = now }
    }

    private func sortOut() {
        func section(_ group: Item.Group, _ items: [Item]) -> Section { Section(group: group, items: items, frees: items.reduce(0) { $0 + $1.usage.frees }) }
        totals = Dictionary(uniqueKeysWithValues: Dictionary(grouping: items, by: \.group).map { ($0, section($0, $1)) })
        sections = Dictionary(grouping: items, by: \.page).mapValues { items in
            let groups = Dictionary(grouping: items, by: \.group)
            return Item.Group.allCases.compactMap { group in groups[group].map { section(group, $0) } }
        }
        sizes = sections.mapValues { sections in bytes(sections.flatMap(\.items).reduce(0) { $0 + ($1.group == .shown ? $1.usage.size : $1.usage.frees) }) }
    }

    func refresh() async {
        guard busy == nil else { return }
        busy = "Looking around…"
        gone = []
        let found = await Task.detached {
            scan { early in Task { @MainActor in if self.items.isEmpty { self.items = self.kept(early) } } }
        }.value
        items = kept(found)
        history = History.all()
        measure()
        busy = nil
        if isStale { isStale = false; await refresh() }
    }

    /// Without what was deleted, and the build folders that went with a worktree.
    private func kept(_ items: [Item]) -> [Item] {
        items.filter { item in
            if case .build(let tree) = item.kind, gone.contains(tree) { return false }
            return !gone.contains(item.id)
        }
    }

    /// Git does not like two changes to one repo at once. A build folder waits for the worktree it is in.
    nonisolated static func lane(_ item: Item, in items: [Item]) -> String {
        switch item.kind {
        case .worktree(let tree, _): return tree.main
        case .build(let place): return items.lazy.compactMap { if case .worktree(let tree, _) = $0.kind, tree.path == place { tree.main } else { nil } }.first ?? place
        default: return item.id
        }
    }

    func remove(_ targets: [Item]) async {
        let targets = targets.filter { stages[$0.id] == nil }
        guard !targets.isEmpty else { return }
        if !isDeleting { freed = 0; result = nil }
        for item in targets { stages[item.id] = .working }
        for task in targets.map({ item in Task { await clear(item) } }) { await task.value }
    }

    private func clear(_ item: Item) async {
        if let error = await lanes.run(Job(lane: Self.lane(item, in: items)) { clearOut(item) }) {
            stages[item.id] = nil
            Notice.shared.add([error])
        } else {
            stages[item.id] = .done
            gone.insert(item.id)
            if case .worktree(let tree, _) = item.kind { gone.insert(tree.path) }
            if item.group != .review { freed += item.usage.frees }
            history = History.all()
            measure()
            if !isDeleting { result = freed > 0 ? "Cleared out \(bytes(freed)). \(bytes(free)) free now." : "Moved to the Trash. Empty it to free the space." }
            await showDone()
            // Taking it off the list is instant. A new scan would take 20 seconds.
            withAnimation(.smooth(duration: 0.3)) { items = kept(items); stages[item.id] = nil }
        }
    }

    func bringBack(_ entry: Deleted) async {
        let id = entry.id.uuidString
        guard stages[id] == nil else { return }
        stages[id] = .working
        let error = await lanes.run(Job(lane: entry.backup?.main ?? id) { putBack(entry) })
        history = History.all()
        stages[id] = nil
        if let error { Notice.shared.add([error]) } else if busy != nil { isStale = true } else { await refresh() }
    }

    func setAutomatic(_ on: Bool) async {
        let schedule = on ? schedule : nil
        if !(await Task.detached { AutoClean.set(schedule) }.value) { message = "macOS did not accept the automatic cleanup." }
        isAutomatic = AutoClean.isOn
    }
}

extension Item {
    var page: Page.Clean { switch kind { case .worktree: .worktrees; case .temp: .temp; case .build: .builds; case .dev: .dev; case .info: .data } }
}

extension Item.Group {
    var title: String {
        switch self {
        case .done: "Finished work"
        case .build: "Build folders"
        case .cache: "Download caches"
        case .old: "Old devices and browsers"
        case .recent: "Used this week"
        case .review: "Not finished"
        case .busy: "In use"
        case .shown: "For you to decide"
        }
    }
    var details: String {
        switch self {
        case .done: "Merged worktrees and temp folders nobody uses"
        case .build: "Not used for a week. Made again when you build"
        case .cache: "Downloaded again when a tool needs them"
        case .old: "May hold apps or data you still want"
        case .recent: "Deleting these makes your next build slower"
        case .review: "Look first. Shed saves the changes in git, and the folder goes to the Trash"
        case .busy: "Open right now or locked. Shed leaves these alone"
        case .shown: "Shed never deletes these. It shows what they take"
        }
    }
    var page: Page.Clean { switch self { case .done, .review, .busy: .worktrees; case .build, .recent: .builds; default: .dev } }
    var symbol: String { switch self { case .done: "branch"; case .build: "hammer"; case .cache: "down"; default: "phone" } }
}

// MARK: Overview

/// A size as a row of blocks, like the ones in the shed.
private struct Blocks: View {
    let count: Double, isOn: Bool

    var body: some View {
        Canvas { context, size in
            for index in 0..<Int(count.rounded(.up)) {
                let width = min(1, count - Double(index)) * 11
                let block = Path(roundedRect: CGRect(x: Double(index) * 14, y: (size.height - 11) / 2, width: max(width, 2.5), height: 11), cornerRadius: min(2.5, max(width, 2.5) / 2))
                context.fill(block, with: isOn ? .linearGradient(Gradient(colors: [Color(red: 1, green: 0.78, blue: 0.42), Color(red: 0.96, green: 0.58, blue: 0.16)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)) : .color(.primary.opacity(0.16)))
            }
        }
        .frame(width: 14 * 18, height: 18).accessibilityHidden(true)
    }
}

private let amber = LinearGradient(colors: [Color(red: 1, green: 0.78, blue: 0.42), Color(red: 0.96, green: 0.58, blue: 0.16)], startPoint: .top, endPoint: .bottom)

/// The whole disk: what stays, what can go, and what is free.
private struct DiskBar: View {
    let size: Int64, free: Int64, ready: Int64

    var body: some View {
        let stays = max(0, size - free - ready)
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { space in
                let part = { (bytes: Int64) in space.size.width * Double(bytes) / Double(max(size, 1)) }
                HStack(spacing: 2) {
                    Rectangle().fill(.primary.opacity(0.32)).frame(width: part(stays))
                    // Wide enough to see, even on a big disk.
                    if ready > 0 { Rectangle().fill(amber).frame(width: max(6, part(ready))) }
                    Rectangle().fill(.primary.opacity(0.08))
                }
                .clipShape(.rect(cornerRadius: 7))
            }
            .frame(height: 22)
            HStack(spacing: 20) {
                label("In use", stays, AnyShapeStyle(.primary.opacity(0.32)))
                label("Can go", ready, AnyShapeStyle(amber))
                label("Free", free, AnyShapeStyle(.primary.opacity(0.12)))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func label(_ name: String, _ count: Int64, _ color: AnyShapeStyle) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2.5).fill(color).frame(width: 11, height: 11)
            Text(name).foregroundStyle(.secondary)
            Text(bytes(count)).monospacedDigit().contentTransition(.numericText())
        }
        .font(.callout)
    }
}

struct Overview: View {
    @Bindable var model: CleanupModel
    let tools: ToolsModel
    let go: (Page) -> Void
    @State private var confirm = false

    private static let groups: [Item.Group] = [.done, .build, .cache, .old]
    /// What one block stands for, so the biggest row still fits.
    private var unit: Int64 {
        let most = Self.groups.map { model.totals[$0]?.frees ?? 0 }.max() ?? 0
        return ([1, 2, 5, 10, 20, 50].first { most <= $0 * 18_000_000_000 } ?? 100) * 1_000_000_000
    }

    var body: some View {
        let size = model.readySize
        Group {
            if model.items.isEmpty, model.busy != nil {
                Loading(text: "Looking for things you no longer need. The first time takes about 20 seconds.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header(size)
                        VStack(spacing: 0) {
                            ForEach(Self.groups, id: \.self) { group in
                                if group != .done { Divider().padding(.leading, 44) }
                                row(group)
                            }
                        }
                        .background(.quaternary.opacity(0.4)).clipShape(.rect(cornerRadius: 12))
                        Text("One block is \(bytes(unit)).").font(.callout).foregroundStyle(.secondary).padding(.leading, 4)
                        Grid(horizontalSpacing: 12) { GridRow { checkup; last } }
                    }
                    .centeredColumn().padding(.vertical, 24)
                }
            }
        }
        .toolbar { RefreshButton(isBusy: model.busy != nil) { await model.refresh() } }
        .clearOutAlert($confirm, model: model)
        .messageAlert($model.message)
    }

    private func header(_ size: Int64) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(size > 0 ? "You can free up \(bytes(size))" : "Nothing to clear out").font(.largeTitle.bold()).contentTransition(.numericText())
                    Group {
                        if model.isDeleting, let status = model.status { Text(status) }
                        else if let result = model.result { Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                        else if model.isLow { Label("Your disk is nearly full", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        else { Text(size > 0 ? "That leaves you \(bytes(model.free + size)) of free space" : "Your Mac is tidy") }
                    }
                    .font(.title3).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Button { confirm = true } label: { Text("Clear Out…").padding(.horizontal, 6) }
                    .buttonStyle(.borderedProminent).controlSize(.extraLarge).pointerStyle(.link).disabled(model.isDeleting || size == 0)
            }
            DiskBar(size: model.disk, free: model.free, ready: size)
        }
        .animation(.smooth(duration: 0.25), value: size)
    }

    private func row(_ group: Item.Group) -> some View {
        let total = model.totals[group], isOn = model.picked.contains(group) && total != nil
        return HStack(spacing: 0) {
            Button { if model.picked.contains(group) { model.picked.remove(group) } else { model.picked.insert(group) }; model.result = nil } label: {
                HStack(spacing: 12) {
                    Image(systemName: isOn ? "checkmark.square.fill" : "square").font(.title3).foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary)).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title).fontWeight(.medium)
                        Text(total == nil ? "Nothing here" : group.details).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    Blocks(count: Double(total?.frees ?? 0) / Double(unit), isOn: isOn)
                    Text(total.map { bytes($0.frees) } ?? "").fontWeight(.medium).monospacedDigit().frame(width: 74, alignment: .trailing)
                }
                .padding(.leading, 14).frame(minHeight: 58).contentShape(.rect)
            }
            .buttonStyle(.plain).pointerStyle(.link).disabled(total == nil).accessibilityLabel("\(group.title), \(total.map { bytes($0.frees) } ?? "nothing")").accessibilityAddTraits(isOn ? .isSelected : [])
            Button("Show \(group.title.lowercased())", systemImage: "chevron.right") { go(.clean(group.page)) }.buttonStyle(IconButtonStyle()).help("Show what is in it").padding(.horizontal, 8)
        }
        .rowHover()
    }

    private func card(_ title: String, _ text: String, _ symbol: String, _ tint: Color, to page: Page) -> some View {
        Button { go(page) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title2).foregroundStyle(tint).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) { Text(title).fontWeight(.medium); Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.4)).contentShape(.rect)
        }
        .buttonStyle(.plain).rowHover().clipShape(.rect(cornerRadius: 12))
    }

    @ViewBuilder private var checkup: some View {
        if let found = tools.checkup {
            let parts = [(found.flags.count, "red flag"), (found.updates.count, "update"), (found.leftovers.count, "leftover")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
            card("Your AI tools", parts.isEmpty ? "\(found.checked) checked, all fine" : parts.joined(separator: ", "), found.flags.isEmpty ? "checkmark.shield" : "exclamationmark.shield", found.flags.isEmpty ? .green : .red, to: .check)
        } else {
            card("Your AI tools", "Checking them now…", "stethoscope", .secondary, to: .check)
        }
    }

    private var last: some View {
        let last = model.history.first?.entry
        return card("Last cleared out", last.map { "\($0.name), \($0.date.formatted(.relative(presentation: .named)))" } ?? "Nothing yet", "clock.arrow.circlepath", .secondary, to: .history)
    }
}

struct RefreshButton: ToolbarContent {
    let isBusy: Bool
    let action: () async -> Void
    var body: some ToolbarContent {
        ToolbarItem { Button("Refresh", systemImage: "arrow.clockwise") { Task { await action() } }.keyboardShortcut("r").help("Refresh").disabled(isBusy) }
    }
}

extension View {
    func clearOutAlert(_ isShown: Binding<Bool>, model: CleanupModel) -> some View {
        let ready = model.ready
        return alert("Clear out \(bytes(model.readySize))?", isPresented: isShown) {
            Button("Clear Out", role: .destructive) { Task { await model.remove(ready) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text(clearOutText(ready)) }
    }
}

/// What a cleanup does, in words.
@MainActor func clearOutText(_ items: [Item]) -> String {
    let lines = Item.Group.allCases.compactMap { group -> String? in
        let mine = items.filter { $0.group == group }
        guard !mine.isEmpty else { return nil }
        return "\(group.title): \(mine.prefix(8).map(\.name).joined(separator: ", "))\(mine.count > 8 ? " and \(mine.count - 8) more" : "")"
    }
    let isTree = items.contains { if case .worktree = $0.kind { true } else { false } }
    return (lines + [(items.contains { $0.group == .old } ? "Old devices are gone for good, with the apps and data on them. " : "") + (isTree ? "You can bring worktrees back from History." : "")]).filter { !$0.isEmpty }.joined(separator: "\n\n")
}

// MARK: One page of things to clean

struct CleanupView: View {
    @Bindable var model: CleanupModel
    let page: Page.Clean
    @State private var pending: [Item] = []

    var body: some View {
        let sections = model.sections[page] ?? []
        Group {
            if sections.isEmpty, model.busy != nil { Loading(text: "Looking around…") }
            else if sections.isEmpty { EmptyShed(title: "Nothing here", text: page == .worktrees ? "Worktrees that AI apps make show up here." : "All clean.") }
            else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(sections) { section in
                            SectionHead(title: section.group.title, about: section.group.details) {
                                if section.items.count > 1, [.done, .build, .cache].contains(section.group) {
                                    Button("Clear Out \(bytes(section.frees))…") { pending = section.items }.pointerStyle(.link).disabled(section.items.allSatisfy { model.stages[$0.id] != nil })
                                } else {
                                    Text(bytes(section.group == .shown ? section.items.reduce(0) { $0 + $1.usage.size } : section.frees)).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                            .padding(.top, 14)
                            Card(items: section.items) { ItemRow(item: $0, stage: model.stages[$0.id]) { pending = [$0] } }
                        }
                    }
                    .centeredColumn().padding(.bottom, 24).padding(.top, 6)
                }
            }
        }
        .toolbar { RefreshButton(isBusy: model.busy != nil) { await model.refresh() } }
        .alert(pending.count == 1 ? "Clear out \(pending[0].name)?" : "Clear out \(bytes(pending.reduce(0) { $0 + $1.usage.frees }))?", isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }), presenting: pending) { items in
            Button(items.first?.group == .review ? "Move to Trash" : "Clear Out", role: .destructive) { Task { await model.remove(items) } }
            Button("Cancel", role: .cancel) {}
        } message: { items in
            if items.count == 1, let item = items.first {
                Text(item.group == .review ? "\(item.verdict.text). Shed saves the changes in git first, so you can bring it back from History."
                     : item.group == .done && item.page == .worktrees ? "\(item.verdict.text). You can bring it back from History." : "\(item.group.details).")
            } else { Text(clearOutText(items)) }
        }
        .messageAlert($model.message)
    }
}

private struct ItemRow: View {
    let item: Item, stage: Stage?
    let delete: (Item) -> Void

    private var isWorktree: Bool { if case .worktree = item.kind { true } else { false } }
    private var isShown: Bool { item.group == .shown }

    /// Git icons come from Icons/, everything else is an SF Symbol.
    @ViewBuilder private func glyph(_ symbol: String, size: CGFloat) -> some View {
        if symbol.hasPrefix("git-") { BrandIcon(name: symbol, size: size) } else { Image(systemName: symbol).font(.system(size: size - 2)) }
    }
    private func fact(_ text: String, _ symbol: String) -> some View { HStack(spacing: 3) { glyph(symbol, size: 11); Text(text) } }

    private var status: (symbol: String, tint: Color) {
        guard isWorktree else { return ("clock", .secondary) }
        if item.verdict.safety == .blocked { return (item.verdict.reason.hasPrefix("In use") ? "bolt.fill" : "lock.fill", .blue) }
        return switch item.verdict.prState {
        case "MERGED": ("git-merge", .purple)
        case "OPEN": ("git-pull-request", .green)
        case "CLOSED": ("git-pull-request-closed", .red)
        default: ("git-branch", .secondary)
        }
    }

    /// The AI app that created a worktree, told by the folder it lives in.
    private var maker: String? {
        guard isWorktree, let path = item.paths.first else { return nil }
        return [("/.t3/", "T3 Code"), ("/.claude/", "Claude"), ("/.codex/", "Codex"), ("/.cursor/", "Cursor")].first { path.contains($0.0) }?.1
    }

    /// What to open: the folder itself, or the one that holds a group of folders.
    private var place: String {
        let path = item.paths.first ?? home
        switch item.kind {
        case .build(let tree): return tree
        case .worktree: return path
        default: return item.paths.count > 1 ? (path as NSString).deletingLastPathComponent : path
        }
    }
    /// Logos fit tools. Devices, stores and projects are told apart better by what they are.
    private var symbol: String {
        if case .build = item.kind { return "hammer" }
        let name = item.name.lowercased()
        return name.contains("iphone") || name.contains("simulator") ? "phone" : name.hasPrefix("playwright") ? "theatermasks" : "folder"
    }

    var body: some View {
        let status = status, isEmpty = item.usage.frees == 0
        HStack(spacing: 12) {
            if isWorktree { glyph(status.symbol, size: 22).foregroundStyle(status.tint).frame(width: 28, height: 28) } else { BrandIcon(name: item.name, fallback: symbol, size: 26).frame(width: 28) }
            VStack(alignment: .leading, spacing: 3) {
                if item.paths.isEmpty { Text(item.name).fontWeight(.medium) } else { OpenMenu(path: place) { Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle) } }
                HStack(spacing: 10) {
                    if let maker { HStack(spacing: 4) { BrandIcon(name: maker, size: 13); Text(maker) }.help("Made by \(maker)") }
                    if case .worktree(let tree, _) = item.kind { OpenMenu(path: tree.main) { fact(item.detail, "folder") } }
                    else if !item.detail.isEmpty { Text(item.detail).truncationMode(.middle).help(item.detail) }
                    if isWorktree || item.group == .busy {
                        if let url = item.verdict.url.flatMap(URL.init(string:)) {
                            Link(destination: url) { fact(item.verdict.reason, status.symbol).foregroundStyle(status.tint) }.buttonStyle(.plain).linkHover().help("Open on GitHub")
                        } else { fact(item.verdict.reason, status.symbol).foregroundStyle(status.tint) }
                    }
                    if let warning = item.verdict.warning { fact(warning, "pencil.circle.fill").foregroundStyle(.orange) }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            let size = Text(isShown ? bytes(item.usage.size) : isEmpty ? "empty" : bytes(item.usage.frees)).monospacedDigit()
            if !isShown, !isEmpty, item.usage.size > item.usage.frees + item.usage.frees / 10 {
                Explained(text: "Deleting this gives you back \(bytes(item.usage.frees)).\n\nFinder shows \(bytes(item.usage.size)) because it also counts packages shared with your other projects. Those stay on disk.") { size }
            } else { size }
            if !item.paths.isEmpty { OpenButton(path: place, showsTitle: false).disabled(stage != nil) }
            if let stage { StageView(stage: stage) }
            else if item.canDelete { Button("Clear out \(item.name)", systemImage: "trash") { delete(item) }.help("Clear out").frame(width: 28) }
        }
        .opacity(stage == nil ? 1 : 0.6).animation(.smooth(duration: 0.2), value: stage)
        .buttonStyle(IconButtonStyle()).padding(.horizontal, 14).padding(.vertical, 9)
    }
}

// MARK: History

struct HistoryView: View {
    @Bindable var model: CleanupModel
    private struct Row: Identifiable { let entry: Deleted, isRestored: Bool; var id: UUID { entry.id } }

    var body: some View {
        Group {
            if model.history.isEmpty { EmptyShed(title: "Nothing cleared out yet", text: "What you clear out shows up here. Worktrees can be brought back,\nwith the changes that were not committed.") }
            else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHead(title: "Cleared out", about: "Worktrees can be brought back, with the changes that were not committed. Everything else is made again when a tool needs it.") { EmptyView() }
                        Card(items: model.history.map { Row(entry: $0.entry, isRestored: $0.isRestored) }, row: row)
                    }
                    .centeredColumn().padding(.vertical, 20)
                }
            }
        }
        .messageAlert($model.message)
    }

    private func row(_ row: Row) -> some View {
        let entry = row.entry
        return HStack(spacing: 12) {
            BrandIcon(name: entry.kind == "worktree" ? "git-branch" : entry.name, fallback: entry.kind == "build" ? "hammer" : "folder", size: 24).foregroundStyle(.secondary).frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text([entry.detail, entry.date.formatted(date: .abbreviated, time: .shortened) + (entry.automatic ? ", by itself" : ""), entry.backup?.hasChanges == true ? "with uncommitted changes" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(bytes(entry.bytes)).monospacedDigit().foregroundStyle(.secondary)
            if entry.backup != nil {
                if let stage = model.stages[entry.id.uuidString] { StageView(stage: stage).frame(width: 96) }
                else if row.isRestored { Label("Back", systemImage: "checkmark").foregroundStyle(.green).frame(width: 96) }
                else { Button("Bring Back") { Task { await model.bringBack(entry) } }.pointerStyle(.link).frame(width: 96) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }
}
