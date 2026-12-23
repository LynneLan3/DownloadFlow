import AppKit
import CoreGraphics

// MARK: - Colors & theme helpers

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                  green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                  blue: CGFloat(hex & 0xFF) / 255.0,
                  alpha: alpha)
    }

    static func dyn(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: alpha)
        }
    }
}

enum DFTheme {
    static let panelBG = NSColor.dyn(0xF7F8FB, 0x1C1D22, alpha: 0.975)
    static let panelBorder = NSColor.dyn(0x000000, 0xFFFFFF, alpha: 0.13)
    static let cardBG = NSColor.dyn(0xFFFFFF, 0x2A2C33, alpha: 1.0)
    static let chipBG = NSColor.dyn(0x000000, 0xFFFFFF, alpha: 0.07)
    static let textPrimary = NSColor.labelColor
    static let textSecondary = NSColor.secondaryLabelColor
    static let accent = NSColor.controlAccentColor

    static func badgeColor(ext: String) -> NSColor {
        switch ext.lowercased() {
        case "csv", "tsv", "xls", "xlsx": return .dyn(0x0B7A4B, 0x4FD1A0)
        case "pdf": return .dyn(0xC0392B, 0xFF7B6B)
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "bmp", "tiff": return .dyn(0x6D3BE0, 0xB794FF)
        case "zip", "zipx", "rar", "7z", "tar", "gz", "tgz": return .dyn(0xB35A00, 0xFFA657)
        case "txt", "md", "json", "xml", "doc", "docx", "rtf", "html", "css", "js", "py", "swift": return .dyn(0x2F54C9, 0x8FA9FF)
        default: return .dyn(0x4B5563, 0xA7B0BF)
        }
    }

    static func shortExt(_ ext: String) -> String {
        let e = ext.uppercased()
        if e.isEmpty { return "FILE" }
        return String(e.prefix(4))
    }

    static func sizeText(_ bytes: UInt64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.2f MB", mb) }
        return String(format: "%.2f GB", mb / 1024.0)
    }

    static func makeLabel(_ text: String, font: NSFont, color: NSColor,
                          truncate: NSLineBreakMode = .byTruncatingMiddle) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = font
        l.textColor = color
        l.isSelectable = false
        l.isEditable = false
        l.drawsBackground = false
        l.isBordered = false
        l.lineBreakMode = truncate
        l.maximumNumberOfLines = 1
        l.cell?.usesSingleLineMode = true
        l.cell?.truncatesLastVisibleLine = true
        l.cell?.lineBreakMode = truncate
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    static func makeWrappingLabel(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = font
        l.textColor = color
        l.isSelectable = false
        l.isEditable = false
        l.drawsBackground = false
        l.isBordered = false
        l.lineBreakMode = .byWordWrapping
        l.maximumNumberOfLines = 0
        l.cell?.wraps = true
        return l
    }

    /// 44x44 file card used as the drag image.
    static func dragBadge(ext: String, count: Int) -> NSImage {
        let size = NSSize(width: 44, height: 44)
        let color = badgeColor(ext: ext)
        let label = shortExt(ext)
        let img = NSImage(size: size, flipped: false) { _ in
            let rect = NSRect(x: 2, y: 2, width: 40, height: 40)
            let path = NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9)
            NSColor.white.setFill()
            path.fill()
            color.setStroke()
            path.lineWidth = 1.5
            path.stroke()

            let ps = NSMutableParagraphStyle()
            ps.alignment = .center
            let fs: CGFloat = label.count > 3 ? 9 : 10.5
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fs, weight: .heavy),
                .foregroundColor: color,
                .paragraphStyle: ps
            ]
            let s = label as NSString
            let sz = s.size(withAttributes: attrs)
            s.draw(at: NSPoint(x: rect.midX - sz.width / 2, y: rect.midY - sz.height / 2), withAttributes: attrs)

            if count > 1 {
                let b = NSRect(x: 26, y: 26, width: 17, height: 17)
                NSColor.controlAccentColor.setFill()
                NSBezierPath(ovalIn: b).fill()
                let ca: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 9.5, weight: .bold),
                    .foregroundColor: NSColor.white,
                    .paragraphStyle: ps
                ]
                let cs = "\(count)" as NSString
                let csz = cs.size(withAttributes: ca)
                cs.draw(at: NSPoint(x: b.midX - csz.width / 2, y: b.midY - csz.height / 2), withAttributes: ca)
            }
            return true
        }
        return img
    }
}

