import AppKit
import Combine
import SwiftUI
import StreamProtocol

/// The app bar in the middle of a Desktop window's toolbar while it shows the other Mac's Virtual Desktop: an Apps button,
/// which drops the Apps panel (AppPanel: a search, what is open, every app; ⌃⌘A too), then an icon for each app open there
/// (AppBarModel), the front one lit and named. A click opens the app, or brings it forward, on the Virtual Desktop; with ⌥,
/// its windows open as windows of this Mac. As many icons as the window has room for: the panel lists them all.
/// It is a toolbar item, so it takes nothing from the picture. Main thread.
final class AppBar: NSObject {
    private weak var window: StreamWindow?
    private let client: StreamClient
    /// An app chosen: its bundle ID, and whether it opens in windows of its own here (⌥).
    var onPick: ((_ bundleID: String, _ ownWindow: Bool) -> Void)?
    var stops: DesktopStops?

    let view = NSStackView()
    private let appsButton = ToolbarButton(.push, symbol: "magnifyingglass", label: "Apps")
    private let divider = NSBox()
    private var icons: [(id: String, button: ToolbarButton)] = []
    private var order: [String] = []
    /// The app chosen last, shown in front until the other Mac says which is (3 s at most).
    private var picked: (id: String, at: Date)?
    private var room: CGFloat = 0
    private var subscriptions = Set<AnyCancellable>()

    private static let iconWidth: CGFloat = 44
    private static let labelWidth: CGFloat = 110

    init(window: StreamWindow, client: StreamClient) {
        self.window = window
        self.client = client
        super.init()
        appsButton.title = "Apps"
        appsButton.takesFirstClick = true
        appsButton.onPress = { [weak self] in self?.togglePanel() }
        appsButton.tip = { [weak self] in self?.appsTip }
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 18).isActive = true
        view.orientation = .horizontal
        view.spacing = 2
        view.translatesAutoresizingMaskIntoConstraints = false
        view.addArrangedSubview(appsButton.holder)
        view.addArrangedSubview(divider)
        view.setHuggingPriority(.required, for: .horizontal)
        // A session starting brings an icon each for a hundred apps: drawn at most ten times a second, and only while shown.
        let changes: [AnyPublisher<Void, Never>] = [
            client.$windows.map { _ in }.eraseToAnyPublisher(),
            client.$apps.map { _ in }.eraseToAnyPublisher(),
            client.$icons.map { _ in }.eraseToAnyPublisher(),
            client.$menus.map(\.app).removeDuplicates().map { _ in }.eraseToAnyPublisher(),
            client.$active.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(changes).throttle(for: .milliseconds(100), scheduler: DispatchQueue.main, latest: true)
            .receive(on: DispatchQueue.main).sink { [weak self] in self?.update() }.store(in: &subscriptions)
    }

    /// Whether this window has the bar now.
    var isShown: Bool { window?.onVirtualDesktop == true }

    /// What the bar and the panel are made of, as the launcher has it.
    private var input: LauncherModel.Input {
        LauncherModel.Input(windows: client.windows, apps: client.apps,
                            open: Set(NSApp.windows.compactMap { ($0 as? StreamWindow).flatMap { $0.isVisible ? $0.source : nil } }))
    }

    func model(query: String = "") -> AppBarModel {
        order = AppBarModel.order(order, windows: client.windows)
        // Only while the Desktop streams are its menus the front app's; else they are the streamed window's app's.
        let front = client.active == .desktop ? client.menus.app : nil
        if let p = picked, Date().timeIntervalSince(p.at) > 3 { picked = nil }
        return AppBarModel.make(input, order: order, front: front, picked: picked?.id, query: query)
    }

    /// The width the toolbar has for the whole bar.
    func fit(_ room: CGFloat) {
        self.room = room
        update()
    }

    func update() {
        guard isShown else { AppPanel.shared.close(for: self); return }
        let model = self.model()
        let left = room - appsButton.holder.fittingSize.width - 9
        let (shown, named) = AppBarModel.shown(model.open, room: left, icon: Self.iconWidth, label: Self.labelWidth)
        if shown.map(\.bundleID) != icons.map(\.id) {
            for (_, b) in icons { b.holder.removeFromSuperview() }
            icons = shown.map { app in
                let b = ToolbarButton(.toggle, symbol: "app.dashed", label: app.name)
                b.takesFirstClick = true
                b.onPress = { [weak self] in self?.pick(app.bundleID, ownWindow: NSEvent.modifierFlags.contains(.option)) }
                b.tip = { [weak self] in self?.tip(app.bundleID, app.name) }
                view.addArrangedSubview(b.holder)
                return (app.bundleID, b)
            }
        }
        for (app, (_, button)) in zip(shown, icons) {
            if let icon = Self.icon(client.icons[app.bundleID], 20) { button.image = icon }
            button.state = app.front ? .on : .off
            button.title = app.front && named ? Self.short(app.name) : ""
            button.setAccessibilityLabel(app.name + (app.front ? ", in front" : ""))
        }
        divider.isHidden = icons.isEmpty
        AppPanel.shared.refresh(for: self)
    }

