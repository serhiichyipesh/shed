import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var model: CleanupModel
    @Bindable var tools: ToolsModel
    @AppStorage("menuBar") private var showsMenu = true
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var hasCommand = Command.isInstalled
    @State private var working: String?
    @State private var message: String?
    @State private var incoming: Incoming?

    struct Incoming: Identifiable { let items: [Import]; let id = UUID() }
    private var skill: String? { Bundle.main.resourceURL.map { "\($0.path)/Skill/shed" }.flatMap { files.fileExists(atPath: $0) ? $0 : nil } }
    /// Apps that do not have the skill yet.
    private var skillTargets: [String] {
        let owners = Set(tools.tools.first { $0.kind == .skill && $0.name == "shed" }?.installs.map(\.owner) ?? [])
        return skillApps().filter { !owners.contains($0) }
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { model.isAutomatic }, set: { on in Task { await model.setAutomatic(on) } })) {
                    Text("Clear out finished work by itself")
                    Text("Only merged worktrees and old temp folders. Runs even when Shed is closed, or when your Mac wakes up. Worktrees can be brought back from History.")
                }
                if model.isAutomatic {
                    Picker("How often", selection: $model.schedule.every) { ForEach(Schedule.Every.allCases, id: \.self) { Text($0.rawValue) } }
                    if model.schedule.every == .week {
                        // Starts with the first day of the week where you live.
                        Picker("Day", selection: $model.schedule.weekday) { ForEach(0..<7, id: \.self) { let day = ($0 + Calendar.current.firstWeekday - 1) % 7; Text(Calendar.current.weekdaySymbols[day]).tag(day) } }
                    }
                    // Every month has 28 days.
                    if model.schedule.every == .month { Picker("Day of the month", selection: $model.schedule.day) { ForEach(1...28, id: \.self) { Text("\($0)") } } }
                    DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                    if files.fileExists(atPath: AutoClean.log) { LabeledContent("What it did") { Button("Show Log") { NSWorkspace.shared.open(URL(fileURLWithPath: AutoClean.log)) } } }
                }
            } header: { Text("Cleaning") }
            Section {
                Toggle(isOn: $showsMenu) { Text("Show in the menu bar"); Text("Shows the free space once less than 25 GB is left.") }
                Toggle(isOn: Binding(get: { opensAtLogin }, set: setLogin)) { Text("Open at login"); Text("Opens in the menu bar, without a window.") }.disabled(!showsMenu && !opensAtLogin)
            } header: { Text("Menu bar") }
            Section {
                LabeledContent { Button("Export…", action: export).disabled(tools.busy || tools.tools.isEmpty || working != nil) } label: { Text("Save your setup"); Text("Apps, plugins, skills, connectors and agents in one file. Keys are never in it.") }
                LabeledContent { Button("Import…", action: open).disabled(tools.busy || working != nil) } label: { Text("Bring in a setup"); Text("Shows what is new, and you pick what to add.") }
                if let working { HStack { ProgressView().controlSize(.small); Text(working).foregroundStyle(.secondary) } }
            } header: { Text("Your setup") }
            Section {
                LabeledContent {
                    if hasCommand { Label("Installed", systemImage: "checkmark").foregroundStyle(.green) }
                    else { Button("Install") { message = Command.install(); hasCommand = Command.isInstalled } }
                } label: { Text("The `shed` command"); Text("Does everything the app does, from the terminal. Deleting and removing need --yes.") }
                LabeledContent {
                    if skillTargets.isEmpty { Label("In all your apps", systemImage: "checkmark").foregroundStyle(.green) }
                    else if let skill {
                        AppPicker(title: "Add to…", verb: "Add", apps: skillTargets, note: { _ in "Teaches the AI to use the shed command, and to ask you before it deletes anything." }) { picked in
                            if !hasCommand { message = Command.install(); hasCommand = Command.isInstalled }
                            Task { await tools.perform("Skillsshed", picked.map { app in Job(lane: app) { addSkill("shed", from: skill, to: app) } }) }
                        }
                        .disabled(tools.stages["Skillsshed"] != nil)
                    }
                } label: { Text("Shed skill for your AI"); Text("So you can say “clean up my Mac” or “which of my skills need an update?”") }
            } header: { Text("Terminal and agents") }
        }
        .formStyle(.grouped).pointerStyle(nil)
        .task(id: model.schedule) {
            // Waits until you are done clicking through the time.
            guard model.isAutomatic, model.schedule != AutoClean.schedule, (try? await Task.sleep(for: .seconds(0.7))) != nil else { return }
            await model.setAutomatic(true)
        }
        .messageAlert(Binding(get: { message ?? model.message ?? tools.message }, set: { if $0 == nil { message = nil; model.message = nil; tools.message = nil } }))
        .sheet(item: $incoming) { ImportView(items: $0.items, add: add) }
    }

    private var time: Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: model.schedule.hour, minute: model.schedule.minute, second: 0, of: .now) ?? .now }, set: {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
            model.schedule.hour = parts.hour ?? 12; model.schedule.minute = parts.minute ?? 0
        })
    }

    private func setLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { message = error.localizedDescription }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "My AI setup.zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        let all = tools.tools
        working = "Saving…"
        Task {
            let (setup, error) = await Task.detached { exportSetup(all, to: path) }.value
            working = nil
            message = error ?? (["Saved \(setup.text)."] + (setup.left.isEmpty ? [] : ["Left out:\n" + setup.left.joined(separator: "\n")])).joined(separator: "\n\n")
        }
    }

    private func add(_ items: [Import], keys: [String: String]) {
        working = "Adding \(items.count) thing\(items.count == 1 ? "" : "s")…"
        Task {
            var added = 0
            for task in items.map({ item in Task { await tools.perform(item.id, item.jobs(keys)) } }) { if await task.value { added += 1 } }
            working = nil
            if added == items.count { message = "Added everything. Restart open sessions to use it." }
        }
    }

    private func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        let all = tools.tools
        working = "Reading it and checking its files…"
        Task {
            let (items, error) = await Task.detached { readSetup(path, tools: all) }.value
            working = nil
            if let error { message = error } else if items.isEmpty { message = "Everything in it is already on this Mac." } else { incoming = Incoming(items: items) }
        }
    }
}