// MARK: - Basic views

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

class ClickableView: FlippedView {
    var onClick: (() -> Void)?
    fileprivate var isPressed = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(p)
        if inside != isPressed {
            isPressed = inside
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        needsDisplay = true
        let p = convert(event.locationInWindow, from: nil)
        if wasPressed && bounds.contains(p) {
            onClick?()
        }
    }
}

final class TextButton: ClickableView {
    private let title: String
    private let font: NSFont
    private let color: NSColor
    private let pill: NSColor?

    init(title: String, font: NSFont, color: NSColor, pill: NSColor? = nil, onClick: (() -> Void)? = nil) {
        self.title = title
        self.font = font
        self.color = color
        self.pill = pill
        super.init(frame: .zero)
        self.onClick = onClick
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func draw(_ dirtyRect: NSRect) {
        if let pill {
            // Keep the dynamic color's own alpha (withAlphaComponent(1) would turn the tint into solid black).
            (isPressed ? NSColor.dyn(0x000000, 0xFFFFFF, alpha: 0.20) : pill).setFill()
            let r = min(bounds.width, bounds.height) / 2
            NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
        }
        let ps = NSMutableParagraphStyle()
        ps.alignment = .center
        ps.lineBreakMode = .byClipping
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: isPressed ? color.withAlphaComponent(0.45) : color,
            .paragraphStyle: ps
        ]
        let s = title as NSString
        let sz = s.size(withAttributes: attrs)
        s.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2), withAttributes: attrs)
    }
}

final class BadgeView: FlippedView {
    private let text: String
    private let color: NSColor
    private let fontSize: CGFloat
    private let radius: CGFloat

    init(text: String, color: NSColor, fontSize: CGFloat, radius: CGFloat) {
        self.text = text
        self.color = color
        self.fontSize = fontSize
        self.radius = radius
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func draw(_ dirtyRect: NSRect) {
        color.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        let ps = NSMutableParagraphStyle()
        ps.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .heavy),
            .foregroundColor: color,
            .paragraphStyle: ps,
            .kern: 0.3
        ]
        let s = text as NSString
        let sz = s.size(withAttributes: attrs)
        s.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2 - 0.5),
               withAttributes: attrs)
    }
}

// MARK: - Entry row (drag source)

/// One file row. Plain-file rows are the whole draggable item; ZIP entry rows
/// toggle selection on click and start a drag session when pulled.
final class EntryRowView: FlippedView {
    let ext: String
    let displayName: String
    let detailText: String
    let selectable: Bool
    let entry: ZipEntry?
    let fileURL: URL?
    let trailingInset: CGFloat

    var isSelected: Bool {
        didSet { if oldValue != isSelected { needsDisplay = true } }
    }
    var onToggle: (() -> Void)?
    var onDragStart: ((EntryRowView, NSEvent) -> Void)?

    private var mouseDownPoint: NSPoint?
    private var dragStarted = false