    static func icon(_ image: NSImage?, _ side: CGFloat) -> NSImage? {
        guard let copy = image?.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: side, height: side)
        return copy
    }

    /// A name that keeps the front icon's label within `labelWidth`.
    private static func short(_ name: String) -> String { name.count > 15 ? name.prefix(14).trimmingCharacters(in: .whitespaces) + "…" : name }

    // MARK: Choosing

    func pick(_ bundleID: String, ownWindow: Bool) {
        AppPanel.shared.close(for: self)
        if !ownWindow, opensThere { picked = (bundleID, Date()) }
        onPick?(bundleID, ownWindow)
        update()
        // The other Mac's word on the front app, once this pick's is no longer taken for it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.1) { [weak self] in self?.update() }
    }

    /// Whether the other Mac opens apps on its Virtual Desktop (its Open apps on it switch).
    var opensThere: Bool { stops?.opensApps == true }

    func turnOnOpensThere() { stops?.setOpensApps(true) }
    var macName: String { client.macName.isEmpty ? "the other Mac" : client.macName }
    func image(_ bundleID: String) -> NSImage? { client.icons[bundleID] }

    func togglePanel() {
        guard isShown, let window else { return }
        ToolbarTip.shared.hide()
        AppPanel.shared.toggle(self, over: window)
    }

    /// Whether the pointer is on the Apps button: a press there closes the panel itself.
    var pointerOnAppsButton: Bool {
        guard let w = appsButton.window else { return false }
        return w.convertToScreen(appsButton.convert(appsButton.bounds, to: nil)).contains(NSEvent.mouseLocation)
    }

    // MARK: Tooltips

    private var appsTip: ToolbarTipContent {
        ToolbarTipContent(symbol: "magnifyingglass", title: "Apps",
                          text: "Search \(macName)’s apps and open one on the Virtual Desktop.", chip: "⌃⌘A", hint: "Click for the list")
    }

    private func tip(_ id: String, _ name: String) -> ToolbarTipContent {
        ToolbarTipContent(symbol: "macwindow", title: name,
                          text: opensThere ? "Bring \(name) forward on the Virtual Desktop." : "Open apps on it is off, so \(name) opens in its own window.",
                          hint: opensThere ? "Hold ⌥ for its own window" : nil)
    }

    #if DEBUG
    /// The harness: the icons shown, the front one marked.
    var iconsForTest: [String] { isShown ? icons.map { ($0.button.state == .on ? "✓ " : "") + $0.id } : [] }
    #endif
}

