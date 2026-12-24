import SwiftUI

// The long two-column lists. SwiftUI builds every row anew while you scroll, which drops frames on a fast display.
// Here a native table reuses a screenful of rows, and each tile draws itself.

/// What a tile shows.
struct TileLook: Equatable {
    struct Badge: Equatable { var name: String, fallback = "person.2", address: String? = nil, size: CGFloat = 13, alpha: CGFloat = 1, tip: String }
    enum Mark { case menu, add, added }

    var title: String, about: String
    var icon: String, fallback: String, address: String?, iconSize: CGFloat = 34
    var badges: [Badge] = [], isReviewed = false, isOff = false, isWarning = false, isSelected = false
    var mark = Mark.menu, stage: Stage?
}

/// Headed groups of tiles, two to a line.
struct TileList<Part, ID: Hashable, Item: Identifiable, Head: View>: NSViewRepresentable {
    let parts: [Part], id: KeyPath<Part, ID>
    /// Above the first group and below the last, and between two groups.
    let margin: CGFloat, gap: CGFloat
    let items: (Part) -> [Item]
    let look: (Item) -> TileLook
    let open: (Item) -> Void
    var menu: ((Item) -> NSMenu)?
    @ViewBuilder let head: (Part) -> Head

    enum Row { case space(CGFloat), head(NSView, CGFloat), pair(Item, Item?) }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView(), scroll = NSScrollView()
        table.addTableColumn(NSTableColumn(identifier: .init("tiles")))
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.headerView = nil; table.style = .plain; table.backgroundColor = .clear; table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none; table.refusesFirstResponder = true
        table.dataSource = context.coordinator; table.delegate = context.coordinator
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.automaticallyAdjustsContentInsets = false
        context.coordinator.table = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.show(self) }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private var list: TileList, rows: [Row] = [], shown: [AnyHashable] = [], heads: [ID: NSHostingView<AnyView>] = [:]
        weak var table: NSTableView?

        init(_ list: TileList) { self.list = list }

        func show(_ new: TileList) {
            guard let table else { return }
            list = new
            var ids: [AnyHashable] = []
            rows = [.space(new.margin)]
            for (index, part) in new.parts.enumerated() {
                if index > 0 { rows.append(.space(new.gap - 1)) } // Each line of tiles adds a point above and below.
                let view = AnyView(new.head(part).frame(maxWidth: .infinity, alignment: .leading).centeredColumn()), key = part[keyPath: new.id]
                let head = heads[key] ?? NSHostingView(rootView: view)
                if heads[key] == nil { heads[key] = head } else { head.rootView = view }
                let height = head.fittingSize.height
                if height > 0 { rows += [.head(head, height), .space(7)] }
                let items = new.items(part)
                ids.append(key); ids += items.map { AnyHashable($0.id) }
                rows += stride(from: 0, to: items.count, by: 2).map { .pair(items[$0], $0 + 1 < items.count ? items[$0 + 1] : nil) }
            }
            rows.append(.space(new.margin))
            let before = tiles(), left = Set(shown).subtracting(ids)
            // Only what was just removed slides shut. Search and filters change the list at once.
            let isClosing = before.contains { $0.look?.stage != nil && left.contains($0.id) } && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let places = isClosing ? Dictionary(before.map { ($0.id, $0.convert($0.bounds, to: table).origin) }) { a, _ in a } : [:]
            if ids == shown {
                table.enumerateAvailableRowViews { _, row in
                    if case .pair(let a, let b) = rows[row], let pair = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? TilePair { fill(pair, a, b) }
                }
                return
            }
            shown = ids
            table.reloadData()
            guard isClosing else { return }
            table.layoutSubtreeIfNeeded()
            table.enumerateAvailableRowViews { row, _ in row.clipsToBounds = false } // Or a tile from the row below stays hidden until it is in place.
            for tile in tiles() {
                guard let old = places[tile.id] else { continue }
                let new = tile.convert(tile.bounds, to: table).origin, slide = CABasicAnimation(keyPath: "position")
                guard old != new else { continue }
                slide.isAdditive = true; slide.duration = 0.3; slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                slide.fromValue = NSPoint(x: old.x - new.x, y: old.y - new.y); slide.toValue = NSPoint.zero
                tile.layer?.add(slide, forKey: "slide")
            }
        }

        /// The tiles on screen.
        private func tiles() -> [TileView] {
            var all: [TileView] = []
            table?.enumerateAvailableRowViews { row, _ in all += (row.view(atColumn: 0) as? TilePair)?.tiles.filter { !$0.isHidden } ?? [] }
            return all
        }

        private func fill(_ pair: TilePair, _ a: Item, _ b: Item?) {
            for (tile, item) in zip(pair.tiles, [a, b]) {
                tile.isHidden = item == nil
                guard let item else { continue }
                tile.id = item.id
                tile.open = { [weak self] in self?.list.open(item) }
                tile.options = { [weak self] in self?.list.menu?(item) }
                tile.look = list.look(item)
            }
        }

        func numberOfRows(in table: NSTableView) -> Int { rows.count }
        func tableView(_ table: NSTableView, heightOfRow row: Int) -> CGFloat {
            switch rows[row] { case .space(let height), .head(_, let height): max(1, height); case .pair: 68 }
        }
        func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            switch rows[row] {
            case .space: return nil
            case .head(let view, _): return view
            case .pair(let a, let b):
                let name = NSUserInterfaceItemIdentifier("pair"), pair = table.makeView(withIdentifier: name, owner: nil) as? TilePair ?? TilePair()
                pair.identifier = name
                fill(pair, a, b)
                return pair
            }
        }
    }
}