    init(ext: String, displayName: String, detailText: String, entry: ZipEntry?,
         fileURL: URL?, selectable: Bool, selected: Bool, trailingInset: CGFloat = 12) {
        self.ext = ext
        self.displayName = displayName
        self.detailText = detailText
        self.entry = entry
        self.fileURL = fileURL
        self.selectable = selectable
        self.isSelected = selected
        self.trailingInset = trailingInset
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        dragStarted = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragStarted, let down = mouseDownPoint else { return }
        let p = convert(event.locationInWindow, from: nil)
        if hypot(p.x - down.x, p.y - down.y) > 3.0 {
            dragStarted = true
            onDragStart?(self, event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if !dragStarted, mouseDownPoint != nil {
            let p = convert(event.locationInWindow, from: nil)
            if bounds.contains(p), selectable {
                onToggle?()
            }
        }
        mouseDownPoint = nil
        dragStarted = false
    }

    override func draw(_ dirtyRect: NSRect) {
        // Row background
        let bgRect = selectable ? bounds.insetBy(dx: 0, dy: 1) : bounds
        let corner: CGFloat = selectable ? 10 : 12
        let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: corner, yRadius: corner)
        if selectable && isSelected {
            NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
            bgPath.fill()
        } else {
            DFTheme.cardBG.setFill()
            bgPath.fill()
        }

        // Checkbox (ZIP entries only)
        var textX: CGFloat = 58
        if selectable {
            let cbSize: CGFloat = 17
            let cbRect = NSRect(x: 12, y: (bounds.height - cbSize) / 2, width: cbSize, height: cbSize)
            let cbPath = NSBezierPath(ovalIn: cbRect)
            if isSelected {
                NSColor.controlAccentColor.setFill()
                cbPath.fill()
                let ps = NSMutableParagraphStyle()
                ps.alignment = .center
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: .bold),
                    .foregroundColor: NSColor.white,
                    .paragraphStyle: ps
                ]
                let s = "✓" as NSString
                let sz = s.size(withAttributes: attrs)
                s.draw(at: NSPoint(x: cbRect.midX - sz.width / 2, y: cbRect.midY - sz.height / 2 - 0.5),
                       withAttributes: attrs)
            } else {
                NSColor.dyn(0x9AA3B2, 0x6B7280).setStroke()
                cbPath.lineWidth = 1.5
                cbPath.stroke()
            }
            textX = 74
        }

        // Type badge
        let color = DFTheme.badgeColor(ext: ext)
        let badgeRect: NSRect
        if selectable {
            badgeRect = NSRect(x: 38, y: (bounds.height - 22) / 2, width: 30, height: 22)
        } else {
            badgeRect = NSRect(x: 12, y: (bounds.height - 28) / 2, width: 36, height: 28)
        }
        color.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 6, yRadius: 6).fill()
        do {
            let ps = NSMutableParagraphStyle()
            ps.alignment = .center
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: selectable ? 9.0 : 9.5, weight: .heavy),
                .foregroundColor: color,
                .paragraphStyle: ps
            ]
            let s = DFTheme.shortExt(ext) as NSString
            let sz = s.size(withAttributes: attrs)
            s.draw(at: NSPoint(x: badgeRect.midX - sz.width / 2, y: badgeRect.midY - sz.height / 2 - 0.5),
                   withAttributes: attrs)
        }

        // Name + detail (vertically centered inside the row/card)
        let textWidth = bounds.width - textX - trailingInset
        let nameY: CGFloat = (bounds.height - 34) / 2
        let detailY: CGFloat = nameY + 17
        let namePS = NSMutableParagraphStyle()
        namePS.lineBreakMode = .byTruncatingMiddle
        let nameAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: selectable ? 12.5 : 13, weight: .medium),
            .foregroundColor: DFTheme.textPrimary,
            .paragraphStyle: namePS
        ]
        let nameStr = displayName as NSString
        nameStr.draw(with: NSRect(x: textX, y: nameY, width: textWidth, height: 17),
                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                     attributes: nameAttrs)

        let detailPS = NSMutableParagraphStyle()
        detailPS.lineBreakMode = .byTruncatingMiddle
        let detailAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: DFTheme.textSecondary,
            .paragraphStyle: detailPS
        ]
        let detailStr = detailText as NSString
        detailStr.draw(with: NSRect(x: textX, y: detailY, width: textWidth, height: 14),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                       attributes: detailAttrs)
    }
}