/// What a setup file would add, with a tick for each.
private struct ImportView: View {
    let items: [Import], add: ([Import], [String: String]) -> Void
    @State private var picked: Set<String>
    @State private var keys: [String: String] = [:]
    @Environment(\.dismiss) private var dismiss

    init(items: [Import], add: @escaping ([Import], [String: String]) -> Void) {
        self.items = items; self.add = add
        _picked = State(initialValue: Set(items.filter(\.isPicked).map(\.id)))
    }
    private var chosen: [Import] { items.filter { picked.contains($0.id) } }
    private var isMissingKeys: Bool { chosen.contains { $0.needs.contains { (keys[$0] ?? "").isEmpty } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add from this setup").font(.title2.bold())
                Text("Things you already have are not listed.").foregroundStyle(.secondary)
            }
            .padding(18)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) { ForEach(items, content: row) }.padding(12)
            }
            Divider()
            HStack {
                if isMissingKeys { Text("Fill in the keys first, or take the tick away.").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add \(picked.count)") {
                    dismiss()
                    add(chosen, keys)
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(picked.isEmpty || isMissingKeys)
            }
            .padding(14)
        }
        .frame(width: 560, height: 560)
    }

    private func row(_ item: Import) -> some View {
        let flags = item.report?.count(.danger) ?? 0, isOn = picked.contains(item.id)
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { picked.contains(item.id) }, set: { if $0 { picked.insert(item.id) } else { picked.remove(item.id) } })) {
                HStack(spacing: 10) {
                    BrandIcon(name: item.name + (item.kind == .mcp ? " mcp" : ""), fallback: item.kind.symbol, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name.components(separatedBy: "@")[0]).fontWeight(.medium).lineLimit(1)
                        Text("\(item.kind.word.capitalized) for \(item.apps.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if flags > 0 { Label(flags == 1 ? "1 red flag" : "\(flags) red flags", systemImage: "exclamationmark.octagon.fill").font(.callout).foregroundStyle(.red).help(item.report?.findings.first { $0.level == .danger }.map { "\($0.title), \($0.file):\($0.line)" } ?? "") }
                }
                .frame(minHeight: 34).contentShape(.rect)
            }
            .toggleStyle(.checkbox)
            if isOn { ForEach(item.needs, id: \.self) { key in SecureField(key, text: Binding(get: { keys[key] ?? "" }, set: { keys[key] = $0 })).textFieldStyle(.roundedBorder).padding(.leading, 54) } }
        }
        .padding(.horizontal, 8).padding(.vertical, 4).rowHover().clipShape(.rect(cornerRadius: 8))
    }
}

