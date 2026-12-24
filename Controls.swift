import SwiftUI

// Everything clickable looks clickable: the hand cursor, plus an underline, a highlight or a tinted row.

private struct Hover<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    var body: some View {
        content(isHovering && isEnabled).onHover { isHovering = $0 }.pointerStyle(isEnabled ? .link : nil)
    }
}

extension View {
    /// Text that opens something.
    func linkHover() -> some View { Hover { underline($0).brightness($0 ? 0.15 : 0) } }

    /// A whole row that opens something.
    func rowHover(isSelected: Bool = false) -> some View {
        Hover { isHovering in
            background { Rectangle().fill(isSelected ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.primary.opacity(isHovering ? 0.06 : 0))) }
        }
    }
}

/// A small icon with a round highlight under the pointer.
struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hover { isHovering in
            configuration.label.labelStyle(.iconOnly).foregroundStyle(.secondary).padding(5)
                .background(.primary.opacity(configuration.isPressed ? 0.2 : isHovering ? 0.12 : 0), in: .rect(cornerRadius: 6)).contentShape(.rect)
        }
    }
}

// MARK: Open in…

/// The apps to open a path in, with their icons. The last pick becomes the main button's app.
struct OpenItems: View {
    let path: String
    @AppStorage("opener") private var preferred = "Finder"

    var body: some View {
        ForEach(Opener.all(path)) { opener in
            Button { if !Opener.isProgram(path) { preferred = opener.name }; opener.open(path) } label: { Label { Text(opener.name) } icon: { Image(nsImage: opener.icon) } }
        }
        Divider()
        Button("Copy Path", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
    }
}

/// A name that asks where to open its file or folder.
struct OpenMenu<Content: View>: View {
    let path: String
    @ViewBuilder let label: Content

    var body: some View {
        Menu { OpenItems(path: path).labelStyle(.titleAndIcon) } label: { label.contentShape(.rect) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
            .linkHover().accessibilityHint("Choose where to open it")
    }
}

/// Opens with the app used last. The arrow next to it picks another one.
struct OpenButton: View {
    let path: String
    var showsTitle = true
    @AppStorage("opener") private var preferred = "Finder"

    private func label(_ opener: Opener) -> String { opener.app.path == path ? "Open \(opener.name)" : "Open in \(opener.name)" }

    var body: some View {
        let openers = Opener.all(path), opener = openers.first { $0.name == preferred && !Opener.isProgram(path) } ?? openers[0]
        HStack(spacing: 0) {
            Button { opener.open(path) } label: {
                HStack(spacing: 5) {
                    Image(nsImage: opener.icon)
                    if showsTitle { Text("Open") }
                }
                .padding(.horizontal, 7).frame(height: 24)
            }
            .buttonStyle(SegmentStyle()).help(label(opener)).accessibilityLabel(label(opener))
            Divider().frame(height: 24)
            Menu { OpenItems(path: path).labelStyle(.titleAndIcon) } label: {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).frame(width: 20, height: 24)
            }
            .menuStyle(.button).buttonStyle(SegmentStyle()).menuIndicator(.hidden).help("Open in…").accessibilityLabel("Open in another app")
        }
        .fixedSize().background(.primary.opacity(0.06)).clipShape(.rect(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.14)) }
    }
}

private struct SegmentStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hover { isHovering in
            configuration.label.font(.callout).background(.primary.opacity(configuration.isPressed ? 0.2 : isHovering ? 0.1 : 0)).contentShape(.rect)
        }
    }
}

// MARK: Lists

/// One thing in a two-column list. The marketplace and the installed pages look the same because of it.
struct Tile<Icon: View, Badges: View, Trailing: View>: View {
    let title: String, about: String
    var isSelected = false, isWarning = false
    let action: () -> Void
    @ViewBuilder let icon: Icon
    @ViewBuilder let badges: Badges
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 4) {
            Button(action: action) {
                HStack(spacing: 12) {
                    icon
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) { Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle); badges }
                        Text(described(about)).font(.callout).foregroundStyle(isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint("Shows details")
            trailing
        }
        .padding(.horizontal, 10).rowHover(isSelected: isSelected).clipShape(.rect(cornerRadius: 12))
    }
}

let twoColumns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

/// A filter above a list.
struct Chip<Icon: View>: View {
    let title: String, count: Int, isOn: Bool
    let action: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                icon
                Text(title).fontWeight(isOn ? .semibold : .regular)
                Text(count.formatted()).foregroundStyle(.secondary).font(.caption.monospacedDigit())
            }
            .padding(.horizontal, 11).frame(height: 30).contentShape(.capsule)
            .background(.primary.opacity(isOn ? 0.14 : 0), in: .capsule)
        }
        .buttonStyle(.plain).linkHover().accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var hint = ""
    var submit: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text).accessibilityLabel(prompt).textFieldStyle(.plain).font(.title3).onSubmit(submit)
            if !text.isEmpty {
                Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }.buttonStyle(IconButtonStyle())
            }
        }
        .padding(.horizontal, 12).frame(height: 38)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.1)) }
    }
}

/// A heading with something on the right.
struct SectionHead<Trailing: View>: View {
    let title: String
    var about = ""
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if !about.isEmpty { Text(about).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 4)
    }
}