// MARK: - Panel window

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // Must sit above full-screen content from other apps (statusBar/floating sit below it on macOS 26),
        // and declare canJoinAllApplications so the panel can join OTHER apps' full-screen Spaces.
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isMovable = false
        isMovableByWindowBackground = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        acceptsMouseMovedEvents = true
    }
}

final class PanelRootView: FlippedView {
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = 16
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        DFTheme.panelBG.setFill()
        path.fill()
        DFTheme.panelBorder.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

// MARK: - Panel controller

final class PanelController: NSObject, NSDraggingSource {
    static let panelWidth: CGFloat = 380
    static let sidePad: CGFloat = 12
    private var contentWidth: CGFloat { Self.panelWidth - Self.sidePad * 2 }

    private final class SectionState {
        let item: DownloadItem
        var rows: [Int: EntryRowView] = [:]
        var footerLabel: NSTextField?
        init(item: DownloadItem) { self.item = item }
    }

    private let panel: FloatingPanel
    private let root = PanelRootView()
    private let scrollView = NSScrollView()
    private let docView = FlippedView()
    private let cacheBase: URL

    private var items: [DownloadItem] = []      // newest first
    private var sectionStates: [UUID: SectionState] = [:]

    private var activeDragNames: [String] = []
    private var activeDragItem: String = ""
    private var activeDragVia: String = ""

    override init() {
        cacheBase = PanelController.cacheBaseURL()
        panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 220))
        super.init()

        panel.contentView = root
        root.autoresizingMask = [.width, .height]

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = .allowed
        scrollView.horizontalScrollElasticity = .none
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        scrollView.documentView = docView
        root.addSubview(scrollView)