private final class TilePair: NSView {
    let tiles = [TileView(), TileView()]
    override var isFlipped: Bool { true }

    init() { super.init(frame: .zero); tiles.forEach(addSubview) }
    required init?(coder: NSCoder) { nil }

    /// The same column as `centeredColumn()`.
    override func layout() {
        super.layout()
        let width = min(820, bounds.width - 40), half = (width - 8) / 2, start = (bounds.width - width) / 2
        for (index, tile) in tiles.enumerated() { tile.frame = NSRect(x: start + CGFloat(index) * (half + 8), y: 1, width: half, height: 66) }
    }
}

/// One thing in a two-column list. The marketplace and the installed pages look the same because of it.
final class TileView: NSView, NSViewToolTipOwner {
    fileprivate(set) var id = AnyHashable(0)
    fileprivate var open: () -> Void = {}, options: () -> NSMenu? = { nil }
    var look: TileLook? { didSet { if look != oldValue { changed(from: oldValue) } } }

    private var isHovering = false, isOnMark = false
    private var spinner: NSProgressIndicator?
    private var tips: [(NSRect, String)] = []
    /// Kept while it is open.
    private var menuShown: NSMenu?
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.contentsFormat = .RGBA8Uint
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityHelp("Shows details")
    }
    required init?(coder: NSCoder) { nil }

    private var markRect: NSRect { NSRect(x: bounds.maxX - 38, y: (bounds.height - 28) / 2, width: 28, height: 28) }

    private func changed(from old: TileLook?) {
        guard let look else { return }
        needsDisplay = true
        setAccessibilityLabel(look.title)
        setAccessibilityValue(look.stage == .working ? "Working" : look.stage == .done ? "Done" : look.isOff ? "Off" : look.mark == .added ? "Installed" : look.mark == .add ? "Not installed" : nil)
        if look.stage == .working {
            let spinner = spinner ?? NSProgressIndicator()
            spinner.style = .spinning; spinner.controlSize = .small
            if self.spinner == nil { addSubview(spinner); self.spinner = spinner }
            spinner.isHidden = false; spinner.startAnimation(nil); needsLayout = true
        } else { spinner?.stopAnimation(nil); spinner?.isHidden = true }
        for address in Set([look.address] + look.badges.map(\.address)).compactMap({ $0 }) where Logos.known(address) == nil {
            Task { [weak self] in if await Logos.load(address) != nil { self?.needsDisplay = true } }
        }
    }

    override func layout() { super.layout(); spinner?.frame = markRect.insetBy(dx: 6, dy: 6) }
    override func setFrameSize(_ size: NSSize) { let old = frame.size; super.setFrameSize(size); if size != old { needsDisplay = true; needsLayout = true } }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) {
        guard let look, let context = NSGraphicsContext.current?.cgContext else { return }
        if look.isSelected || isHovering {
            (look.isSelected ? NSColor.controlAccentColor.withAlphaComponent(0.18) : NSColor.labelColor.withAlphaComponent(0.06)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        }
        drawMark(look)
        if look.stage != nil { context.setAlpha(0.5) }
        let size = look.iconSize, middle = NSRect(x: 10 + (40 - size) / 2, y: (bounds.height - size) / 2, width: size, height: size)
        context.saveGState()
        if look.isOff { context.setAlpha(look.stage == nil ? 0.45 : 0.25) }
        if let logo = look.address.flatMap(Logos.known) { paint(logo, in: middle, radius: size * 0.22) } else { BrandIcon.draw(look.icon, fallback: look.fallback, in: middle) }
        context.restoreGState()

        let left: CGFloat = 62, width = markRect.minX - 4 - left
        let off = CTLineCreateWithAttributedString(NSAttributedString(string: "Off", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor])), offWidth = off.width + 12
        let extras = look.badges.reduce(0) { $0 + $1.size + 3 } + (look.isReviewed ? 16 : 0) + (look.isOff ? offWidth + 3 : 0)
        let title = CTLineCreateWithAttributedString(NSAttributedString(string: look.title, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor])).fitted(to: width - extras - 5, .middle)
        let about = wrapped(aboutText(look), width: width), titleWidth = ceil(title.width)
        let top = (bounds.height - 18 - CGFloat(about.count) * 15) / 2
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        title.draw(in: context, at: NSPoint(x: left, y: top + 12.5))
        for (index, line) in about.enumerated() { line.draw(in: context, at: NSPoint(x: left, y: top + 18 + CGFloat(index) * 15 + 11.5)) }

        var x = left + titleWidth + 5
        let line = top + 8
        removeAllToolTips(); tips = []
        if look.isReviewed {
            let rect = NSRect(x: x, y: line - 6.5, width: 13, height: 13)
            paintSymbol("checkmark.seal.fill", in: rect, color: .systemBlue)
            tips.append((rect, "Reviewed")); x += 16
        }
        for badge in look.badges {
            let rect = NSRect(x: x, y: line - badge.size / 2, width: badge.size, height: badge.size)
            context.saveGState()
            context.setAlpha(badge.alpha * (look.stage == nil ? 1 : 0.5))
            if let logo = badge.address.flatMap(Logos.known) { paint(logo, in: rect, radius: badge.size * 0.22) } else { BrandIcon.draw(badge.name, fallback: badge.fallback, in: rect) }
            context.restoreGState()
            tips.append((rect, badge.tip)); x += badge.size + 3
        }
        for (rect, _) in tips { addToolTip(rect, owner: self, userData: nil) }
        if look.isOff {
            let pill = NSRect(x: x + 2, y: line - 7, width: offWidth, height: 14)
            NSColor.labelColor.withAlphaComponent(0.1).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 7, yRadius: 7).fill()
            off.draw(in: context, at: NSPoint(x: pill.minX + 6, y: pill.maxY - 3.5))
        }
    }

    /// Two lines at most, the last one cut off when there is more.
    private func wrapped(_ text: NSAttributedString, width: CGFloat) -> [CTLine] {
        guard text.length > 0 else { return [] }
        let setter = CTTypesetterCreateWithAttributedString(text), first = CTTypesetterSuggestLineBreak(setter, 0, width)
        let line = CTTypesetterCreateLine(setter, CFRange(location: 0, length: first))
        return first < text.length ? [line, CTTypesetterCreateLine(setter, CFRange(location: first, length: 0)).fitted(to: width, .end)] : [line]
    }

    private func drawMark(_ look: TileLook) {
        func symbol(_ name: String, _ size: CGFloat, _ color: NSColor) {
            paintSymbol(name, in: markRect.insetBy(dx: (28 - size) / 2, dy: (28 - size) / 2), color: color)
        }
        if look.stage == .done { return symbol("checkmark.circle.fill", 18, .systemGreen) }
        if look.stage == .working { return }
        let isLit = isOnMark && look.mark == .menu
        if isLit || look.mark == .add {
            NSColor.labelColor.withAlphaComponent(isLit ? 0.12 : 0.07).setFill()
            NSBezierPath(roundedRect: markRect, xRadius: isLit ? 6 : 14, yRadius: isLit ? 6 : 14).fill()
        }
        switch look.mark { case .menu: symbol("ellipsis", 14, .secondaryLabelColor); case .add: symbol("plus", 12, .secondaryLabelColor); case .added: symbol("checkmark", 13, .systemGreen) }
    }

    private func aboutText(_ look: TileLook) -> NSAttributedString {
        let result = NSMutableAttributedString(), font = NSFont.systemFont(ofSize: 12), color = look.isWarning ? NSColor.systemOrange : .secondaryLabelColor
        // Two lines hold about 100 letters. Some descriptions have thousands, and measuring those is what takes the time.
        let text = described(String(look.about.prefix(200)).replacing("\n", with: " "))
        for run in text.runs {
            let isCode = run.inlinePresentationIntent == .code
            result.append(NSAttributedString(string: String(text[run.range].characters), attributes: [.font: isCode ? NSFont.monospacedSystemFont(ofSize: 11, weight: .regular) : font, .foregroundColor: color]
                .merging(isCode ? [codeBox: NSColor.labelColor.withAlphaComponent(0.1)] : [:]) { $1 }))
        }
        return result
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String { tips.first { $0.0.contains(point) }?.1 ?? "" }

    // MARK: Clicks and keys

    private func hover(_ event: NSEvent?) {
        let point = event.map { convert($0.locationInWindow, from: nil) }, on = point.map(bounds.contains) ?? false, mark = point.map(markRect.contains) ?? false
        if on != isHovering || mark != isOnMark { isHovering = on; isOnMark = mark; needsDisplay = true }
    }
    override func mouseEntered(with event: NSEvent) { hover(event) }
    override func mouseMoved(with event: NSEvent) { hover(event) }
    override func mouseExited(with event: NSEvent) { hover(nil) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseDown(with event: NSEvent) { if markRect.contains(convert(event.locationInWindow, from: nil)) { showOptions() } }
    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point), !(look?.mark == .menu && markRect.contains(point)) { open() }
    }
    @discardableResult private func showOptions() -> Bool {
        guard look?.mark == .menu, look?.stage == nil, let menu = options() else { return false }
        menuShown = menu
        menu.popUp(positioning: nil, at: NSPoint(x: markRect.minX, y: markRect.maxY + 4), in: self)
        return true
    }

    override var acceptsFirstResponder: Bool { NSApp.isFullKeyboardAccessEnabled }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill() }
    override func keyDown(with event: NSEvent) { if [36, 49].contains(event.keyCode) { open() } else { super.keyDown(with: event) } }
    override func accessibilityPerformPress() -> Bool { open(); return true }
    override func accessibilityPerformShowMenu() -> Bool { showOptions() }
}

