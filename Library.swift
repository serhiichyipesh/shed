import Foundation

// Every skill on this Mac, whichever app it was installed for. Agents look one up when they need it, so none has to list them all.

struct SkillFile { let name: String, about: String, path: String; var isOff = false }

func claudeSkillsOff() -> Set<String> {
    Set((json("\(home)/.claude/settings.json")?["skillOverrides"] as? [String: Any] ?? [:]).filter { $0.value as? String == "off" }.keys)
}

/// Skills that Codex's config switches off, by path.
func codexSkillsOff(_ toml: String) -> Set<String> {
    Set(toml.components(separatedBy: "[[skills.config]]").dropFirst().compactMap { block in
        let lines = block.components(separatedBy: "\n").dropFirst().prefix { !$0.hasPrefix("[") }
        guard lines.contains(where: { $0.firstMatch(of: #/^enabled\s*=\s*false/#) != nil }) else { return nil }
        return lines.lazy.compactMap { $0.firstMatch(of: #/^path\s*=\s*"([^"]+)"/#).map { String($0.1) } }.first
    })
}

/// Switches a skill on again in Codex's config.
func codexSkillOn(_ path: String, in toml: String) -> String {
    toml.components(separatedBy: "[[skills.config]]").enumerated().map { index, block in
        index > 0 && block.contains("\"\(path)\"") ? block.replacing(#/enabled\s*=\s*false/#, with: "enabled = true", maxReplacements: 1) : block
    }.joined(separator: "[[skills.config]]")
}

func skillLibrary(plugins: [String], codexOff: Set<String>, claudeOff: Set<String>, roots: [String] = skillFolders.map { "\(home)/\($0.1)/skills" }) -> [SkillFile] {
    // One by one, because the first copy of a name wins and plugins come last.
    var found: [String: SkillFile] = [:], order: [String] = []
    for root in roots + plugins.map({ "\($0)/skills" }) {
        for path in search([root], for: ["SKILL.md"], skip: ["node_modules", ".git"], depth: 5).sorted() {
            let name = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            let isOff = codexOff.contains(path) || root.hasSuffix("/.claude/skills") && claudeOff.contains(name)
            if found[name] == nil { order.append(name); found[name] = SkillFile(name: name, about: summary(path), path: path, isOff: isOff) }
            // Off in one app means the user does not want it.
            else if isOff { found[name]?.isOff = true }
        }
    }
    return order.compactMap { found[$0] }
}

/// Best matches first. A word in the name counts more than one in the description.
func matching(_ words: [String], in skills: [SkillFile]) -> [SkillFile] {
    let words = words.flatMap { $0.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) }.map(String.init).filter { $0.count > 1 }
    guard !words.isEmpty else { return skills }
    return skills.map { skill -> (SkillFile, Int) in
        let name = skill.name.lowercased(), about = skill.about.lowercased()
        return (skill, words.reduce(0) { $0 + (name.contains($1) ? 3 : 0) + (about.contains($1) ? 1 : 0) })
    }.filter { $0.1 > 0 }.sorted { ($1.1, $0.0.name) < ($0.1, $1.0.name) }.map(\.0)
}

func testLibrary(root: String) {
    let toml = "a = 1\n[[skills.config]]\npath = \"/x/SKILL.md\"\nenabled = false\n\n[[skills.config]]\npath = \"/y/SKILL.md\"\nenabled = true\n[z]\nenabled = false\n"
    precondition(codexSkillsOff(toml) == ["/x/SKILL.md"])
    let on = codexSkillOn("/x/SKILL.md", in: toml)
    precondition(codexSkillsOff(on).isEmpty && on.hasSuffix("[z]\nenabled = false\n"))
    for (place, about) in [("a/pdf", "Reads files"), ("a/group/deep", "Convex queries"), ("p/skills/pdf", "other"), ("p/skills/off", "pdf tools")] {
        try! files.createDirectory(atPath: "\(root)/lib/\(place)", withIntermediateDirectories: true)
        try! "---\nname: x\ndescription: \(about)\n---\n".write(toFile: "\(root)/lib/\(place)/SKILL.md", atomically: true, encoding: .utf8)
    }
    let all = skillLibrary(plugins: ["\(root)/lib/p"], codexOff: ["\(root)/lib/p/skills/off/SKILL.md"], claudeOff: [], roots: ["\(root)/lib/a"])
    precondition(Set(all.map(\.name)) == ["pdf", "deep", "off"] && all.first { $0.name == "pdf" }?.about == "Reads files" && all.filter(\.isOff).map(\.name) == ["off"])
    precondition(matching(["PDF"], in: all).map(\.name) == ["pdf", "off"] && matching(["convex"], in: all).map(\.name) == ["deep"] && matching(["zzz"], in: all).isEmpty)
    print("ok  skill library")
}