        cleanupOldCache()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeSpaceChanged),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    /// Re-assert the panel on the newly active Space (including another app's full-screen Space)
    /// without activating the app or stealing focus. Only when items are still open.
    @objc private func activeSpaceChanged() {
        guard !items.isEmpty, panel.isVisible else { return }
        panel.orderFrontRegardless()
    }

    // MARK: Cache

    private static func cacheBaseURL() -> URL {
        if let custom = launchConfig.cacheDir, !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        if let custom = ProcessInfo.processInfo.environment["DOWNLOADFLOW_CACHE_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("DownloadFlow/extracted", isDirectory: true)
    }

    private func cleanupOldCache() {
        let fm = FileManager.default
        try? fm.createDirectory(at: cacheBase, withIntermediateDirectories: true)
        guard let entries = try? fm.contentsOfDirectory(at: cacheBase, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        for url in entries {
            let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            if let d = vals?.contentModificationDate, d < cutoff {
                try? fm.removeItem(at: url)
            }
        }
    }

    // MARK: Public API

    /// Adds a finished download at the top of the panel and shows it without activating the app.
    func present(_ item: DownloadItem) {
        items.insert(item, at: 0)
        if items.count > 8 { items.removeLast(items.count - 8) }
        render()
        panel.orderFrontRegardless()
    }

    func hidePanel() {
        panel.orderOut(nil)
    }

    func stateSnapshot() -> [String: Any] {
        var d: [String: Any] = [:]
        let f = panel.frame
        let screen = targetScreen()
        d["panel_frame_appkit"] = [f.origin.x, f.origin.y, f.width, f.height]
        d["panel_frame_top_left"] = [f.origin.x, screen.frame.maxY - f.maxY, f.width, f.height]
        d["screen_frame"] = [screen.frame.origin.x, screen.frame.origin.y, screen.frame.width, screen.frame.height]
        d["panel_visible"] = panel.isVisible
        d["panel_is_key"] = panel.isKeyWindow
        d["app_is_active"] = NSApp.isActive
        d["window_level"] = Int(panel.level.rawValue)
        d["collection_behavior"] = Int(panel.collectionBehavior.rawValue)
        d["style_mask"] = Int(panel.styleMask.rawValue)
        d["ignores_mouse_events"] = panel.ignoresMouseEvents
        let front = NSWorkspace.shared.frontmostApplication
        d["frontmost_name"] = front?.localizedName ?? "?"
        d["frontmost_pid"] = front?.processIdentifier ?? -1

        let myPid = getpid()
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var mine: [[String: Any]] = []
        for w in list {
            if let pid = w[kCGWindowOwnerPID as String] as? NSNumber, pid.int32Value == myPid {
                var info: [String: Any] = [
                    "layer": w[kCGWindowLayer as String] ?? 0,
                    "alpha": w[kCGWindowAlpha as String] ?? 0,
                    "number": w[kCGWindowNumber as String] ?? 0
                ]
                if let num = w[kCGWindowNumber as String] { info["number"] = num }
                if let b = w[kCGWindowBounds as String] as? [String: Any] { info["bounds"] = b }
                mine.append(info)
            }
        }
        d["own_onscreen_windows"] = mine
        d["own_onscreen_window_count"] = mine.count
        d["panel_count"] = items.count
        return d
    }

    func targetScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        if let s = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) { return s }
        return NSScreen.main ?? NSScreen.screens.first!
    }

    @objc private func screensChanged() {
        if panel.isVisible, !items.isEmpty {
            render()
            EventLog.shared.log("panel_repositioned", stateSnapshot())
        }
    }

    // MARK: Rendering

    private func render() {
        let screen = targetScreen()
        let maxH = min(screen.frame.height - 24, 640)

        var newStates: [UUID: SectionState] = [:]
        var sections: [FlippedView] = []
        var heights: [CGFloat] = []
        for item in items {
            let built = buildSection(for: item)
            newStates[item.id] = built.state
            sections.append(built.view)
            heights.append(built.height)
        }
        sectionStates = newStates

        let gap: CGFloat = 6
        let vPad: CGFloat = 10
        var y: CGFloat = vPad
        let cw = contentWidth
        for (i, sec) in sections.enumerated() {
            sec.frame = NSRect(x: Self.sidePad, y: y, width: cw, height: heights[i])
            y += heights[i] + gap
        }
        let contentH = sections.isEmpty ? 60 : (y - gap + vPad)
        let panelH = min(contentH, maxH)
        let size = NSSize(width: Self.panelWidth, height: panelH)

        docView.subviews.forEach { $0.removeFromSuperview() }
        docView.frame = NSRect(x: 0, y: 0, width: Self.panelWidth, height: contentH)
        for sec in sections { docView.addSubview(sec) }

        scrollView.frame = NSRect(x: 0, y: 0, width: Self.panelWidth, height: panelH)
        scrollView.hasVerticalScroller = contentH > panelH + 0.5
        docView.scroll(NSPoint(x: 0, y: 0))

        let origin = NSPoint(x: screen.frame.maxX - size.width - 14, y: screen.frame.maxY - size.height - 14)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        root.frame = NSRect(origin: .zero, size: size)
        root.needsDisplay = true
    }

    private func buildSection(for item: DownloadItem) -> (view: FlippedView, height: CGFloat, state: SectionState) {
        let w = contentWidth
        let state = SectionState(item: item)
        let sec = FlippedView(frame: NSRect(x: 0, y: 0, width: w, height: 10))

        // Plain downloaded files are a single draggable card (no duplicated title row).
        if case .file = item.kind {
            let row = EntryRowView(ext: item.ext, displayName: item.name,
                                   detailText: "\(DFTheme.sizeText(item.size)) · " + L10n.t("拖到网页上传区即可", "drag into any web upload area"),
                                   entry: nil, fileURL: item.url, selectable: false, selected: false,
                                   trailingInset: 42)
            row.frame = NSRect(x: 0, y: 0, width: w, height: 62)
            row.onDragStart = { [weak self] row, event in
                self?.beginFileDrag(item: item, row: row, event: event)
            }
            let close = TextButton(title: "✕", font: .systemFont(ofSize: 10.5, weight: .bold),
                                   color: DFTheme.textSecondary, pill: DFTheme.chipBG)
            close.frame = NSRect(x: w - 30, y: 9, width: 22, height: 22)
            close.onClick = { [weak self] in self?.closeItem(item) }
            row.addSubview(close)
            sec.addSubview(row)
            let h: CGFloat = 62 + 6
            sec.frame = NSRect(x: 0, y: 0, width: w, height: h)
            return (sec, h, state)
        }

        // Header badge (ZIP archive / rejected archive)
        let badgeColor: NSColor
        let badgeText: String
        switch item.kind {
        case .archive:
            badgeText = "ZIP"; badgeColor = DFTheme.badgeColor(ext: "zip")
        case .failedArchive:
            badgeText = "ZIP"; badgeColor = .dyn(0xC0392B, 0xFF7B6B)
        case .file:
            badgeText = DFTheme.shortExt(item.ext); badgeColor = DFTheme.badgeColor(ext: item.ext)
        }
        let badge = BadgeView(text: badgeText, color: badgeColor, fontSize: 9.5, radius: 8)
        badge.frame = NSRect(x: 0, y: 4, width: 34, height: 30)
        sec.addSubview(badge)

        let title = DFTheme.makeLabel(item.name, font: .systemFont(ofSize: 13.5, weight: .semibold),
                                      color: DFTheme.textPrimary)
        title.frame = NSRect(x: 42, y: 3, width: w - 42 - 30, height: 18)
        sec.addSubview(title)

        let metaText: String
        switch item.kind {
        case .archive:
            metaText = L10n.t("ZIP · \(item.entries.count) 个文件 · \(DFTheme.sizeText(item.size))",
                              "ZIP · \(item.entries.count) files · \(DFTheme.sizeText(item.size))")
        case .file:
            metaText = L10n.t("\(DFTheme.shortExt(item.ext)) 文件 · \(DFTheme.sizeText(item.size)) · 可直接拖拽",
                              "\(DFTheme.shortExt(item.ext)) file · \(DFTheme.sizeText(item.size)) · ready to drag")
        case .failedArchive:
            metaText = L10n.t("ZIP · \(DFTheme.sizeText(item.size)) · 未能安全解析",
                              "ZIP · \(DFTheme.sizeText(item.size)) · could not be parsed safely")
        }
        let meta = DFTheme.makeLabel(metaText, font: .systemFont(ofSize: 11, weight: .regular),
                                     color: DFTheme.textSecondary, truncate: .byTruncatingTail)
        meta.frame = NSRect(x: 42, y: 21, width: w - 42 - 30, height: 14)
        sec.addSubview(meta)

        let close = TextButton(title: "✕", font: .systemFont(ofSize: 10.5, weight: .bold),
                               color: DFTheme.textSecondary, pill: DFTheme.chipBG)
        close.frame = NSRect(x: w - 24, y: 8, width: 22, height: 22)
        close.onClick = { [weak self] in self?.closeItem(item) }
        sec.addSubview(close)

        var y: CGFloat = 44

        switch item.kind {
        case .archive:
            for entry in item.entries {
                let ext = (entry.name as NSString).pathExtension
                let detail = (entry.directory.isEmpty ? "" : entry.directory + " · ") + DFTheme.sizeText(entry.size)
                let row = EntryRowView(ext: ext, displayName: entry.name, detailText: detail,
                                       entry: entry, fileURL: nil, selectable: true,
                                       selected: item.selected.contains(entry.index))
                row.frame = NSRect(x: 0, y: y, width: w, height: 44)
                row.onToggle = { [weak self, weak row] in
                    guard let self, let row, let e = row.entry else { return }
                    if item.selected.contains(e.index) { item.selected.remove(e.index) }
                    else { item.selected.insert(e.index) }
                    row.isSelected = item.selected.contains(e.index)
                    self.refreshFooter(for: item)
                }
                row.onDragStart = { [weak self] row, event in
                    self?.beginZipDrag(item: item, entry: entry, row: row, event: event)
                }
                sec.addSubview(row)
                state.rows[entry.index] = row
                y += 44
            }

            // Footer
            let footer = FlippedView(frame: NSRect(x: 0, y: y, width: w, height: 34))
            let countLabel = DFTheme.makeLabel("", font: .systemFont(ofSize: 11, weight: .medium),
                                               color: DFTheme.textSecondary, truncate: .byTruncatingTail)
            countLabel.frame = NSRect(x: 4, y: 9, width: w - 92, height: 16)
            footer.addSubview(countLabel)
            state.footerLabel = countLabel
            let all = TextButton(title: L10n.t("全选", "All"), font: .systemFont(ofSize: 11.5, weight: .semibold),
                                 color: DFTheme.accent)
            all.frame = NSRect(x: w - 80, y: 5, width: 36, height: 24)
            all.onClick = { [weak self] in
                item.selected = Set(item.entries.map { $0.index })
                self?.refreshSelection(for: item)
            }
            footer.addSubview(all)
            let clear = TextButton(title: L10n.t("清空", "Clear"), font: .systemFont(ofSize: 11.5, weight: .semibold),
                                   color: DFTheme.textSecondary)
            clear.frame = NSRect(x: w - 42, y: 5, width: 36, height: 24)
            clear.onClick = { [weak self] in
                item.selected.removeAll()
                self?.refreshSelection(for: item)
            }
            footer.addSubview(clear)
            sec.addSubview(footer)
            y += 34
            refreshFooterText(for: item, state: state)

        case .file:
            break // handled by the single-card branch above

        case .failedArchive(let message):
            let err = DFTheme.makeWrappingLabel(message + "\n" + L10n.t("为安全起见未解析此压缩包，原始文件未被修改。",
                                                                      "The archive was not extracted for safety. Your original file is untouched."),
                                                font: .systemFont(ofSize: 11.5, weight: .regular),
                                                color: .dyn(0xB3261E, 0xFF8A7A))
            err.frame = NSRect(x: 4, y: y + 2, width: w - 8, height: 48)
            sec.addSubview(err)
            y += 52
        }

        y += 6
        sec.frame = NSRect(x: 0, y: 0, width: w, height: y)
        return (sec, y, state)
    }

    private func refreshFooter(for item: DownloadItem) {
        guard let state = sectionStates[item.id] else { return }
        refreshFooterText(for: item, state: state)
    }

    private func refreshFooterText(for item: DownloadItem, state: SectionState) {
        let n = item.selected.count
        let total = item.entries.count
        if n == 0 {
            state.footerLabel?.stringValue = L10n.t("勾选可多选后一次拖出（共 \(total) 个文件）",
                                                    "Select files, then drag out together (\(total))")
        } else {
            state.footerLabel?.stringValue = L10n.t("已选 \(n) / \(total) 项 · 拖到网页上传区",
                                                    "\(n) of \(total) selected · drag to a web upload area")
        }
        EventLog.shared.log("selection_changed", ["archive": item.name, "selected": item.entries.filter { item.selected.contains($0.index) }.map { $0.path }])
    }

    private func refreshSelection(for item: DownloadItem) {
        guard let state = sectionStates[item.id] else { return }
        for (idx, row) in state.rows {
            row.isSelected = item.selected.contains(idx)
        }
        refreshFooterText(for: item, state: state)
    }

    private func closeItem(_ item: DownloadItem) {
        items.removeAll { $0.id == item.id }
        sectionStates.removeValue(forKey: item.id)
        EventLog.shared.log("panel_closed_item", ["name": item.name, "remaining": items.count])
        if items.isEmpty {
            panel.orderOut(nil)
        } else {
            render()
            panel.orderFrontRegardless()
        }
    }

    private func showTransientError(item: DownloadItem, message: String) {
        guard let state = sectionStates[item.id], let footer = state.footerLabel else { return }
        footer.stringValue = message
        footer.textColor = .dyn(0xB3261E, 0xFF8A7A)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak footer] in
            footer?.textColor = DFTheme.textSecondary
            self?.refreshFooter(for: item)
        }
    }

    // MARK: Dragging

    private func beginZipDrag(item: DownloadItem, entry: ZipEntry, row: EntryRowView, event: NSEvent) {
        guard let archive = item.archive else { return }
        let chosen: [ZipEntry]
        if item.selected.contains(entry.index) && !item.selected.isEmpty {
            chosen = item.entries.filter { item.selected.contains($0.index) }
        } else {
            chosen = [entry]
        }

        let destDir = cacheBase.appendingPathComponent(item.archiveID, isDirectory: true)
        var urls: [URL] = []
        var bytes: [UInt64] = []
        let t0 = Date()
        for e in chosen {
            do {
                let r = try archive.extract(entry: e, to: destDir)
                urls.append(r.url)
                bytes.append(r.bytes)
            } catch {
                EventLog.shared.log("zip_extract_failed", ["archive": item.name, "entry": e.path, "error": "\(error)"])
                showTransientError(item: item, message: L10n.t("解压失败：\(error)", "Extraction failed: \(error)"))
                return
            }
        }
        let extractMs = Int(Date().timeIntervalSince(t0) * 1000)

        let click = row.convert(event.locationInWindow, from: nil)
        let dragItems: [NSDraggingItem] = urls.enumerated().map { i, url in
            let ext = (chosen[i].name as NSString).pathExtension
            let di = NSDraggingItem(pasteboardWriter: url as NSURL)
            let fr = NSRect(x: click.x - 22 + CGFloat(min(i, 5)) * 10, y: click.y - 22, width: 44, height: 44)
            di.setDraggingFrame(fr, contents: DFTheme.dragBadge(ext: ext, count: chosen.count))
            return di
        }

        activeDragNames = chosen.map { $0.name }
        activeDragItem = item.name
        activeDragVia = "zip-entry"
        EventLog.shared.log("drag_prepare", [
            "via": "zip-entry",
            "archive": item.name,
            "files": chosen.map { $0.name },
            "paths": urls.map { $0.path },
            "bytes": bytes.map { Int($0) },
            "extract_ms": extractMs,
            "count": chosen.count
        ])

        let session = row.beginDraggingSession(with: dragItems, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    private func beginFileDrag(item: DownloadItem, row: EntryRowView, event: NSEvent) {
        let url = item.url
        let click = row.convert(event.locationInWindow, from: nil)
        let di = NSDraggingItem(pasteboardWriter: url as NSURL)
        di.setDraggingFrame(NSRect(x: click.x - 22, y: click.y - 22, width: 44, height: 44),
                            contents: DFTheme.dragBadge(ext: item.ext, count: 1))
        activeDragNames = [item.name]
        activeDragItem = item.name
        activeDragVia = "file"
        EventLog.shared.log("drag_prepare", [
            "via": "file",
            "archive": NSNull(),
            "files": [item.name],
            "paths": [url.path],
            "bytes": [Int(item.size)],
            "count": 1
        ])
        let session = row.beginDraggingSession(with: [di], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    // MARK: NSDraggingSource

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool {
        true
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        let pb = session.draggingPasteboard
        let items = pb.pasteboardItems ?? []
        let types = items.first?.types.map { $0.rawValue } ?? []
        var paths: [String] = []
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            paths = urls.map { $0.path }
        }
        EventLog.shared.log("drag_began", [
            "via": activeDragVia,
            "source_item": activeDragItem,
            "files": activeDragNames,
            "pasteboard_item_count": items.count,
            "pasteboard_types": types,
            "pasteboard_file_urls": paths,
            "at": [screenPoint.x, screenPoint.y]
        ])
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        EventLog.shared.log("drag_ended", [
            "via": activeDragVia,
            "source_item": activeDragItem,
            "files": activeDragNames,
            "operation_raw": Int(operation.rawValue),
            "accepted": operation != [],
            "copy": operation.contains(.copy),
            "at": [screenPoint.x, screenPoint.y]
        ])
    }
}