/// The Apps panel under the app bar: a search, the apps open on the other Mac, and every app. One for the app. A child of
/// the Desktop window, so it moves with it, and the key window while it shows, so nothing typed in it reaches the other Mac
/// (the stream view lets go of its keys when its window stops being key). Closed by a choice, Escape, ⌃⌘A, the Apps button
/// again, or a click anywhere else. Main thread.
final class AppPanel: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    static let shared = AppPanel()
    static let width: CGFloat = 440

    /// What the list shows.
    fileprivate final class Page: ObservableObject {
        @Published var model = AppBarModel()
        @Published var query = ""
        @Published var opensThere = true
        @Published var macName = ""
        var bar: AppBar?
    }

    private let page = Page()
    private var panel: Panel?
    private let field = NSTextField()
    private weak var owner: AppBar?
    private weak var parent: StreamWindow?

    var isShown: Bool { owner != nil }

    private override init() {
        super.init()
        for name in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let self, self.owner != nil, let window = note.object as? NSWindow, window === self.parent else { return }
                self.dismiss(givingKeyBack: false)
            }
        }
    }

    func toggle(_ bar: AppBar, over window: StreamWindow) {
        if owner === bar { close(for: bar) } else { show(bar, over: window) }
    }

    private func show(_ bar: AppBar, over window: StreamWindow) {
        dismiss(givingKeyBack: false)
        let panel = self.panel ?? makePanel()
        owner = bar
        parent = window
        page.bar = bar
        page.query = ""
        field.stringValue = ""
        field.placeholderString = "Type to search \(bar.macName)’s apps"
        field.setAccessibilityLabel("Search \(bar.macName)’s apps")
        refresh(for: bar)
        // Under the toolbar, in the middle of the window, inside the screen.
        let picture = window.convertToScreen(window.contentLayoutRect)
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? picture
        let height = min(560, max(260, picture.maxY - screen.minY - 16))
        let x = min(max(picture.midX - Self.width / 2, screen.minX + 8), screen.maxX - 8 - Self.width)
        panel.setFrame(NSRect(x: x, y: picture.maxY - 8 - height, width: Self.width, height: height), display: true)
        window.addChildWindow(panel, ordered: .above)
        // The search takes the keyboard at the first letter typed (Panel.keyDown), not while it is empty: an empty search with
        // the keyboard brought macOS's AutoFill bubble (Launcher.windowDidBecomeKey).
        if AppDelegate.agent { panel.orderFront(nil) } else { panel.makeKeyAndOrderFront(nil) }
        panel.makeFirstResponder(nil)
        windowLog("apps panel: shown")
    }

    func refresh(for bar: AppBar) {
        guard owner === bar else { return }
        let model = bar.model(query: page.query)
        if page.model != model { page.model = model }
        if page.opensThere != bar.opensThere { page.opensThere = bar.opensThere }
        if page.macName != bar.macName { page.macName = bar.macName }
    }

    func close(for bar: AppBar) { if owner === bar { dismiss(givingKeyBack: true) } }

    private func dismiss(givingKeyBack: Bool) {
        guard owner != nil, let panel else { return }
        owner = nil   // before the window is given the keyboard: this panel then stops being key
        page.bar = nil
        let wasKey = panel.isKeyWindow
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        if givingKeyBack, wasKey { parent?.makeKey() }
        parent = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let owner, !owner.pointerOnAppsButton else { return }   // that press closes it (toggle)
        dismiss(givingKeyBack: false)   // another window has the keyboard
    }

    // MARK: The search

    func controlTextDidChange(_ obj: Notification) { search(field.stringValue) }

    private func search(_ query: String) {
        page.query = query
        if let owner { refresh(for: owner) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            if let owner { close(for: owner) }
            return true
        case #selector(NSResponder.insertNewline(_:)): choose(ownWindow: false); return true
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): choose(ownWindow: true); return true   // ⌥Return
        default: return false
        }
    }

    private func choose(ownWindow: Bool) {
        guard let owner, let id = page.model.firstChoice else { return }
        owner.pick(id, ownWindow: ownWindow)
    }

    // MARK: The window

    private func makePanel() -> Panel {
        let panel = Panel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 560), styleMask: [.borderless], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.delegate = self
        panel.search = field
        panel.onCancel = { [weak self] in if let self, let owner = self.owner { self.close(for: owner) } }
        if AppDelegate.agent { panel.alphaValue = 0 }   // the harness's windows are never seen

        let back = NSView()
        back.wantsLayer = true
        back.layer?.cornerRadius = 14
        back.layer?.masksToBounds = true
        back.layer?.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 0.98).cgColor
        back.layer?.borderWidth = 1
        back.layer?.borderColor = NSColor(white: 1, alpha: 0.16).cgColor
        let well = NSView()
        well.wantsLayer = true
        well.layer?.cornerRadius = 9
        well.layer?.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
        let glass = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil) ?? NSImage())
        glass.contentTintColor = .secondaryLabelColor
        glass.setContentHuggingPriority(.required, for: .horizontal)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14)
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.delegate = self
        let list = NSHostingView(rootView: AppPanelList(page: page))
        list.sizingOptions = []
        for v in [well, glass, field, list] { v.translatesAutoresizingMaskIntoConstraints = false }
        back.addSubview(well)
        well.addSubview(glass)
        well.addSubview(field)
        back.addSubview(list)
        NSLayoutConstraint.activate([
            well.topAnchor.constraint(equalTo: back.topAnchor, constant: 12),
            well.leadingAnchor.constraint(equalTo: back.leadingAnchor, constant: 12),
            well.trailingAnchor.constraint(equalTo: back.trailingAnchor, constant: -12),
            well.heightAnchor.constraint(equalToConstant: 36),
            glass.leadingAnchor.constraint(equalTo: well.leadingAnchor, constant: 11),
            glass.centerYAnchor.constraint(equalTo: well.centerYAnchor),
            field.leadingAnchor.constraint(equalTo: glass.trailingAnchor, constant: 8),
            field.trailingAnchor.constraint(equalTo: well.trailingAnchor, constant: -10),
            field.centerYAnchor.constraint(equalTo: well.centerYAnchor),
            list.topAnchor.constraint(equalTo: well.bottomAnchor, constant: 6),
            list.leadingAnchor.constraint(equalTo: back.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: back.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: back.bottomAnchor),
        ])
        panel.contentView = back
        self.panel = panel
        return panel
    }

    #if DEBUG
    var windowForTest: NSWindow? { isShown ? panel : nil }
    var openForTest: [String] { isShown ? page.model.open.map(\.name) : [] }
    var allForTest: [String] { isShown ? page.model.all.map(\.name) : [] }
    var firstForTest: String { isShown ? page.model.firstChoice ?? "" : "" }
    func typeForTest(_ query: String) { field.stringValue = query; search(query) }
    func chooseForTest(ownWindow: Bool) { choose(ownWindow: ownWindow) }
    #endif

    private final class Panel: NSPanel {
        weak var search: NSTextField?
        var onCancel: (() -> Void)?
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { onCancel?() }

        /// A letter typed before the search has the keyboard goes into it.
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { onCancel?(); return }
            guard let search, event.modifierFlags.intersection([.command, .control]).isEmpty,
                  let c = event.characters?.unicodeScalars.first, c.value > 0x20, c.value != 0x7F, !(0xF700...0xF8FF).contains(c.value),
                  makeFirstResponder(search), let editor = search.currentEditor() else { return super.keyDown(with: event) }
            editor.interpretKeyEvents([event])
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if AppsShortcut.matches(event) {
                if !event.isARepeat { onCancel?() }
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }
}