private let codeBox = NSAttributedString.Key("codeBox")

private extension CTLine {
    var width: CGFloat { CTLineGetTypographicBounds(self, nil, nil, nil) }

    func fitted(to width: CGFloat, _ cut: CTLineTruncationType) -> CTLine {
        guard self.width > width, let run = (CTLineGetGlyphRuns(self) as? [CTRun])?.first else { return self }
        let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: CTRunGetAttributes(run) as? [NSAttributedString.Key: Any]))
        return CTLineCreateTruncatedLine(self, width, cut, dots) ?? self
    }

    func draw(in context: CGContext, at point: NSPoint) {
        for run in CTLineGetGlyphRuns(self) as? [CTRun] ?? [] {
            let looks = CTRunGetAttributes(run) as NSDictionary, range = CTRunGetStringRange(run)
            // Its own background is not placed right in a view that counts from the top.
            guard let color = looks[codeBox] as? NSColor else { continue }
            color.setFill()
            NSRect(x: point.x + CTLineGetOffsetForStringIndex(self, range.location, nil), y: point.y - 11, width: CTRunGetTypographicBounds(run, CFRange(), nil, nil, nil), height: 14).fill()
        }
        context.textPosition = point
        CTLineDraw(self, context)
    }
}

/// Small pictures, ready to copy to the screen. Making them from their shapes each time is slow.
@MainActor private let pictures = NSCache<NSString, Picture>()
/// Holds on to the original, so no other image can get its identity.
private final class Picture { let original: NSImage, small: NSImage; init(_ original: NSImage, _ small: NSImage) { self.original = original; self.small = small } }

