import AppKit
import StreamProtocol

/// A stream window's toolbar (David, 2026-11-20: "expand the toolbar across the top of both desktop and
/// app", like a virtual machine app's): this Mac's own compact unified toolbar, so the traffic lights,
/// the title, a drag to move, a double click to zoom and full screen's hidden toolbar are AppKit's. Its
/// buttons, at the right:
/// - ⌘ keys: this window's Capture shortcuts (⌘Tab, ⌘Space and the others macOS keeps) to the other Mac,
///   on until turned off, paused while another window or app has the keyboard (SystemKeyTap: the tap
///   is there only while this window's picture has the keyboard, and every held key is let go when it
///   loses it). Lit, with "Keys to <Mac>", while on. A new window starts as the launcher's Capture
///   shortcuts switch says, and that switch sets every open window.
/// - Keep Shape (a Desktop only): Keep the Desktop's Shape (DesktopSizing), the launcher's setting, for
///   every Desktop window, lit while on (David, 2026-11-21: "so it can be toggled without going back").
/// - Gestures (a Desktop only): Mission Control, App Exposé, Spaces, Show Desktop, as the menu bar menu.
/// - Quality: the quality, resolution and frame rate (the other Mac's, for every device), and on a
///   Desktop, the window's size (DesktopSizing: Actual Size, Fit to Screen, Keep the Desktop's Shape).
/// - Size: how large things are drawn (StreamScale), the other Mac laying its window out for it. On a Desktop, its screens and
///   its Virtual Desktop too (DesktopStops), the one Desktop that can be scaled.
/// - Refresh: the other Mac makes its hidden displays again, where it has them.
/// - Launcher.
/// In the middle, only while a Desktop shows the other Mac's Virtual Desktop: the app bar (AppBar), its apps' search and
/// the apps open there.
/// And at the left of them, only while the other Mac says the link can't carry the quality (LinkWarning),
/// an orange warning whose menu says so and offers the quality it recommends.
/// Resting the pointer on any of them shows its tooltip card (ToolbarTip, `tip(_:)`).
/// Main thread.
final class WindowToolbar: NSObject, NSToolbarDelegate, NSMenuDelegate {
    private weak var window: StreamWindow?
    private let client: StreamClient
    private let desktop: Bool
    var onRefresh: (() -> Void)?
    var onLauncher: (() -> Void)?
    /// A gesture chosen in its menu (StreamWindows.sendGesture).
    var onGesture: ((TrackpadGestures.Gesture, _ fingers: Int) -> Void)?
    /// This window's size and what it can have (StreamWindows.scaling), nil on a screen's Desktop; and one chosen.
    var scaling: (() -> StreamScaling?)?
    var onScale: ((Double) -> Void)?
    /// A Desktop's stops; nil for an app's window.
    var stops: DesktopStops? { didSet { appBar.stops = stops } }
    /// The Virtual Desktop's apps, in the middle of its window's toolbar.
    let appBar: AppBar
    // Every button is a view of Sill Viewer's own (ToolbarButton), so each can show its tooltip card
    // (ToolbarTip) and look the same, lit or not.
    private let keysButton = ToolbarButton(.toggle, symbol: "command", label: "Command Keys to the Other Mac")
    private let shapeButton = ToolbarButton(.toggle, symbol: "aspectratio", label: DesktopShapeItem.title)
    private let gestureButton = ToolbarButton(.push, symbol: "rectangle.3.group", label: "Mission Control and Gestures")
    private let qualityButton = ToolbarButton(.push, symbol: "chart.bar", label: "Quality")
    private let sizeButton = ToolbarButton(.push, symbol: "textformat.size", label: "Size")
    private let refreshButton = ToolbarButton(.push, symbol: "arrow.clockwise", label: "Refresh Picture")
    private let launcherButton = ToolbarButton(.push, symbol: "square.grid.3x3", label: "Show All Apps and Windows")
    private let warningButton = ToolbarButton(.push, symbol: "exclamationmark.triangle.fill", label: "The link can't keep up")
    private let qualityMenu = NSMenu()
    private let gestureMenu = NSMenu()
    private let sizeMenu = NSMenu()
    private weak var refreshItem: NSToolbarItem?
    private let warningMenu = NSMenu()
    /// The link warning shown now (nil: no warning item).
    private(set) var warning: AwayCopy.Callout?

