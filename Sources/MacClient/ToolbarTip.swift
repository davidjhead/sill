import AppKit

/// What a toolbar button's tooltip card says (ToolbarTip).
struct ToolbarTipContent: Equatable {
    enum Chip: Equatable { case on, off, info, warning }
    var symbol: String
    var title: String
    var text: String
    var chip: String? = nil
    var chipStyle: Chip = .info
    var hint: String? = nil
    /// The symbol in the warning's orange rather than the accent colour.
    var warns = false
}

/// The stream windows' toolbar tooltips (David, 2026-11-21, option B of three: "a rich card"): a dark card
/// under the button the pointer rests on, with the button's symbol and name, a sentence on what it does,
/// its state as a chip and what a click does. Sill Viewer's own, since macOS's tooltip can't be restyled:
/// each toolbar button tracks the pointer itself (ToolbarButton) and asks for it here.
/// - Shown 0.4 s after the pointer comes to rest on a button; moving to another button while one shows
///   (or within 0.5 s of it going) shows the next at once, as macOS's tooltips do.
/// - Gone when the pointer leaves, a button is pressed, or its window closes or is minimised.
/// - Every line wraps inside the card's fixed 260-point width (David: "make sure text wraps"): each label
///   has its width as a constraint and as its preferred layout width, and the card is sized to fit them.
/// - A child window of the stream window, so it moves with it; never takes a click or the keyboard.
/// Main thread.
final class ToolbarTip {
    static let shared = ToolbarTip()

    static let width: CGFloat = 260
    static let delay: TimeInterval = 0.4
    private static let warm: TimeInterval = 0.5

    private var panel: NSPanel?
    private var card: TipCard?
    private weak var anchor: NSView?
    private var timer: Timer?
    private var hiddenAt: TimeInterval = 0
    /// The card showing now (the harness reads it).
    private(set) var shown: ToolbarTipContent?

    private init() {
        for name in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let self, let window = note.object as? NSWindow, window === self.anchor?.window else { return }
                self.hide()
            }
        }
    }

    /// The pointer came to rest on `view`: its card after the delay (at once while tips are warm).
    func hover(_ view: NSView, _ content: @escaping () -> ToolbarTipContent?) {
        timer?.invalidate()
        let warm = shown != nil || ProcessInfo.processInfo.systemUptime - hiddenAt < Self.warm
        let show = { [weak self, weak view] in
            guard let self, let view, let c = content() else { return }
            self.show(c, under: view)
        }
        if warm { show(); return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.delay, repeats: false) { _ in show() }
    }

    /// The pointer left `view`.
    func leave(_ view: NSView) {
        timer?.invalidate()
        if anchor === view || anchor == nil { hide() }
    }

    func hide() {
        timer?.invalidate()
        guard let panel else { return }
        if shown != nil { hiddenAt = ProcessInfo.processInfo.systemUptime }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        shown = nil
        anchor = nil
    }

    /// The card for `content` under `view`, its arrow at the button's middle, held inside the screen.
    func show(_ content: ToolbarTipContent, under view: NSView) {
        guard let window = view.window else { return }
        let panel = self.panel ?? makePanel()
        let card = TipCard(content)
        let size = card.fittingSize
        let button = window.convertToScreen(view.convert(view.bounds, to: nil))
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? button.insetBy(dx: -2000, dy: -2000)
        var x = button.midX - size.width / 2
        x = min(max(x, screen.minX + 8), screen.maxX - 8 - size.width)
        card.arrowX = min(max(button.midX - x, 16), size.width - 16)
        let y = button.minY - 2 - size.height
        card.frame = NSRect(origin: .zero, size: size)
        panel.contentView = card
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        if panel.parent !== window {
            panel.parent?.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
        self.card = card
        anchor = view
        shown = content
        NSAccessibility.post(element: view, notification: .helpTagCreated)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 80),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        if AppDelegate.agent { panel.alphaValue = 0 }   // the harness's windows are never seen
        self.panel = panel
        return panel
    }

    #if DEBUG
    /// The harness: the card's window, and whether every line of it sits inside the card.
    var panelForTest: NSWindow? { shown == nil ? nil : panel }
    var cardForTest: TipCard? { shown == nil ? nil : card }
    #endif
}

/// The card: a dark rounded rectangle with an arrow at its top pointing at the button, and its lines in
/// a stack. Always dark (its own appearance), whatever this Mac's.
final class TipCard: NSView {
    static let arrow: CGFloat = 7
    private static let inner = ToolbarTip.width - 24

    var arrowX: CGFloat = ToolbarTip.width / 2 { didSet { needsDisplay = true } }
    private let stack = NSStackView()
    /// The description's label, for the harness's line count.
    private(set) var textLabel: NSTextField!