/// Fits a picture in a square. One-color ones take a color.
@MainActor func paint(_ image: NSImage, in square: NSRect, color: NSColor = .labelColor, radius: CGFloat = 0) {
    guard image.size.width > 0, image.size.height > 0 else { return }
    let look = NSAppearance.currentDrawing().name.rawValue
    let key = "\(ObjectIdentifier(image)) \(square.width) \(radius) \(image.isTemplate ? "\(color) \(look)" : "")" as NSString
    let small = pictures.object(forKey: key)?.small ?? {
        let scale = min(square.width / image.size.width, square.height / image.size.height), size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let rect = NSRect(x: (square.width - size.width) / 2, y: (square.height - size.height) / 2, width: size.width, height: size.height)
        // Two pixels to a point, for sharp edges.
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(square.width * 2)), pixelsHigh: Int(ceil(square.height * 2)), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = { bitmap.size = square.size; return NSGraphicsContext(bitmapImageRep: bitmap) }() else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        if radius > 0 { NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip() }
        image.draw(in: rect)
        if image.isTemplate { color.setFill(); rect.fill(using: .sourceAtop) }
        NSGraphicsContext.restoreGraphicsState()
        let result = NSImage(size: square.size)
        result.addRepresentation(bitmap)
        pictures.setObject(Picture(image, result), forKey: key)
        return result
    }()
    small.draw(in: square, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

@MainActor private var symbols: [String: NSImage] = [:]
@MainActor private func paintSymbol(_ name: String, in square: NSRect, color: NSColor) {
    if symbols[name] == nil { symbols[name] = NSImage(systemSymbolName: name, accessibilityDescription: nil) }
    symbols[name].map { paint($0, in: square, color: color) }
}

extension BrandIcon {
    /// The same picture as the view, for a tile that draws itself.
    @MainActor static func draw(_ name: String, fallback: String, in rect: NSRect) {
        if let image = image(name) {
            // Mac app icons have empty space around them.
            let isApp = image.representations.count > 1, grow = isApp ? rect.width * 0.1 : 0
            return paint(image, in: rect.insetBy(dx: -grow, dy: -grow), radius: isApp ? rect.width * 0.24 : 0)
        }
        if let line = image("line-\(fallback)") { return paint(line, in: rect.insetBy(dx: rect.width * 0.04, dy: rect.width * 0.04), color: LineIcon.colors[fallback].map { NSColor($0) } ?? .secondaryLabelColor) }
        paintSymbol(name == "ripgrep" ? "text.magnifyingglass" : fallback, in: rect.insetBy(dx: rect.width * 0.08, dy: rect.width * 0.08), color: .secondaryLabelColor)
    }
}