    static let apps = NSToolbarItem.Identifier("sill.apps")
    static let keys = NSToolbarItem.Identifier("sill.keys")
    static let gestures = NSToolbarItem.Identifier("sill.gestures")
    static let shape = NSToolbarItem.Identifier("sill.shape")
    static let quality = NSToolbarItem.Identifier("sill.quality")
    static let size = NSToolbarItem.Identifier("sill.size")
    static let refresh = NSToolbarItem.Identifier("sill.refresh")
    static let launcher = NSToolbarItem.Identifier("sill.launcher")
    static let linkWarning = NSToolbarItem.Identifier("sill.linkWarning")

    init(window: StreamWindow, client: StreamClient, desktop: Bool) {
        self.window = window
        self.client = client
        self.desktop = desktop
        appBar = AppBar(window: window, client: client)
        super.init()
        keysButton.onPress = { [weak self] in self?.toggleKeys() }
        shapeButton.onPress = { DesktopSizing.keepsShape.toggle() }
        refreshButton.onPress = { [weak self] in self?.onRefresh?() }
        launcherButton.onPress = { [weak self] in self?.onLauncher?() }
        gestureButton.dropMenu = gestureMenu
        qualityButton.dropMenu = qualityMenu
        sizeButton.dropMenu = sizeMenu
        sizeMenu.autoenablesItems = false
        warningButton.dropMenu = warningMenu
        warningButton.image = warningButton.image?.withSymbolConfiguration(.init(paletteColors: [.white, .systemOrange]))
        warningButton.keepsSymbolColours = true
        for (button, id) in [(keysButton, "keys"), (shapeButton, "shape"), (gestureButton, "gestures"), (qualityButton, "quality"),
                             (sizeButton, "size"), (refreshButton, "refresh"), (launcherButton, "launcher"), (warningButton, "warning")] {
            button.tip = { [weak self] in self?.tip(id) }
        }
        qualityMenu.delegate = self
        warningMenu.delegate = self
        gestureMenu.delegate = self
        sizeMenu.delegate = self
        let toolbar = NSToolbar(identifier: desktop ? "sill.stream.desktop" : "sill.stream.app")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.centeredItemIdentifiers = [Self.apps]
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
        NotificationCenter.default.addObserver(self, selector: #selector(update), name: SystemKeyTap.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(update), name: DesktopSizing.changed, object: nil)
        update()
    }

    var items: [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.keys] + (desktop ? [Self.shape, Self.gestures] : []) + [Self.quality, Self.size, Self.refresh, Self.launcher]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { items }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { items + [Self.linkWarning] + (desktop ? [Self.apps] : []) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if id == Self.apps {
            let item = NSToolbarItem(itemIdentifier: id)
            item.view = appBar.view
            item.label = "Apps"
            item.visibilityPriority = .high
            return item
        }
        let (button, label): (ToolbarButton, String)
        switch id {
        case Self.keys: (button, label) = (keysButton, "Command Keys")
        case Self.shape: (button, label) = (shapeButton, "Keep Shape")
        case Self.gestures: (button, label) = (gestureButton, "Gestures")
        case Self.quality: (button, label) = (qualityButton, "Quality")
        case Self.size: (button, label) = (sizeButton, "Size")
        case Self.refresh: (button, label) = (refreshButton, "Refresh")
        case Self.launcher: (button, label) = (launcherButton, "Launcher")
        case Self.linkWarning: (button, label) = (warningButton, "Link Warning")
        default: return nil
        }
        let item = NSToolbarItem(itemIdentifier: id)
        item.view = button.holder
        item.label = label
        if id == Self.refresh {
            refreshItem = item
            showRefresh()
        }
        return item
    }

    // MARK: State

    /// The ⌘ and Keep Shape buttons' state, and the refresh and warning buttons' presence, as they are now.
    @objc func update() {
        guard let window else { return }
        let on = window.capturesShortcuts
        keysButton.state = on ? .on : .off
        keysButton.title = on ? "Keys to \(client.macName)" : ""
        shapeButton.state = DesktopSizing.keepsShape ? .on : .off
        shapeButton.isEnabled = !window.onVirtualDesktop   // it has no shape of its own to keep
        for button in [keysButton, shapeButton, gestureButton, qualityButton, sizeButton, refreshButton, launcherButton, warningButton] {
            button.setAccessibilityHelp(button.tip?().map { $0.text })   // VoiceOver reads the card's sentence
        }
        showRefresh()
        showWarning()
        showApps()
    }

    /// The app bar's item, there only while this Desktop shows the Virtual Desktop.
    private func showApps() {
        guard desktop, let toolbar = window?.toolbar else { return }
        let index = toolbar.items.firstIndex { $0.itemIdentifier == Self.apps }
        if appBar.isShown, index == nil {
            toolbar.insertItem(withItemIdentifier: Self.apps, at: 0)
        } else if !appBar.isShown, let index {
            toolbar.removeItem(at: index)
        }
        fitApps()
    }

    /// The app bar's room: the window's width less its buttons and title, so its icons never push a button away.
    func fitApps() {
        guard let window else { return }
        guard appBar.isShown else { return appBar.update() }   // closes its panel
        let buttons = [keysButton, shapeButton, gestureButton, qualityButton, sizeButton, launcherButton]
            + (client.hostRebuildDesk ? [refreshButton] : []) + (warning == nil ? [] : [warningButton])
        let taken = buttons.reduce(0) { $0 + $1.holder.fittingSize.width + 8 }
        let title = (window.title as NSString).size(withAttributes: [.font: NSFont.titleBarFont(ofSize: 0)]).width
        appBar.fit(window.frame.width - taken - title - 96)   // the traffic lights and the gaps
    }

    /// The link warning's item, there only while the other Mac says the link is behind.
    private func showWarning() {
        guard let toolbar = window?.toolbar else { return }
        let now = LinkWarning.callout(client)
        let index = toolbar.items.firstIndex { $0.itemIdentifier == Self.linkWarning }
        warning = now
        if now != nil, index == nil {
            // Before the first button, after the flexible space.
            toolbar.insertItem(withItemIdentifier: Self.linkWarning, at: toolbar.items.firstIndex { $0.itemIdentifier == Self.keys } ?? 0)
        } else if now == nil, let index {
            toolbar.removeItem(at: index)
        }
    }

    /// The refresh button only where the other Mac has hidden displays (greyed out before macOS 15).
    private func showRefresh() {
        guard let refreshItem else { return }
        if #available(macOS 15, *) { refreshItem.isHidden = !client.hostRebuildDesk } else { refreshItem.isEnabled = client.hostRebuildDesk }
    }

    /// The ⌘ button: this window's capture on or off (Accessibility asked for the first time it is on).
    func toggleKeys() {
        guard let window else { return }
        window.capturesShortcuts.toggle()
        if window.capturesShortcuts { SystemKeyTap.askForAccess() }
        SystemKeyTap.shared.refresh()
        update()
    }

    // MARK: Tooltips

    /// Each button's tooltip card (ToolbarTip): what it does, its state now, and what a click does.
    func tip(_ id: String) -> ToolbarTipContent? {
        let mac = client.macName.isEmpty ? "the other Mac" : client.macName
        switch id {
        case "keys":
            let on = window?.capturesShortcuts ?? false
            return ToolbarTipContent(symbol: "command", title: "Command keys",
                text: on ? "⌘Tab, ⌘Space and the other shortcuts macOS keeps go to \(mac) while this window has the keyboard. They come back to this Mac when you click away."
                         : "Send ⌘Tab, ⌘Space and the other shortcuts macOS keeps to \(mac) while this window has the keyboard.",
                chip: on ? "On" : "Off", chipStyle: on ? .on : .off,
                hint: on ? "Click to keep them on this Mac" : "Click to send them")
        case "shape":
            let on = DesktopSizing.keepsShape
            return ToolbarTipContent(symbol: "aspectratio", title: "Keep Desktop shape",
                text: on ? "Resizing this window keeps \(mac)’s proportions, so there are no black bars."
                         : "This window resizes freely, and the picture fits inside it with black bars.",
                chip: on ? "On" : "Off", chipStyle: on ? .on : .off,
                hint: on ? "Click to resize freely" : "Click to keep the proportions")
        case "gestures":
            return ToolbarTipContent(symbol: "rectangle.3.group", title: "Mission Control and gestures",
                text: "Mission Control, App Exposé, Spaces and Show Desktop on \(mac), as a trackpad gesture there would.",
                hint: "Click for the list")
        case "quality":
            var chip: String?
            if let s = client.settings.displayed {
                let name = QualityPreset(rawValue: s.bitrate)?.name ?? "\(s.bitrate / 1_000_000) Mbps"
                chip = "\(name) · \(LauncherView.scaleName(s.captureScale)) · \(s.maxFPS) fps"
            }
            return ToolbarTipContent(symbol: "chart.bar", title: "Quality",
                text: "The picture’s quality, resolution and frame rate, set on \(mac) for every device it streams to"
                    + (desktop ? ", and this window’s size." : "."),
                chip: chip, chipStyle: .info, hint: "Click to change")
        case "size":
            let now = scaling?()
            let text = !desktop ? "How large this app is drawn. \(mac) lays its window out again for it; this window stays as it is."
                : now != nil ? "How large the Virtual Desktop is drawn. \(mac) changes its resolution to fit this window."
                : "Show \(mac)’s Virtual Desktop, whose resolution follows this window and can be drawn larger or smaller."
            return ToolbarTipContent(symbol: "textformat.size", title: "Size", text: text,
                chip: now.map { "\(Int(($0.now * 100).rounded()))%" }, chipStyle: .info, hint: "Click to change")
        case "refresh":
            return ToolbarTipContent(symbol: "arrow.clockwise", title: "Refresh picture",
                text: "\(mac) makes Sill’s hidden displays again. Use it when a picture stays black or looks wrong.")
        case "launcher":
            return ToolbarTipContent(symbol: "square.grid.3x3", title: "Show all apps and windows",
                text: "Open the launcher: every app, window and Desktop on \(mac).")
        case "warning":
            guard let warning else { return nil }
            return ToolbarTipContent(symbol: "exclamationmark.triangle.fill", title: "The link can’t keep up",
                text: warning.text, chip: "Behind", chipStyle: .warning,
                hint: warning.button.map { "Click to \($0.title.prefix(1).lowercased() + $0.title.dropFirst())" },
                warns: true)
        default:
            return nil
        }
    }

    #if DEBUG
    /// The harness: the ⌘ button's title, a button pressed by name, and a button's tooltip shown at once.
    var keysTitleForTest: String { keysButton.title }
    var shapeOnForTest: Bool { shapeButton.state == .on }
    func pressForTest(_ name: String) -> Bool {
        switch name {
        case "keys": toggleKeys()
        case "shape": DesktopSizing.keepsShape.toggle()
        case "launcher": onLauncher?()
        case "refresh": onRefresh?()
        case "apps": appBar.togglePanel()
        default: return false
        }
        return true
    }
    /// The size menu's items as a click would show them: a ✓ before the chosen ones, "(off)" after the greyed ones.
    var sizeMenuForTest: [String] {
        menuNeedsUpdate(sizeMenu)
        return sizeMenu.items.filter { !$0.isSeparatorItem }.map { ($0.state == .on ? "✓ " : "") + $0.title + ($0.isEnabled ? "" : " (off)") }
    }
    func chooseSizeForTest(_ title: String) -> Bool {
        menuNeedsUpdate(sizeMenu)
        guard let i = sizeMenu.items.firstIndex(where: { $0.title == title && $0.isEnabled && $0.action != nil }) else { return false }
        sizeMenu.performActionForItem(at: i)
        return true
    }
    func showTipForTest(_ id: String) -> Bool {
        let buttons = ["keys": keysButton, "shape": shapeButton, "gestures": gestureButton, "quality": qualityButton, "size": sizeButton,
                       "refresh": refreshButton, "launcher": launcherButton, "warning": warningButton]
        guard let button = buttons[id], button.window != nil, let content = tip(id) else { return false }
        ToolbarTip.shared.show(content, under: button)
        return true
    }
    #endif

    // MARK: Menus

    /// A Desktop's screens and Virtual Desktop, then the sizes: greyed where this window's own size rules one out.
    private func buildSizeMenu() {
        let menu = sizeMenu
        func note(_ text: String) {
            let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        if let stops {
            menu.addItem(.sectionHeader(title: "Show"))
            let screens = stops.screens
            if screens.isEmpty {
                let item = NSMenuItem(title: "\(client.macName)’s Screen", action: nil, keyEquivalent: "")
                item.state = stops.onVirtual ? .off : .on
                menu.addItem(item)
            }
            for screen in screens {
                menu.addItem(ToolbarMenuItem(screen.name, on: !stops.onVirtual && stops.current == screen.number) {
                    stops.show(.screen(screen.number))
                })
            }
            let why = stops.unavailable
            let virtual = ToolbarMenuItem(VirtualDesktopWords.name, on: stops.onVirtual) { stops.show(.virtual) }
            virtual.isEnabled = why == nil
            menu.addItem(virtual)
            if let why { note(why) }
        }
        guard let scaling = scaling?() else { return }
        menu.addItem(.sectionHeader(title: "Size"))
        for scale in StreamScale.choices.reversed() {
            let item = ToolbarMenuItem(StreamScale.title(scale), on: scaling.chosen == scale) { [weak self] in self?.onScale?(scale) }
            item.isEnabled = scaling.offers(scale)
            menu.addItem(item)
        }
        if !scaling.offers(scaling.chosen) { note("\(Int((scaling.now * 100).rounded()))% at this window’s size") }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === warningMenu {
            let text = NSMenuItem(title: warning?.text ?? "The link keeps up again.", action: nil, keyEquivalent: "")
            text.isEnabled = false
            menu.addItem(text)
            if let button = warning?.button {
                menu.addItem(.separator())
                menu.addItem(ToolbarMenuItem(button.title) { [client] in client.changeSettings(button.change) })
            }
            return
        }
        if menu === sizeMenu { return buildSizeMenu() }
        if menu === gestureMenu {
            let gestures: [(String, TrackpadGestures.Gesture, Int)] = [
                ("Mission Control", .swipeUp, 3), ("App Exposé", .swipeDown, 3), ("Previous Space", .swipeRight, 3),
                ("Next Space", .swipeLeft, 3), ("Show Desktop", .spread, 4), ("Show Apps", .pinch, 4),
            ]
            for (title, gesture, fingers) in gestures {
                menu.addItem(ToolbarMenuItem(title) { [weak self] in self?.onGesture?(gesture, fingers) })
            }
            return
        }
        guard let s = client.settings.displayed else {
            let item = NSMenuItem(title: "Not read yet", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            return
        }
        menu.addItem(.sectionHeader(title: "Quality"))
        for q in QualityPreset.allCases {
            menu.addItem(ToolbarMenuItem("\(q.name) — \(q.rawValue / 1_000_000) Mbps", on: s.bitrate == q.rawValue) { [client] in
                client.changeSettings(HostSettingsChange(bitrate: q.rawValue))
            })
        }
        menu.addItem(.sectionHeader(title: "Resolution"))
        for c in SettingsChoices.captureScale {
            menu.addItem(ToolbarMenuItem(LauncherView.scaleName(c), on: s.captureScale == c) { [client] in
                client.changeSettings(HostSettingsChange(captureScale: c))
            })
        }
        menu.addItem(.sectionHeader(title: "Frame Rate"))
        for f in SettingsChoices.maxFPS {
            menu.addItem(ToolbarMenuItem("Up to \(f) fps", on: s.maxFPS == f) { [client] in
                client.changeSettings(HostSettingsChange(maxFPS: f))
            })
        }
        if desktop {
            // This window's size (DesktopSizing): this Mac's own, never sent.
            menu.addItem(.sectionHeader(title: "Window"))
            for item in DesktopShapeItem.items() {
                if item.target == nil { item.target = window }
                item.keyEquivalent = ""   // shown in the app menu; here a click
                menu.addItem(item)
            }
        }
    }
}

/// A toolbar button: Sill Viewer's own, so it can show its tooltip card (ToolbarTip) and look the same
/// lit or not. Three kinds: on or off (⌘ keys, Keep Shape), a press (Refresh, the launcher), or a press
/// that drops a menu (Gestures, Quality, the link warning).
/// - Lit while on: a pale fill and an edge in this Mac's accent colour, its symbol and label in the accent
///   colour (David chose option A of four, 2026-11-21); drawn by its layer, so it stays lit in a window in
///   the background, and it follows light and dark and an accent colour change.
/// - Under the pointer, or pressed: a faint fill, as AppKit's own toolbar buttons have.
/// - Icon only: a 34 × 26 pill with its symbol centred at the toolbar's size (15 points); with a label
///   (⌘ keys' "Keys to <Mac>"), 9 points either side.
final class ToolbarButton: NSButton {
    enum Kind { case toggle, push }
    let kind: Kind
    /// What a press does (a toggle's state is flipped by its owner, from the state it reads).
    var onPress: (() -> Void)?
    /// The menu a press drops instead.
    var dropMenu: NSMenu?
    /// What resting the pointer on it shows.
    var tip: (() -> ToolbarTipContent?)?
    /// The symbol keeps its own colours (the link warning's orange triangle).
    var keepsSymbolColours = false { didSet { paint() } }
    /// A click on it acts though another window has the keyboard, rather than only bringing its window forward (the app bar).
    var takesFirstClick = false
    private var hovered = false

    init(_ kind: Kind, symbol: String, label: String) {
        self.kind = kind
        super.init(frame: .zero)
        setButtonType(kind == .toggle ? .pushOnPushOff : .momentaryPushIn)
        title = ""
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        setAccessibilityLabel(label)
        isBordered = false
        imagePosition = .imageOnly
        imageHugsTitle = true
        imageScaling = .scaleNone
        // The size AppKit draws toolbar symbols at.
        symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        target = self
        action = #selector(pressed)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        NotificationCenter.default.addObserver(self, selector: #selector(colorsChanged),
                                               name: NSColor.systemColorsDidChangeNotification, object: nil)
        paint()
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func pressed() {
        ToolbarTip.shared.hide()
        if let dropMenu {
            dropMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.height + 4 : -4), in: self)
            hovered = false
            paint()
        } else {
            onPress?()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { takesFirstClick || super.acceptsFirstMouse(for: event) }

    override func mouseDown(with event: NSEvent) {
        ToolbarTip.shared.hide()
        super.mouseDown(with: event)
    }

    override var state: NSControl.StateValue { didSet { paint() } }
    override var isHighlighted: Bool { didSet { paint() } }
    /// No label: the symbol alone, centred in the fill (a leading image left room for a label, off centre).
    override var title: String {
        didSet {
            imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            invalidateIntrinsicContentSize(); superview?.needsLayout = true   // the holder, once made
        }
    }

    /// The toolbar item's view: this button with 3 points either side, so two lit buttons side by side
    /// have a gap between their fills; its width follows the label's (Auto Layout). Made once, then it is
    /// the button's superview: the holder keeps the button, never the other way round (a stored holder
    /// and its subview kept each other, so every closed window's seven buttons stayed: 2026-11-22's step).
    var holder: NSView {
        if let v = superview { return v }
        let v = NSView()
        translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 3),
            trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -3),
            centerYAnchor.constraint(equalTo: v.centerYAnchor),
            heightAnchor.constraint(equalToConstant: 26),   // every pill the same height, label or not
            v.heightAnchor.constraint(equalToConstant: 28),
        ])
        setContentCompressionResistancePriority(.required, for: .horizontal)
        return v
    }

    override var intrinsicContentSize: NSSize {
        let s = super.intrinsicContentSize
        if title.isEmpty { return NSSize(width: 34, height: 26) }
        return NSSize(width: s.width + 18, height: 26)
    }

    /// Auto Layout sizes the frame itself: an image-only button's own alignment insets made its frame,
    /// and so its fill, 5 points taller than the labelled one's.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    // The pointer resting on it: the faint fill, and its tooltip card after a moment.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) {
        hovered = true
        paint()
        if let tip { ToolbarTip.shared.hover(self, tip) }
    }
    override func mouseExited(with event: NSEvent) {
        hovered = false
        paint()
        ToolbarTip.shared.leave(self)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    @objc private func colorsChanged() { paint() }

    private func paint() {
        let on = kind == .toggle && state == .on
        if !keepsSymbolColours { contentTintColor = on ? .controlAccentColor : .secondaryLabelColor }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill: NSColor
            if on { fill = NSColor.controlAccentColor.withAlphaComponent(isHighlighted ? 0.26 : 0.16) }
            else if isHighlighted { fill = NSColor.labelColor.withAlphaComponent(0.14) }
            else if hovered { fill = NSColor.labelColor.withAlphaComponent(0.07) }
            else { fill = .clear }
            layer?.backgroundColor = fill.cgColor
            layer?.borderColor = on ? NSColor.controlAccentColor.withAlphaComponent(0.45).cgColor : NSColor.clear.cgColor
        }
    }
}

/// A menu item that runs a closure.
private final class ToolbarMenuItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, on: Bool = false, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = on ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