/// ⌃⌘A: the Apps panel, from a Desktop window showing the Virtual Desktop and back. This Mac's, never sent there.
enum AppsShortcut {
    static func matches(_ event: NSEvent) -> Bool {
        event.type == .keyDown && event.modifierFlags.intersection([.control, .option, .command, .shift]) == [.control, .command]
            && event.charactersIgnoringModifiers?.lowercased() == "a"
    }
}

/// The panel's list: the open apps as rows, then every app in a grid.
private struct AppPanelList: View {
    @ObservedObject var page: AppPanel.Page

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if !page.model.open.isEmpty {
                        heading("Open now")
                        ForEach(page.model.open, id: \.bundleID) { row($0) }
                    }
                    if !page.model.all.isEmpty {
                        heading("All apps").padding(.top, 6)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
                            ForEach(page.model.all, id: \.bundleID) { tile($0) }
                        }
                    } else {
                        Text(page.query.isEmpty ? "Reading \(page.macName)’s apps…" : "No app on \(page.macName) matches “\(page.query)”")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 10)
            }
            Divider()
            footer.font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 9)
        }
        .font(.system(size: 13)).foregroundStyle(.white)
    }

    @ViewBuilder private var footer: some View {
        if page.opensThere {
            Text("Opens on the Virtual Desktop. Hold ⌥ for its own window.")
        } else {
            HStack {
                Text("Apps open in their own windows now.")
                Spacer()
                Button("Open Apps on the Virtual Desktop") { page.bar?.turnOnOpensThere() }.controlSize(.small)
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
    }

    private func pick(_ app: AppBarModel.App) { page.bar?.pick(app.bundleID, ownWindow: NSEvent.modifierFlags.contains(.option)) }

    private func row(_ app: AppBarModel.App) -> some View {
        Button { pick(app) } label: {
            HStack(spacing: 10) {
                icon(app, 26)
                Text(app.name).lineLimit(1)
                Spacer(minLength: 8)
                if app.front || app.openHere {
                    Text(app.front ? "In front" : "Has its own window").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6).frame(height: 36).contentShape(Rectangle())
        }
        .buttonStyle(PanelButton(chosen: app.bundleID == page.model.firstChoice))
    }

    private func tile(_ app: AppBarModel.App) -> some View {
        Button { pick(app) } label: {
            VStack(spacing: 5) {
                icon(app, 40)
                Text(app.name).font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
            }
            .padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: 76).contentShape(Rectangle())
        }
        .buttonStyle(PanelButton(chosen: app.bundleID == page.model.firstChoice))
        .help(app.name)
    }

    @ViewBuilder private func icon(_ app: AppBarModel.App, _ side: CGFloat) -> some View {
        if let image = page.bar?.image(app.bundleID) {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: side, height: side)
        } else {
            Image(systemName: "app.dashed").font(.system(size: side * 0.7)).foregroundStyle(.secondary).frame(width: side, height: side)
        }
    }
}

/// A row or tile: a faint fill under the pointer, a stronger one for what Return opens.
private struct PanelButton: ButtonStyle {
    let chosen: Bool
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(configuration.isPressed ? 0.24 : chosen ? 0.18 : hovered ? 0.1 : 0)))
            .onHover { hovered = $0 }
    }
}