// MARK: Menu bar

/// The shed from the app icon, as simple as a menu bar icon has to be.
private let menuIcon: NSImage = {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
        let path = NSBezierPath()
        path.lineWidth = 1.6; path.lineCapStyle = .round; path.lineJoinStyle = .round
        path.move(to: NSPoint(x: 1.8, y: 8)); path.line(to: NSPoint(x: 9, y: 2)); path.line(to: NSPoint(x: 16.2, y: 8))
        path.move(to: NSPoint(x: 3.6, y: 9)); path.line(to: NSPoint(x: 3.6, y: 15.6)); path.line(to: NSPoint(x: 14.4, y: 15.6)); path.line(to: NSPoint(x: 14.4, y: 9))
        path.move(to: NSPoint(x: 6.4, y: 8.8)); path.line(to: NSPoint(x: 8.4, y: 10.6)); path.line(to: NSPoint(x: 6.4, y: 12.4))
        path.move(to: NSPoint(x: 9.8, y: 12.4)); path.line(to: NSPoint(x: 11.6, y: 12.4))
        path.stroke()
        return true
    }
    image.isTemplate = true
    return image
}()

struct MenuLabel: View {
    let model: CleanupModel
    var body: some View {
        Image(nsImage: menuIcon).accessibilityLabel("Shed")
        if model.isLow { Text(bytes(model.free)) }
    }
}

struct MenuView: View {
    @Bindable var model: CleanupModel
    @State private var isAsking = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let size = model.readySize
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                LiveShed(isWorking: model.status != nil).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(bytes(model.free)) free").font(.headline).monospacedDigit()
                    Text(model.status ?? model.result?.components(separatedBy: ". ")[0] ?? (size > 0 ? "\(bytes(size)) can go" : "Nothing to clear out")).font(.callout).foregroundStyle(model.isLow && size > 0 ? .orange : .secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            if size > 0 {
                VStack(spacing: 6) {
                    ForEach(Item.Group.allCases.filter { model.picked.contains($0) && model.totals[$0] != nil }, id: \.self) { group in
                        HStack { Label { Text(group.title) } icon: { LineIcon(name: group.symbol, size: 16) }; Spacer(); Text(bytes(model.totals[group]?.frees ?? 0)).monospacedDigit().foregroundStyle(.secondary) }.font(.callout)
                    }
                }
                if isAsking {
                    HStack {
                        Button { isAsking = false } label: { Text("Cancel").frame(maxWidth: .infinity) }
                        Button(role: .destructive) { isAsking = false; Task { await model.remove(model.ready) } } label: { Text("Delete It").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(.red)
                    }
                    .controlSize(.large)
                } else {
                    Button { isAsking = true } label: { Text("Clear Out \(bytes(size))…").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.isDeleting)
                }
            }
            Divider()
            HStack {
                Button("Open Shed") { openWindow(id: "main"); NSApp.activate() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.plain).foregroundStyle(.secondary).linkHover()
        }
        .padding(14).frame(width: 300)
        .onAppear { isAsking = false; if model.items.isEmpty { Task { await model.refresh() } } }
        .messageAlert($model.message)
    }
}
