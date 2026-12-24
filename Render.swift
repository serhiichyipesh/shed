import SwiftUI

/// A description with `code` shown as code. Nothing else is Markdown here: a lone * or _ is usually meant as it is.
func described(_ text: String) -> AttributedString {
    guard text.contains("`") else { return AttributedString(text) }
    var result = AttributedString(), rest = text[...]
    while let match = rest.firstMatch(of: #/(`{1,2})([^`\n]+)\1/#) {
        result += AttributedString(rest[..<match.range.lowerBound])
        var code = AttributedString(match.2)
        code.inlinePresentationIntent = .code
        code.backgroundColor = Color.primary.opacity(0.1)
        result += code
        rest = rest[match.range.upperBound...]
    }
    return result + AttributedString(rest)
}

// Turns files into styled text: highlighted code, and Markdown the way it is meant to be read.

// MARK: Code

enum Paint: String, CaseIterable {
    case comment, string, key, tag, keyword, number, function

    /// GitHub's colors, readable on light and dark.
    var color: NSColor {
        let (light, dark): (Int, Int) = switch self {
        case .comment: (0x59636E, 0x9198A1)
        case .string: (0x0A3069, 0xA5D6FF)
        case .key, .tag: (0x116329, 0x7EE787)
        case .keyword: (0xCF222E, 0xFF7B72)
        case .number: (0x0550AE, 0x79C0FF)
        case .function: (0x8250DF, 0xD2A8FF)
        }
        return NSColor(name: nil) { look in
            let hex = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
    }
}

private let families: [String: String] = [
    "js": "js", "jsx": "js", "mjs": "js", "cjs": "js", "ts": "js", "tsx": "js", "mts": "js", "cts": "js", "javascript": "js", "typescript": "js",
    "md": "markdown", "mdx": "markdown", "markdown": "markdown", "mdc": "markdown",
    "json": "json", "jsonc": "json", "json5": "json", "jsonl": "json", "webmanifest": "json",
    "py": "python", "python": "python", "sh": "shell", "bash": "shell", "zsh": "shell", "fish": "shell", "shell": "shell", "console": "shell", "ps1": "shell",
    "dockerfile": "shell", "makefile": "shell", "env": "shell", "gitignore": "shell",
    "yaml": "yaml", "yml": "yaml", "toml": "toml", "ini": "toml", "cfg": "toml", "conf": "toml",
    "html": "html", "htm": "html", "xml": "html", "svg": "html", "plist": "html", "vue": "html", "svelte": "html", "astro": "html",
    "css": "css", "scss": "css", "less": "css", "swift": "swift", "go": "go", "rs": "rust", "rust": "rust", "rb": "ruby", "ruby": "ruby", "sql": "sql",
    "c": "c", "h": "c", "cpp": "c", "cc": "c", "hpp": "c", "m": "c", "java": "c", "kt": "c", "cs": "c", "php": "c", "dart": "c", "scala": "c", "lua": "sql",
]

private let keywords: [String: String] = [
    "js": "abstract as async await break case catch class const continue debugger declare default delete do else enum export extends false finally for from function get if implements import in instanceof interface keyof let new null of private protected public readonly return satisfies set static super switch this throw true try type typeof undefined var void while yield",
    "python": "and as assert async await break class continue def del elif else except False finally for from global if import in is lambda None nonlocal not or pass raise return self True try while with yield",
    "shell": "case do done elif else esac exit export fi for function if in local return set source then unset until while FROM RUN COPY ENV WORKDIR CMD ENTRYPOINT ARG EXPOSE",
    "swift": "actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension false fileprivate final for func guard if import in init inout internal is lazy let mutating nil open override private protocol public repeat rethrows return self Self some static struct subscript super switch throw throws true try typealias var weak where while",
    "go": "break case chan const continue default defer else fallthrough false for func go goto if import interface map nil package range return select struct switch true type var",
    "rust": "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while",
    "ruby": "alias and begin break case class def do else elsif end ensure false for if in module next nil not or raise redo require rescue retry return self super then true undef unless until when while yield",
    "sql": "add alter and as asc begin by case create delete desc distinct do drop else elseif end exists false from function group having if in index insert into is join key left limit local nil not null on or order primary references repeat return right select set table then true union unique until update values where while",
    "c": "abstract auto bool boolean break byte case catch char class const constexpr continue def default delete do double echo else enum explicit extends extern false final finally float for foreach fun function if implements import include instanceof int interface internal long namespace new null nullptr object override package private protected public return short signed sizeof static string struct super switch template this throw throws trait true try typedef union unsigned use using val var virtual void volatile when where while",
    "json": "true false null", "toml": "true false", "css": "important",
]

/// The language of a file, from its name or its first line.
func language(_ file: String, _ text: String = "") -> String? {
    let name = (file as NSString).lastPathComponent.lowercased(), ending = (name as NSString).pathExtension
    if let family = families[ending.isEmpty ? name.replacingOccurrences(of: ".", with: "") : ending] { return family }
    if name.hasPrefix(".env") { return "shell" }
    guard text.hasPrefix("#!") else { return nil }
    let first = text.prefix { $0 != "\n" }
    return first.contains("python") ? "python" : first.contains("node") || first.contains("bun") || first.contains("deno") ? "js" : first.contains("ruby") ? "ruby" : "shell"
}

/// One pattern per language, tried from left to right, so a "//" inside a string stays a string.
/// shortcut: patterns, not a parser: a quote inside a JavaScript regex can color the rest of its line wrong. Use a real parser if that starts to matter.
private func pattern(_ language: String) -> String {
    let slashes = #"//[^\n]*|/\*[\s\S]*?(?:\*/|\z)"#, hash = #"(?<!\S)#[^\n]*"#
    let double = #""(?:[^"\\\n]|\\.)*+""#, single = #"'(?:[^'\\\n]|\\.)*+'"#, back = #"`(?:[^`\\]|\\[\s\S])*+`"#
    let quoted = "(?<!\\w)" + single // Not the one in "user's".
    let number = #"(?<number>\b(?:0[xX][0-9a-fA-F_]+|\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?)\b)"#
    let words = keywords[language].map { "(?<keyword>\(language == "sql" ? "(?i)" : "")(?<![\\w.$-])(?:\($0.replacingOccurrences(of: " ", with: "|")))(?![\\w-]))" }
    let function = #"(?<function>\b[A-Za-z_]\w*(?=\())"#
    func all(_ parts: String?...) -> String { parts.compactMap { $0 }.joined(separator: "|") }
    switch language {
    case "json": return all("(?<comment>\(slashes))", "(?<key>\(double)(?=\\s*:))", "(?<string>\(double))", number, words)
    case "yaml": return all("(?<comment>\(hash))", #"(?<key>^[ \t]*(?:- +)*[\w./@"'-]+(?=\s*:(?:\s|$)))"#, "(?<string>\(double)|\(quoted))", #"(?<number>(?<=[:-] )-?\d[\d.]*(?=\s*$))|(?<keyword>(?<=[:-] )(?:true|false|null|yes|no|on|off)(?=\s*(?:#|$)))"#)
    case "markdown": return all(#"(?<comment><!--[\s\S]*?(?:-->|\z))"#, #"(?<string>^[ \t]*`{3}[\s\S]*?(?:^[ \t]*`{3}|\z)|`[^`\n]+`)"#, #"(?<keyword>^#{1,6} [^\n]*)"#, #"(?<number>^[ \t]*(?:[-*+]|\d+\.)(?= ))"#, #"(?<function>(?<=\]\()[^)\s]+)"#, #"(?<key>^[\w-]+(?=: ))"#)
    case "toml": return all(#"(?<comment>(?<!\S)[#;][^\n]*)"#, #"(?<tag>^\s*\[[^\n]*\])"#, #"(?<key>^[ \t]*[\w."'-]+(?=\s*=))"#, "(?<string>\(double)|\(quoted))", number, words)
    case "html": return all(#"(?<comment><!--[\s\S]*?(?:-->|\z))"#, #"(?<tag></?[A-Za-z!?][\w:.-]*|[/?]?>)"#, #"(?<function>[\w:@.-]+(?==["'{]))"#, "(?<string>\(double)|\(single))")
    case "css": return all("(?<comment>/\\*[\\s\\S]*?(?:\\*/|\\z))", "(?<string>\(double)|\(single))", #"(?<keyword>@[\w-]+|!important)"#, #"(?<key>[\w-]+(?=\s*:[^:{]*;))"#, #"(?<number>#[0-9a-fA-F]{3,8}\b|\b\d+(?:\.\d+)?(?:[a-z]+|%)?)"#, function)
    case "python": return all("(?<comment>#[^\\n]*)", #"(?<string>"{3}[\s\S]*?(?:"{3}|\z)|'{3}[\s\S]*?(?:'{3}|\z)|"# + "\(double)|\(single))", number, words, function)
    case "ruby": return all("(?<comment>\(hash))", "(?<string>\(double)|\(single))", number, words, function)
    case "shell": return all("(?<comment>\(hash))", "(?<string>\(double)|\(quoted))", #"(?<number>\$\{[^}\n]*\}|\$[\w@#?*!]+)"#, #"(?<key>\b[A-Z_][A-Z0-9_]*(?==))"#, words, #"(?<function>(?<=\s)--?[A-Za-z][\w-]*)"#)
    case "sql": return all(#"(?<comment>--[^\n]*|/\*[\s\S]*?(?:\*/|\z))"#, "(?<string>\(double)|\(single))", number, words, function)
    case "js", "go": return all("(?<comment>\(slashes))", "(?<string>\(double)|\(single)|\(back))", number, words, function)
    // Here a single quote holds one character, or starts a Rust lifetime.
    default: return all("(?<comment>\(slashes))", #"(?<string>"{3}[\s\S]*?(?:"{3}|\z)|"# + double + #"|'(?:[^'\\\n]|\\[^'\n]{1,8}|\\')')"#, number, words, function)
    }
}

func highlight(_ code: String, _ language: String?, size: CGFloat = 12) -> NSMutableAttributedString {
    let result = NSMutableAttributedString(string: code, attributes: [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular), .foregroundColor: NSColor.labelColor])
    guard let language else { return result }
    let source = pattern(language), used = Paint.allCases.filter { source.contains("(?<\($0.rawValue)>") }
    guard let regex = try? NSRegularExpression(pattern: source, options: .anchorsMatchLines) else { assertionFailure(language); return result }
    regex.enumerateMatches(in: code, range: NSRange(location: 0, length: result.length)) { match, _, _ in
        guard let match, let paint = used.first(where: { match.range(withName: $0.rawValue).location != NSNotFound }) else { return }
        result.addAttribute(.foregroundColor, value: paint.color, range: match.range)
    }
    return result
}

// MARK: Markdown

/// Without a width, a block is as narrow as one letter.
private func wideBlock() -> NSTextBlock {
    let block = NSTextBlock()
    block.setContentWidth(100, type: .percentageValueType)
    return block
}

/// Apple's parser finds the blocks, this gives them their look.
func markdown(_ text: String) -> NSAttributedString {
    let result = NSMutableAttributedString()
    var body = text.replacingOccurrences(of: "\r\n", with: "\n")

    func codeBlock(_ code: String, _ language: String?) {
        let box = wideBlock(), style = NSMutableParagraphStyle()
        box.backgroundColor = .quaternarySystemFill
        box.setWidth(10, type: .absoluteValueType, for: .padding)
        style.textBlocks = [box]
        let block = highlight(code.hasSuffix("\n") ? code : code + "\n", language)
        block.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: block.length))
        result.append(block)
        result.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 6)])) // A gap: margins would get the box color too.
    }

    // The settings on top of a skill or agent.
    if body.hasPrefix("---\n"), let end = body.range(of: "\n---[ \t]*(\n|$)", options: .regularExpression, range: body.index(body.startIndex, offsetBy: 3)..<body.endIndex) {
        codeBlock(String(body[..<end.lowerBound].dropFirst(4)), "yaml")
        body = String(body[end.upperBound...])
    }
    guard let parsed = try? AttributedString(markdown: body, options: .init(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)) else {
        result.append(highlight(body, nil)); return result
    }

    // Runs that belong to the same block sit next to each other.
    var blocks: [(id: Int, parts: [PresentationIntent.IntentType], runs: [AttributedString.Runs.Run])] = []
    for run in parsed.runs {
        let parts = run.presentationIntent?.components ?? [], id = parts.first?.identity ?? -1
        if blocks.last?.id == id, id != -1 { blocks[blocks.count - 1].runs.append(run) } else { blocks.append((id, parts, [run])) }
    }

    var marked = Set<Int>(), tables: [Int: NSTextTable] = [:]
    for block in blocks {
        let raw = block.runs.map { String(parsed[$0.range].characters) }.joined()
        let style = NSMutableParagraphStyle(), line = NSMutableAttributedString()
        style.paragraphSpacing = 9; style.lineSpacing = 2
        var size: CGFloat = 13, weight = NSFont.Weight.regular, color = NSColor.labelColor
        var depth = 0, item: (id: Int, number: Int)?, isOrdered: Bool?, row = 0, isCode = false, isRule = false
        for part in block.parts { // From the inside out.
            switch part.kind {
            case .header(let level):
                size = [22, 18, 15][min(level, 3) - 1]; weight = .bold; style.paragraphSpacingBefore = result.length == 0 ? 0 : 10
            case .codeBlock(let hint):
                codeBlock(raw, hint.flatMap { language("x." + $0.lowercased()) }); isCode = true
            case .listItem(let number): if item == nil { item = (part.identity, number) }
            case .orderedList: depth += 1; if isOrdered == nil { isOrdered = true }
            case .unorderedList: depth += 1; if isOrdered == nil { isOrdered = false }
            case .blockQuote:
                let quote = wideBlock()
                quote.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX); quote.setBorderColor(.tertiaryLabelColor)
                quote.setWidth(12, type: .absoluteValueType, for: .padding, edge: .minX)
                style.textBlocks.insert(quote, at: 0); color = .secondaryLabelColor
            case .thematicBreak: isRule = true
            case .tableHeaderRow: weight = .semibold
            case .tableRow(let index): row = index
            case .table(let columns):
                guard case .tableCell(let column) = block.parts[0].kind else { continue }
                let table = tables[part.identity] ?? NSTextTable()
                table.numberOfColumns = columns.count; table.collapsesBorders = true; tables[part.identity] = table
                let cell = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                cell.setWidth(1, type: .absoluteValueType, for: .border); cell.setBorderColor(.separatorColor)
                cell.setWidth(6, type: .absoluteValueType, for: .padding)
                style.textBlocks = [cell]; style.paragraphSpacing = 0
            default: break
            }
        }
        if isCode { continue }
        if isRule {
            let rule = wideBlock()
            rule.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY); rule.setBorderColor(.separatorColor)
            style.textBlocks = [rule]
            result.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 6), .paragraphStyle: style])); continue
        }
        if let item {
            let indent = CGFloat(depth) * 20
            style.headIndent = indent; style.firstLineHeadIndent = indent; style.paragraphSpacing = 4
            if marked.insert(item.id).inserted {
                style.firstLineHeadIndent = indent - 16; style.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
                line.append(NSAttributedString(string: isOrdered == true ? "\(item.number).\t" : "•\t", attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.secondaryLabelColor]))
            }
        }
        for run in block.runs {
            var text = String(parsed[run.range].characters)
            let intent = run.inlinePresentationIntent ?? []
            var font = NSFont.systemFont(ofSize: size, weight: intent.contains(.stronglyEmphasized) ? .bold : weight)
            if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var look: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            if intent.contains(.lineBreak) { text = "\u{2028}" }
            if intent.contains(.softBreak) { text = " " }
            if intent.contains(.strikethrough) { look[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if intent.contains(.code) {
                font = .monospacedSystemFont(ofSize: size - 1, weight: weight); look[.backgroundColor] = NSColor.quaternarySystemFill
            }
            if intent.contains(.inlineHTML) || intent.contains(.blockHTML) {
                // Tags go, comments stay: text hidden from people is what you want to see in a skill.
                text = text.replacingOccurrences(of: "</?[A-Za-z][^>]*>", with: "", options: .regularExpression)
                if intent.contains(.blockHTML) { text = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\s*\n\\s*", with: "\u{2028}", options: .regularExpression) }
                if text.contains("<!--") { look[.foregroundColor] = Paint.comment.color }
            }
            if run.imageURL != nil { look[.foregroundColor] = NSColor.secondaryLabelColor }
            // Only web links: the file may come from a stranger.
            if let link = run.link, ["http", "https"].contains(link.scheme?.lowercased()) { look[.link] = link; look[.toolTip] = link.absoluteString }
            look[.font] = font
            line.append(NSAttributedString(string: text, attributes: look))
        }
        guard line.length > 0 else { continue }
        line.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: size)]))
        line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
        result.append(line)
    }
    return result
}