    init(_ c: ToolbarTipContent) {
        super.init(frame: NSRect(x: 0, y: 0, width: ToolbarTip.width, height: 80))
        appearance = NSAppearance(named: .darkAqua)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: ToolbarTip.width),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Self.arrow + 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])

        // The symbol and the name.
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: c.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        icon.contentTintColor = c.warns ? .systemOrange : .controlAccentColor
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let title = Self.label(c.title, size: 13, weight: .semibold, color: .white, width: Self.inner - 22)
        let header = NSStackView(views: [icon, title])
        header.spacing = 7
        header.alignment = .firstBaseline
        stack.addArrangedSubview(header)

        // What it does, wrapped to the card's width.
        textLabel = Self.label(c.text, size: 12, weight: .regular, color: NSColor(white: 1, alpha: 0.72), width: Self.inner)
        stack.addArrangedSubview(textLabel)

        // Its state, and what a click does, the hint wrapped beside the chip.
        if c.chip != nil || c.hint != nil {
            var views: [NSView] = []
            var room = Self.inner
            if let chip = c.chip {
                let view = ChipView(chip, c.chipStyle)
                views.append(view)
                room -= view.fittingSize.width + 7
            }
            // A wide chip (Quality's settings) leaves the hint too little room beside it: its own line then.
            let hintBeside = room >= 110
            let hint = c.hint.map { Self.label($0, size: 11, weight: .regular, color: NSColor(white: 1, alpha: 0.6),
                                               width: hintBeside ? room : Self.inner) }
            if let hint, hintBeside || views.isEmpty { views.append(hint) }
            let footer = NSStackView(views: views)
            footer.spacing = 7
            footer.alignment = .centerY
            stack.addArrangedSubview(footer)
            if let hint, !views.contains(hint) { stack.addArrangedSubview(hint) }
        }
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A label that wraps at `width`: the width both as its preferred layout width (so its height counts
    /// every line) and as a constraint (so it never runs past the card).
    private static func label(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, width: CGFloat) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 0
        field.preferredMaxLayoutWidth = width
        field.isSelectable = false
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(lessThanOrEqualToConstant: width).isActive = true
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        return field
    }

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let body = NSRect(x: 0.5, y: 0.5, width: bounds.width - 1, height: bounds.height - Self.arrow - 1)
        let path = NSBezierPath(roundedRect: body, xRadius: 10, yRadius: 10)
        let a = Self.arrow
        let tip = NSBezierPath()
        tip.move(to: NSPoint(x: arrowX - a - 1, y: body.maxY - 0.5))
        tip.line(to: NSPoint(x: arrowX, y: body.maxY + a))
        tip.line(to: NSPoint(x: arrowX + a + 1, y: body.maxY - 0.5))
        tip.close()
        path.append(tip)
        NSColor(calibratedWhite: 0.15, alpha: 0.97).setFill()
        path.fill()
        NSColor(white: 1, alpha: 0.1).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    #if DEBUG
    /// Every label inside the card, and the description's lines.
    var fitsForTest: Bool {
        layoutSubtreeIfNeeded()
        let box = bounds.insetBy(dx: 11, dy: 0)
        return overflowForTest.isEmpty
    }
    /// The labels that run past the card's padding, with their frames (empty when none does).
    var overflowForTest: String {
        layoutSubtreeIfNeeded()
        let box = bounds.insetBy(dx: 11, dy: 0)
        return allLabels(in: self).map { ($0.stringValue, $0.convert($0.bounds, to: self)) }
            .filter { !box.contains($0.1.insetBy(dx: 2.5, dy: 0.5)) }   // a text field's frame has 2 points of its own each side
            .map { "\($0.0.prefix(12)) \(Int($0.1.minX))…\(Int($0.1.maxX)) y \(Int($0.1.minY))…\(Int($0.1.maxY)) in \(Int(self.bounds.width))×\(Int(self.bounds.height))" }
            .joined(separator: "; ")
    }
    var textLinesForTest: Int {
        layoutSubtreeIfNeeded()
        let line = (textLabel.font?.boundingRectForFont.height ?? 15) * 0.85
        return max(1, Int((textLabel.frame.height / line).rounded(.down)))
    }
    private func allLabels(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? allLabels(in: $0) }
    }
    #endif
}

/// The state chip: On (the accent colour), Off (grey), information (grey) or a warning (orange).
private final class ChipView: NSView {
    init(_ text: String, _ style: ToolbarTipContent.Chip) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        let tint: NSColor = switch style {
        case .on: .controlAccentColor
        case .warning: .systemOrange
        case .off, .info: NSColor(white: 1, alpha: 0.55)
        }
        layer?.backgroundColor = tint.withAlphaComponent(style == .on || style == .warning ? 0.28 : 0.16).cgColor
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = style == .on || style == .warning ? tint.blended(withFraction: 0.45, of: .white) : NSColor(white: 1, alpha: 0.85)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 150),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }
}