// MARK: Views

/// A line in one of the files.
struct Spot: Equatable { let file: String, line: Int }

/// Keeps wrapped text as wide as the pane, also when it opens or resizes.
private final class Pane: NSScrollView {
    var wraps = true
    override func tile() {
        super.tile()
        if wraps, let view = documentView, view.frame.width != contentSize.width { view.setFrameSize(NSSize(width: contentSize.width, height: view.frame.height)) }
    }
}

/// Scrollable, selectable text with Find (Command-F).
struct TextPane: NSViewRepresentable {
    let text: NSAttributedString
    /// Code scrolls sideways, prose wraps.
    let wraps: Bool
    /// The line to scroll to and mark.
    var line: Int?

    final class Shown { var text: NSAttributedString?, line: Int? }
    func makeCoordinator() -> Shown { Shown() }

    func makeNSView(context: Context) -> NSScrollView {
        // Tables and boxes need the older layout engine.
        let view = NSTextView(usingTextLayoutManager: false), scroll = Pane()
        view.isEditable = false; view.isSelectable = true; view.drawsBackground = false
        view.usesFindBar = true; view.isIncrementalSearchingEnabled = true
        view.textContainerInset = NSSize(width: 14, height: 14)
        view.isVerticallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        scroll.documentView = view; scroll.drawsBackground = false
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let scroll = scroll as? Pane, let view = scroll.documentView as? NSTextView, let container = view.textContainer, let storage = view.textStorage,
              context.coordinator.text !== text || context.coordinator.line != line else { return }
        context.coordinator.text = text; context.coordinator.line = line
        scroll.wraps = wraps
        view.isHorizontallyResizable = !wraps
        container.widthTracksTextView = wraps
        container.size = NSSize(width: wraps ? max(0, scroll.contentSize.width - 28) : .greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        scroll.tile()
        storage.setAttributedString(text)
        view.scroll(.zero)
        guard let line, line > 0 else { return }
        var range = NSRange(location: 0, length: 0)
        for _ in 0..<line where NSMaxRange(range) < storage.length { range = (storage.string as NSString).lineRange(for: NSRange(location: NSMaxRange(range), length: 0)) }
        storage.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.25), range: range)
        // After layout, or a file that just opened would not know its height yet.
        DispatchQueue.main.async {
            guard let layout = view.layoutManager else { return }
            layout.ensureLayout(for: container)
            let place = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: container)
            view.scroll(NSPoint(x: 0, y: max(0, place.minY - scroll.contentSize.height / 3)))
        }
    }
}

/// Shows a file, or any file in a folder.
struct FilesView: View {
    let root: String
    @Binding var spot: Spot?
    @State private var names: [String] = []
    @State private var name = ""
    @State private var showsSource = false
    @State private var content = Content.loading

    private enum Content { case loading, text(NSAttributedString, wraps: Bool), image(NSImage), note(String) }
    private struct Request: Equatable { let path: String, showsSource: Bool }

    private var path: String { name.isEmpty ? root : "\(root)/\(name)" }
    private var ending: String { (path as NSString).pathExtension.lowercased() }
    private var isMarkdown: Bool { language(path) == "markdown" }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if names.count > 1 {
                    Picker("File", selection: Binding(get: { name }, set: { spot = nil; name = $0 })) { ForEach(names, id: \.self) { Text($0) } }.labelsHidden().frame(maxWidth: 320, alignment: .leading).pointerStyle(.link)
                } else {
                    Text((path as NSString).lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if isMarkdown || ending == "svg" {
                    Picker("View", selection: $showsSource) { Text("Preview").tag(false); Text("Source").tag(true) }
                        .pickerStyle(.segmented).labelsHidden().fixedSize().pointerStyle(.link)
                }
                OpenButton(path: path)
            }
            .frame(height: 28).padding(.leading, 14).padding(.trailing, 48).padding(.vertical, 12)
            Divider()
            Group {
                switch content {
                case .loading: Color.clear
                case .text(let text, let wraps): TextPane(text: text, wraps: wraps, line: isMarkdown && !showsSource ? nil : spot?.line)
                case .image(let image): Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: max(image.size.width, 128), maxHeight: max(image.size.height, 128)).padding(20)
                case .note(let note): Text(note).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task {
            let root = root
            names = await Task.detached { readableFiles(root) }.value
            name = names.first ?? ""
        }
        .onChange(of: spot) {
            guard let spot else { return }
            if isDirectory(root) {
                if !names.contains(spot.file) { names.append(spot.file) }
                name = spot.file
            }
            showsSource = true
        }
        .task(id: Request(path: path, showsSource: showsSource)) {
            let path = path, ending = ending, isMarkdown = isMarkdown, showsSource = showsSource
            let loaded = await Task.detached { () -> Content in
                if isDirectory(path) { return .loading }
                guard let data = files.contents(atPath: path) else { return .note("Shed cannot read this file.") }
                if !(ending == "svg" && showsSource), ["png", "jpg", "jpeg", "gif", "webp", "svg", "icns", "ico", "heic", "bmp", "tiff"].contains(ending), let image = NSImage(data: data) { return .image(image) }
                if data.isEmpty { return .note("This file is empty.") }
                if data.prefix(4000).contains(0) { return .note("This is not a text file.") }
                let limit = 200_000, text = String(decoding: data.prefix(limit), as: UTF8.self)
                let result = NSMutableAttributedString(attributedString: isMarkdown && !showsSource ? markdown(text) : highlight(text, language(path, text)))
                if data.count > limit { result.append(highlight("\n\n… The file goes on. Open it in an editor to see the rest.", nil)) }
                return .text(result, wraps: isMarkdown || language(path, text) == nil)
            }.value
            if !Task.isCancelled { content = loaded }
        }
    }
}
