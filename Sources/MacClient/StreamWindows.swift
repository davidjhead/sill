import AppKit
import AVFoundation
import Combine
import StreamProtocol

/// The other Mac's windows as this Mac's windows. Each window opened from the status item (and the
/// Desktop) is a window here, sized 1:1 in points to the window there, with no frame of its own: the
/// title bar is transparent and the picture fills it, so the other window's own title bar and
/// buttons sit under this window's, which close and minimize it here.
///
/// Every window open here is live. The key one is the host's main stream (kind 6, full rate, the one
/// input goes to); the stream view (`StreamInputView`, the client's display) moves to it. Each other
/// window of the host's is a side stream (kinds 29–31) at a lower rate, drawn by the window's own
/// layer (`SideView`); a host before side streams leaves them on its latest thumbnail. Focusing a
/// window makes it the main stream; its side picture stays until the main stream's first keyframe.
/// Main thread.
/// DEBUG: what the window manager does, on stderr ("windows: …").
func windowLog(_ line: @autoclosure () -> String) {
    #if DEBUG
    FileHandle.standardError.write(Data("windows: \(line())\n".utf8))
    #endif
}

final class StreamWindows: NSObject, NSWindowDelegate {
    private let client: StreamClient
    private(set) lazy var input: StreamInputView = {
        let view = StreamInputView(client: client)
        view.live = live
        return view
    }()
    /// A drag of files followed live on the other Mac (kind 38).
    private lazy var live = LiveDrop(client: client)
    private var open: [StreamSource: StreamWindow] = [:]
    /// The window whose stream the picture shows, once the host has switched to it.
    private var showing: StreamSource?
    private var subscriptions = Set<AnyCancellable>()
    /// Where the main stream is drawn: the focused window's own layer, switched when the new
    /// stream's parameter sets arrive (MainRouter), so no window ever shows another's picture.
    private let router = MainRouter()
    /// The last source this Mac asked the host for (a focus): the host drops a pick that comes while
    /// it is still switching, so one its list does not name is asked for again.
    private var requested: StreamSource?
    /// When `requested` was last asked for (uptime), for `listCame`.
    private var askedAt: TimeInterval = 0
    /// What the person closed here, which only a choice opens again.
    private var closedHere = ClosedHere()
    /// `requested` streams already, but another window was asked for just before it and the host may still
    /// switch there (A, then B, then A again): input waits until that has shown, or `watchPick`'s 1.5 s.
    private var unsettled = false
    /// Counts the picks, so an older pick's `watchPick` never ends a newer one's wait.
    private var picks = 0
    /// The other Mac is locked and its lists leave its windows out (LockedMac): the windows open here stay,
    /// and so does the list of them for the next session.
    private var withheld = false
    /// Just unlocked: the other Mac looks at its windows again, so one missing for a moment stays open.
    private var unlockSettling = false
    /// The Desktop window that opened by itself for the lock screen, over windows open here: it closes at
    /// the unlock and the window under it streams again.
    private var lockDesktop: StreamSource?
    /// A Dock icon per remote app with a window open here.
    let dock = DockProxies()
    /// The other Mac's Virtual Desktop in the Desktop window: whether it shows, and going to it.
    let stops: DesktopStops
    /// Asks for the launcher (a toolbar's launcher button).
    var onShowLauncher: (() -> Void)?
    /// Every window the host has listed this session: a window new to it opens here by itself when
    /// its app has a window open here (a new document, a dialog).
    private var known: Set<UInt32>?
    /// Each window's app, as the host last listed it (kept after the window leaves the list).
    private var appOf: [UInt32: String] = [:]

    init(client: StreamClient) {
        self.client = client
        self.stops = DesktopStops(client: client)
        super.init()
        stops.onChange = { [weak self] changed in self?.stopsChanged(virtual: changed) }
        client.$active.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { guard let self else { return }; self.activeChanged(self.local(self.client.active)) }
        }.store(in: &subscriptions)
        // Another display picked while the Desktop streams: the stream goes to that display's window.
        client.$desktopDisplay.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.client.active == .desktop else { return }
                self.activeChanged(self.local(.desktop))
            }
        }.store(in: &subscriptions)
        // Before the windows: a locked Mac's list is empty, and its windows have not closed. The list is
        // read as it is by then, so it always goes with the lock's state.
        client.$lockWhy.combineLatest(client.$lockView).sink { [weak self] _ in
            DispatchQueue.main.async { self?.lockChanged() }
        }.store(in: &subscriptions)
        client.$windows.sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.lockChanged()
                self.windowsChanged(self.client.windows)
            }
        }.store(in: &subscriptions)
        // An app's icon can come after its Dock icon started: it is badged and shown then.
        client.$icons.sink { [weak self] _ in DispatchQueue.main.async { self?.syncDock() } }.store(in: &subscriptions)
        client.$thumbnails.sink { [weak self] thumbs in
            DispatchQueue.main.async { self?.thumbnailsChanged(thumbs) }
        }.store(in: &subscriptions)
        client.$hostSideStreams.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.requestSideStreams() }
        }.store(in: &subscriptions)
        // The other Mac's Dock badges on this Mac's Dock icons of its apps.
        client.$hostBadges.removeDuplicates().sink { [weak self] badges in
            DispatchQueue.main.async { windowLog("dock: badges on the other Mac: \(badges)"); self?.syncDock() }
        }.store(in: &subscriptions)
        client.$hostAudio.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.requestSideStreams() }
        }.store(in: &subscriptions)
        let feeds = sideFeeds, route = router
        // Side streams through the router: never into the window the main stream draws, and a side
        // frame only after its own parameter sets (MainRouter).
        client.onSideParameterSets = { id, ps in
            if let feed = feeds.get(id) { route.sideParameterSets(ps, into: feed) }
        }
        client.onSideFrame = { id, data, isKey in
            if let feed = feeds.get(id) { route.sideFrame(data, isKeyframe: isKey, into: feed) }
        }
        dock.onFocus = { [weak self] app, window in self?.focus(app: app, window: window) }
        dock.onLaunch = { [weak self] app in self?.launchFromDock(app) }
        dock.askMenu = { [weak self] app in
            guard let self, self.client.hostDockMenu, self.client.connected else { return }
            self.client.send(.dockMenu, payload: Wire.encode(DockMenu(app: app, token: UInt32.random(in: 1...UInt32.max))))
        }
        dock.pressMenu = { [weak self] app, id, title in
            guard let self, self.client.hostDockMenu, self.client.connected else { return }
            windowLog("dock: \(app) › \(title) pressed on the other Mac")
            self.client.send(.dockMenu, payload: Wire.encode(DockMenu(app: app, token: UInt32.random(in: 1...UInt32.max), press: id, title: title)))
        }
        // The toolbars' refresh button shows where the other Mac has hidden displays; their "Keys to"
        // names the Mac.
        client.$hostRebuildDesk.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateToolbars() }
        }.store(in: &subscriptions)
        client.$macName.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateToolbars() }
        }.store(in: &subscriptions)
        // The link warning (LinkWarning) comes and goes with the other Mac's settings reports.
        client.$settings.map { $0.host?.link }.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateToolbars() }
        }.store(in: &subscriptions)
        // A Desktop window's shape (DesktopSizing): the frame its stream carries, the other Mac's
        // displays' sizes, and the Keep the Desktop's Shape setting.
        client.$videoSize.removeDuplicates().sink { [weak self] size in
            DispatchQueue.main.async { self?.videoSizeChanged(size) }
        }.store(in: &subscriptions)
        client.$hostDisplays.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.reshapeAll() }
        }.store(in: &subscriptions)
        NotificationCenter.default.addObserver(forName: DesktopSizing.changed, object: nil, queue: .main) { [weak self] _ in
            self?.reshapeAll()
        }
        // The person at the other Mac took these windows back: they close here (and may be opened again).
        client.onTakenBack = { [weak self] ids in
            guard let self else { return }
            windowLog("taken back by the other Mac: \(ids)")
            for id in ids { self.open[.window(id)]?.close() }
        }
        client.onDockMenu = { [weak self] menu in
            guard let items = menu.items else { return }
            windowLog("dock: \(menu.app)'s menu on the other Mac: \(items.filter { $0.separator != true }.map(\.title))")
            self?.dock.setMenu(menu.app, items)
        }
        dock.onClose = { [weak self] app in
            guard let self else { return }
            for (source, window) in self.open {
                if app == DockProxies.desktopApp ? (source == .desktop || self.display(of: source) != nil)
                                                 : { if case .window(let id) = source { return self.appOf[id] == app }; return false }() {
                    window.close()
                }
            }
        }
        client.onDragOffer = { [weak self] offer in self?.input.dragOffer = offer.files.isEmpty ? nil : offer }
        _ = input   // makes the display view, which takes the client's frame hooks
        // The display view decodes too, for the picture's geometry (input), but never shows: each
        // window's own layer is its picture, the main stream's while it is focused.
        input.display.isHidden = true
        input.onGesture = { [weak self] gesture, fingers in self?.sendGesture(gesture, fingers: fingers) }
        input.onAppsShortcut = { [weak self] isRepeat in self?.toggleApps(isRepeat: isRepeat) ?? false }
        input.viewportAllowed = { [weak self] in
            guard let self, let window = self.input.window as? StreamWindow else { return false }
            return window.source == self.local(self.client.active) && window.source == self.showing
        }
        input.holding = { [weak self] in
            guard let self else { return false }
            // Locked, and this view not on the Desktop: nothing typed for a window goes to the lock screen.
            if self.withheld, let showing = self.showing, !self.isDesktop(showing) { return true }
            guard let wanted = self.requested else { return false }
            return self.unsettled || self.local(self.client.active) != wanted
        }
        let router = self.router
        // The Desktop as the window of the display it shows (Self.local), so two displays are two streams.
        client.onWindowListActive = { [weak self] active, display in
            OpenTiming.mark("list names \(active)")
            DispatchQueue.main.async { self?.listCame(active) }
            router.listed(active: active == .desktop && display != nil ? .window(DesktopWindow.id(display: display!)) : active)
        }
        let shownPS = client.onParameterSets
        client.onParameterSets = { ps in OpenTiming.parameterSets(); shownPS?(ps); router.parameterSets(ps) }
        let shownFrame = client.onFrame
        client.onFrame = { [weak self] data, isKey in
            OpenTiming.frame(data.count, keyframe: isKey)
            shownFrame?(data, isKey)
            router.frame(data, isKeyframe: isKey)
            // A window's first picture: its placeholder (the last session's thumbnail) goes, so a picture of
            // another shape has black bars around it, never the old picture blurred (David, 2026-12-10).
            if isKey, let feed = router.drawingInto { DispatchQueue.main.async { self?.pictureCame(into: feed) } }
            if OpenTiming.enabled, let feed = OpenTiming.feed, router.draws(into: feed) { OpenTiming.firstDrawn(data.count, keyframe: isKey) }
        }
    }

    var openSources: Set<StreamSource> { Set(open.keys) }

    /// The main stream drew a keyframe into `feed`: that window has its own picture now, and its placeholder goes for
    /// good (its layer keeps the last picture while another window streams). Main thread.
    private func pictureCame(into feed: FrameSink) {
        for window in open.values where window.side.feed === feed && !window.placeholder.isHidden {
            window.placeholder.isHidden = true
        }
    }

    // MARK: Windows kept across sessions

    /// A window open here, as remembered for the next session with this Mac: its ID (stable while
    /// its app runs), and its app and title to find it again after the app relaunched. The Desktop's has ID 0, which no
    /// window has, and its Dock icon's name as its app; the other Mac keeps the stop it was on (DesktopDisplays.choiceGrace).
    private struct Kept: Codable { let id: UInt32; let app: String; let title: String }
    private var keptKey: String { "SillClient.openWindows." + client.macName }
    /// Off while windows close for the session's end, so the list survives it.
    private var keeping = true
    /// The list has been looked at for this session.
    private var restored = false
    /// Called once last session's windows are open again, with whether the launcher should come back in
    /// front of them (AppDelegate): only when this opened some and nothing was opened here before them.
    var onRestored: ((_ launcherBack: Bool) -> Void)?

    private func keep() {
        // Not while the other Mac is locked: its list names no window, and an empty list would be saved.
        guard keeping, !withheld, !unlockSettling, client.connected, !client.macName.isEmpty else { return }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "SillResizeTest") { return }   // never the real session's list
        #endif
        let ordered = NSApp.orderedWindows.compactMap { $0 as? StreamWindow }.map(\.source).filter { open[$0] != nil }.reversed()
        let kept = ordered.compactMap { source -> Kept? in
            if source == .desktop { return Kept(id: 0, app: DockProxies.desktopApp, title: "") }
            guard case .window(let id) = source, let w = client.windows.first(where: { $0.id == id }) else { return nil }
            return Kept(id: id, app: w.bundleID, title: w.title)
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(kept), forKey: keptKey)
    }

    /// The windows open in the last session with this Mac, opened again (back to front, the last one
    /// key), once its first list has come.
    private func restore() {
        guard !restored, client.connected, !client.windows.isEmpty else { return }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "SillResizeTest") { restored = true; return }   // the test's own window only
        #endif
        restored = true
        // A window opened here before the list came (the Desktop chosen at once from the launcher) is the
        // one in use: last session's windows come back behind it, and the launcher stays where it is.
        let chosen = !open.isEmpty
        var reopened = 0
        defer { onRestored?(reopened > 0 && !chosen) }
        windowLog("restore: key \(keptKey), saved \(UserDefaults.standard.data(forKey: keptKey)?.count ?? 0) bytes")
        guard let data = UserDefaults.standard.data(forKey: keptKey),
              let kept = try? JSONDecoder().decode([Kept].self, from: data), !kept.isEmpty else { return }
        var used = Set<UInt32>()
        let found = kept.compactMap { k -> StreamSource? in
            if k.id == 0, k.app == DockProxies.desktopApp { return .desktop }
            let w = client.windows.first { $0.id == k.id && !used.contains($0.id) }
                ?? client.windows.first { $0.bundleID == k.app && $0.title == k.title && !used.contains($0.id) }
            guard let w else { return nil }
            used.insert(w.id)
            return .window(w.id)
        }
        let inUse = chosen ? NSApp.orderedWindows.first { $0 is StreamWindow && $0.isVisible } : nil
        for (i, source) in found.enumerated() where open[source] == nil {
            open(source, focus: !chosen && i == found.count - 1)
            reopened += 1
        }
        inUse?.orderFront(nil)   // opened unfocused, they came in front of it: it goes back on top
    }

    /// Each window's side stream decoder, by the host's window ID, for the network queue.
    private let sideFeeds = FeedBox()

    /// Every window open here but the main stream's, as side streams (a host that streams fewer
    /// takes the first ones: the most recently used first).
    func requestSideStreams() {
        guard client.connected else { return }
        // Every window open here, the focused one too: the host streams it as the main stream, not
        // as a side one, and keeps them all on Sill's desk, also between two picks.
        // Only windows still open: a closing one is still among AppKit's while it closes, and asked
        // for then, the host kept it on its desk, captured, the sharing indicator on (2026-10-12).
        let ordered = NSApp.orderedWindows.compactMap { $0 as? StreamWindow }.map(\.source).filter { open[$0] != nil }
        let ids = ordered.compactMap { source -> UInt32? in
            guard case .window(let id) = source else { return nil }
            return id
        }
        // Every window with what belongs to it: its menus, popovers, sheets and the system's panels.
        client.requestSideStreams(ids, wholeApp: true, screen: Self.largestScreen,
                                  audio: client.hostAudio && AudioPlayer.enabled ? true : nil, audioCodec: AudioPlayer.codec)
    }

    /// This Mac's largest display, in points: the room the host keeps for each window (Sill's desk).
    static var largestScreen: CGSize? {
        NSScreen.screens.map(\.frame.size).max { $0.width * $0.height < $1.width * $1.height }
    }

    /// Shows the window for `source`, making it if there is none, and gives it the keyboard, which
    /// asks the host for its stream.
    func open(_ source: StreamSource, focus: Bool = true) {
        windowLog("open \(source) focus \(focus) (already open: \(open[source] != nil))")
        if focus { dockAskedAt = Date() }   // a window brought forward here: Sill Viewer's activation is for it
        guard source != .none else { return }
        closedHere.opened(source)
        if let window = open[source] {
            if window.isMiniaturized { window.deminiaturize(nil) }
            if focus { window.makeKeyAndOrderFront(nil); NSApp.activate() } else { window.orderFront(nil) }
            #if DEBUG
            if focus, AgentHarness.enabled { flipTest(to: source) }
            #endif
            return
        }
        let size = initialSize(source)
        let window = StreamWindow(source: source, size: size)
        window.delegate = self
        window.isDesktop = display(of: source) != nil || source == .desktop
        window.sizer = { [weak self, weak window] command in
            guard let self, let window else { return }
            self.size(window, command)
        }
        let toolbar = WindowToolbar(window: window, client: client, desktop: window.isDesktop)
        toolbar.onRefresh = { [weak self] in self?.refreshDesk() }
        toolbar.scaling = { [weak self, weak window] in window.flatMap { self?.scaling($0) } }
        toolbar.onScale = { [weak self, weak window] scale in if let window { self?.setScale(scale, for: window) } }
        toolbar.stops = window.isDesktop ? stops : nil
        toolbar.onLauncher = { [weak self] in self?.onShowLauncher?() }
        toolbar.onGesture = { [weak self] gesture, fingers in self?.sendGesture(gesture, fingers: fingers) }
        toolbar.appBar.onPick = { [weak self] app, own in self?.openFromBar(app, ownWindow: own) }
        window.toolbarController = toolbar
        // The toolbar made the picture's area taller (28 points): at its size again, or the other Mac makes its window that
        // much taller at every opening.
        window.setContentSize(size)
        if case .window(let id) = source {
            window.container.over = { [weak self] info, at in self?.dragOver(info, at: at, window: id) ?? [] }
            window.container.exited = { [weak self] info in self?.live.exited(info) }
            window.container.onDrop = { [weak self] info, at in self?.dropped(info, at: at, window: id) ?? false }
            window.container.onBackgroundInput = { [weak self] event in self?.client.sendWindowInput(id, event) }
            window.container.onBackgroundPress = { [weak self, weak window] event in
                guard let self, let window else { return }
                self.heldPress = (window.source, event.locationInWindow, Date())
                // The key one already, its stream gone to what another device chose: no focus change says so.
                if window.isKeyWindow { self.focused(window) }
                window.makeKeyAndOrderFront(nil)
                NSApp.activate()
            }
        }
        window.onVirtualDesktop = showsVirtualDesktop(window)
        window.title = title(source)
        toolbar.update()   // the app bar, on the Virtual Desktop
        window.placeholder.image = thumbnail(source)
        if case .window(let id) = source {
            sideFeeds.set(id, window.side.feed)
            appOf[id] = client.windows.first { $0.id == id }?.bundleID ?? appOf[id]
        }
        open[source] = window
        router.register(source, window.side.feed)   // the main stream goes here whenever the host streams this
        defer { syncDock(); keep() }
        applyShape(window, adjust: true)   // a Desktop whose display the other Mac lists: its shape at once
        window.center()
        if let key = NSApp.keyWindow as? StreamWindow, key !== window {
            window.setFrameTopLeftPoint(NSPoint(x: key.frame.minX + 28, y: key.frame.maxY - 28))
        }
        if focus {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            #if DEBUG
            // The agent harness's app is never in front, so no window of it becomes key: what becoming key
            // does (the pick) is done here, as -SillFlipTest does it.
            if AgentHarness.enabled { flipTest(to: source) }
            #endif
        } else {
            window.orderFront(nil)
            requestSideStreams()
        }
    }

    // MARK: Drops on a window shown beside the streamed one

    /// Followed live on a Mac that takes that (LiveDrop), else only accepted for a drop where let go.
    private func dragOver(_ info: NSDraggingInfo, at: CGPoint, window: UInt32) -> NSDragOperation {
        if live.enabled { return live.over(info, window: window, at: at) }
        return acceptsDrop(info) ? .copy : []
    }

    private func acceptsDrop(_ info: NSDraggingInfo) -> Bool {
        guard client.hostFileDrop, client.connected else { return false }
        let ok = info.draggingSource is StreamInputView ? !input.outgoing.isEmpty : !droppedFiles(info).isEmpty
        windowLog("drop: over a window, source \(String(describing: info.draggingSource.map { type(of: $0) })), own files \(input.outgoing.count), types \(info.draggingPasteboard.types?.map(\.rawValue).prefix(4) ?? []) → \(ok)")
        return ok
    }

    private func droppedFiles(_ info: NSDraggingInfo) -> [URL] {
        LiveDrop.files(info)
    }

    /// Files from this Mac go across and are dropped there; the other Mac's own files, dragged out of
    /// one of its windows, are dropped from where they are, nothing copied either way.
    private func dropped(_ info: NSDraggingInfo, at: CGPoint, window: UInt32) -> Bool {
        windowLog("drop: let go on window \(window) at \(at)")
        if live.enabled { return live.drop(info, window: window, at: at) }
        guard client.hostFileDrop else { return false }
        if info.draggingSource is StreamInputView {
            let own = input.outgoing
            guard let offer = own.first?.offer else { return false }
            input.outgoing = []
            client.send(.fileDrop, payload: Wire.encode(FileDrop(files: own.map { UInt32($0.index) }, x: Double(at.x), y: Double(at.y),
                                                                  offer: offer, window: window)))
            windowLog("drop: \(own.count) of the other Mac's own files moved onto window \(window), nothing copied")
            return true
        }
        let urls = droppedFiles(info)
        guard !urls.isEmpty else { return false }
        StreamInputView.send(urls, at: at, client: client, window: window)
        return true
    }

    /// The Dock icons follow the windows open here, by app: once per turn of the run loop, however many
    /// asked (connecting brings an icon each for a hundred apps, and every list, focus and badge asks).
    private func syncDock() {
        guard !dockSyncQueued else { return }
        dockSyncQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.dockSyncQueued = false
            self.syncDockNow()
        }
    }
    private var dockSyncQueued = false

    private func syncDockNow() {
        var apps: [String: DockProxies.AppWindows] = [:]
        var byApp: [String: [DockProxies.Window]] = [:]
        // Each app's front window (the Dock's ✓): the first of its windows here in this Mac's order.
        var front: [String: UInt32] = [:]
        for case let window as StreamWindow in NSApp.orderedWindows where !window.isMiniaturized && window.isVisible {
            if case .window(let id) = window.source, let app = appOf[id], front[app] == nil { front[app] = id }
        }
        for (source, window) in open {
            guard case .window(let id) = source, let app = appOf[id] else { continue }
            let w = client.windows.first { $0.id == id }
            let state: DockProxies.Window.State = window.isMiniaturized ? .minimized : (front[app] == id ? .front : .other)
            byApp[app, default: []].append(DockProxies.Window(id: id, title: w.map { $0.title.isEmpty ? $0.appName : $0.title } ?? title(source),
                                                              state: state))
        }
        // The Desktop's windows: its own Dock icon (DockProxies.desktopApp), with each display's in its menu.
        let desktops: [DockProxies.Window] = open.compactMap { source, window in
            guard source == .desktop || display(of: source) != nil else { return nil }
            let id: UInt32 = { if case .window(let id) = source { return id }; return 0 }()
            return DockProxies.Window(id: id, title: title(source), state: window.isMiniaturized ? .minimized : .other)
        }
        if !desktops.isEmpty {
            apps[DockProxies.desktopApp] = DockProxies.AppWindows(name: "Desktop", icon: DockProxies.desktopIcon,
                                                                  windows: desktops.sorted { $0.title < $1.title })
        }
        for (app, windows) in byApp {
            // The window's app name, else the installed app's (a window of another Space can come
            // with none), never the bundle ID if either is known.
            let name = [client.windows.first { $0.bundleID == app && !$0.appName.isEmpty }?.appName,
                        client.apps.first { $0.bundleID == app }?.name].compactMap { $0 }.first ?? app
            apps[app] = DockProxies.AppWindows(name: name, icon: client.icons[app], windows: windows.sorted { $0.title < $1.title },
                                               badge: client.hostBadges[app])
        }
        dock.sync(apps)
    }

    /// Every window's toolbar as things are now (the refresh button, the Mac's name, the link warning),
    /// and the link warning's toast.
    func updateToolbars() {
        for window in open.values { window.toolbarController?.update() }
        updateLinkToast()
    }

    /// The link warning's toast (LinkToast) and the warning it was shown for: once per warning.
    private(set) var linkToast: LinkToast?
    private var toastedWarning: AwayCopy.Callout?

    /// A new link warning toasts in the session's front window; one that clears takes its toast away
    /// and lets the next warning toast again.
    private func updateLinkToast() {
        guard let warning = LinkWarning.callout(client) else {
            toastedWarning = nil
            linkToast?.hide(); linkToast = nil
            return
        }
        guard warning != toastedWarning else { return }
        let front = (NSApp.keyWindow as? StreamWindow)
            ?? NSApp.orderedWindows.first { $0 is StreamWindow && $0.isVisible && !$0.isMiniaturized } as? StreamWindow
        guard let front else { return }   // no session window: the launcher's banner says it
        toastedWarning = warning
        linkToast?.hide()
        let toast = LinkToast(warning) { [weak self] in
            guard let self, let change = warning.button?.change else { return }
            windowLog("link: the toast's \(warning.button?.title ?? "") pressed")
            self.client.changeSettings(change)
        }
        toast.show(in: front.container)
        linkToast = toast
        windowLog("link: toast in \(front.source): \(warning.text)")
    }

    /// A toolbar's refresh: the other Mac makes its hidden displays again (a picture black or wrong).
    private func refreshDesk() {
        guard client.hostRebuildDesk, client.connected else { return }
        windowLog("refresh: asking the other Mac to make its hidden displays again")
        client.send(.rebuildDesk, payload: Data())
    }

    // MARK: The size things are drawn at (StreamScale)

    /// Whether `window` shows the other Mac's Virtual Desktop: only the one Desktop window of a host that has stops
    /// (a host that lists its displays gives each a window of its own, and has no Virtual Desktop).
    private func showsVirtualDesktop(_ window: StreamWindow) -> Bool { window.source == .desktop && stops.onVirtual }

    /// What `window`'s size is kept under: its app, or the Virtual Desktop; nil for a screen's Desktop, never scaled.
    private func scaleApp(_ window: StreamWindow) -> String? {
        if window.isDesktop { return showsVirtualDesktop(window) ? StreamScale.desktopApp : nil }
        guard case .window(let id) = window.source else { return nil }
        return appOf[id]
    }

    /// The size chosen for `window`, and what its picture area can have of it; nil where there is none to choose.
    func scaling(_ window: StreamWindow) -> StreamScaling? {
        guard let app = scaleApp(window) else { return nil }
        let area = window.contentLayoutRect.size
        let width = Double(area.width), height = Double(area.height)
        let desktop = window.isDesktop
        return StreamScaling(chosen: StreamScale.scale(mac: client.macName, app: app)) { scale in
            desktop ? StreamScale.desktopScale(width: width, height: height, scale: scale)
                    : ViewportCap.held(scale, width: width, height: height)
        }
    }

    /// A size chosen in `window`'s menu: kept for its app, and laid out again there at once if its stream shows; the
    /// app's other windows take it as each is next in front.
    func setScale(_ scale: Double, for window: StreamWindow) {
        guard let app = scaleApp(window) else { return }
        windowLog("scale: \(app) at \(scale)")
        StreamScale.set(scale, mac: client.macName, app: app)
        updateToolbars()
        guard window.source == showing, requested == nil else { return }   // else `attach` sends it
        applyScale(window)
        input.sendViewport(after: 0)
    }

    /// The stream view's scale for the window it is in.
    private func applyScale(_ window: StreamWindow) {
        let scale = scaleApp(window).map { StreamScale.scale(mac: client.macName, app: $0) }
        input.textScale = window.isDesktop ? nil : scale ?? 1
        input.desktopScale = window.isDesktop ? scale : nil
    }

    /// The Desktop went to the Virtual Desktop or back to a screen (`virtual`), or its stops changed.
    private func stopsChanged(virtual: Bool) {
        defer { updateToolbars(); openBarApp() }
        if virtual, stops.onVirtual, stops.asked {   // turned on from the settings: it shows
            closedHere.opened(.desktop)
            closedHere.desktopAsked(now: ProcessInfo.processInfo.systemUptime)
        }
        guard virtual, let window = open[.desktop] else { return }
        window.onVirtualDesktop = stops.onVirtual
        applyShape(window, adjust: true)   // resized freely on the Virtual Desktop, which follows; back at the screen's shape
        guard showing == .desktop else { return }
        applyScale(window)
        input.sendViewportNow()   // now: the host makes its display at the size it has by then
    }

    // MARK: A Desktop window's size (DesktopSizing)

    /// The main stream's frame changed size: the Desktop window showing it takes its shape (a new
    /// display, the other Mac's resolution changed, the Resolution setting). Only while the other Mac
    /// says the Desktop streams, so an app window's frame is never taken for the Desktop's.
    private func videoSizeChanged(_ size: CGSize) {
        guard size.width > 0, size.height > 0, client.active == .desktop,
              let window = open[local(.desktop)], window.isDesktop, window.desktopFrame != size else { return }
        // The Virtual Desktop's frame follows this window: taken as its shape, each would resize the other.
        guard !showsVirtualDesktop(window) else { return }
        windowLog("desktop: \(window.source)'s frame is \(Int(size.width))×\(Int(size.height))")
        let first = window.desktopFrame == .zero
        window.desktopFrame = size
        applyShape(window, adjust: !first)
        // A new Desktop window opens at Actual Size, or fitted to the screen when that is too big.
        if first { self.size(window, .actual) }
    }

    private func reshapeAll() {
        for window in open.values where window.isDesktop { applyShape(window, adjust: true) }
    }

    /// The Desktop's proportions: the frame its stream carried, else its display's size as listed.
    private func desktopShape(_ window: StreamWindow) -> CGSize? {
        if window.desktopFrame.width > 0 { return window.desktopFrame }
        if let d = display(of: window.source), d.width > 0, d.height > 0 { return CGSize(width: d.width, height: d.height) }
        return nil
    }

    /// The other Mac's Desktop in its points: its display's listed size, else from the frame.
    private func desktopPoints(_ window: StreamWindow) -> CGSize? {
        if let d = display(of: window.source), d.width > 0, d.height > 0 { return CGSize(width: d.width, height: d.height) }
        guard window.desktopFrame.width > 0 else { return nil }
        return DesktopSizing.points(frame: window.desktopFrame, captureScale: client.settings.displayed?.captureScale)
    }

    /// Keep the Desktop's Shape on a window: AppKit keeps the picture area's proportions while it is
    /// resized. `adjust`: the window takes the shape now too, keeping its width (held to the screen),
    /// never during a resize or in full screen. Off: free resizing again.
    private func applyShape(_ window: StreamWindow, adjust: Bool) {
        guard window.isDesktop else { return }
        guard DesktopSizing.keepsShape, !showsVirtualDesktop(window), let shape = desktopShape(window) else {
            window.contentResizeIncrements = NSSize(width: 1, height: 1)   // clears the aspect ratio
            return
        }
        window.contentAspectRatio = shape
        guard adjust, !window.inLiveResize, !window.styleMask.contains(.fullScreen) else { return }
        let now = window.contentLayoutRect.size
        var want = DesktopSizing.keepingWidth(now.width, shape: shape)
        let room = contentRoom(window)
        if want.width > room.width || want.height > room.height { want = DesktopSizing.fit(shape: shape, room: room) }
        guard abs(want.width - now.width) > 0.5 || abs(want.height - now.height) > 0.5 else { return }
        setContent(window, want, keepTop: true)
    }

    /// Actual Size or Fit to Screen on a Desktop window.
    func size(_ window: StreamWindow, _ command: DesktopSizing.Command) {
        guard window.isDesktop, !window.styleMask.contains(.fullScreen),
              let shape = desktopShape(window), let points = desktopPoints(window) else { return }
        let room = contentRoom(window)
        let content: CGSize
        switch command {
        case .actual:
            let (size, scale) = DesktopSizing.actual(points: points, room: room)
            content = size
            windowLog("desktop: actual size \(Int(points.width))×\(Int(points.height)) pt" + (scale < 1 ? ", too big: fitted at \(Int((scale * 100).rounded()))%" : ""))
        case .fit:
            content = DesktopSizing.fit(shape: shape, room: room)
            windowLog("desktop: fit to screen \(Int(content.width))×\(Int(content.height)) pt")
        }
        setContent(window, content, keepTop: false)
    }

    /// The picture area a window can have on its screen: the visible frame less the title bar and toolbar.
    private func contentRoom(_ window: NSWindow) -> CGSize {
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        let chrome = window.frame.height - window.contentLayoutRect.height
        return CGSize(width: visible.width, height: visible.height - chrome)
    }

    /// The window's picture area set to `content`: its top edge kept (a shape change), or centred where
    /// it was (Actual Size, Fit to Screen); held inside the screen's visible frame either way.
    private func setContent(_ window: NSWindow, _ content: CGSize, keepTop: Bool) {
        let chrome = CGSize(width: window.frame.width - window.contentLayoutRect.width,
                            height: window.frame.height - window.contentLayoutRect.height)
        let old = window.frame
        var frame = NSRect(x: 0, y: 0, width: content.width + chrome.width, height: content.height + chrome.height)
        frame.origin.x = keepTop ? old.minX : old.midX - frame.width / 2
        frame.origin.y = keepTop ? old.maxY - frame.height : old.midY - frame.height / 2
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        window.setFrame(frame.integral, display: true, animate: !AppDelegate.agent && window.isVisible)
    }

    /// The green button and a double-click on the title bar: a Desktop window fits the screen at its
    /// shape; an app's window zooms as AppKit's does.
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
        guard let window = window as? StreamWindow, window.isDesktop, !showsVirtualDesktop(window), let shape = desktopShape(window) else { return newFrame }
        let content = DesktopSizing.fit(shape: shape, room: contentRoom(window))
        let chrome = CGSize(width: window.frame.width - window.contentLayoutRect.width,
                            height: window.frame.height - window.contentLayoutRect.height)
        var frame = NSRect(x: 0, y: 0, width: content.width + chrome.width, height: content.height + chrome.height)
        frame.origin.x = newFrame.midX - frame.width / 2
        frame.origin.y = newFrame.maxY - frame.height
        return frame
    }

    #if DEBUG
    /// The harness: a Desktop window's points, and whether its picture area has the stream's shape
    /// (within a point), is at Actual Size (or Actual Size fitted to the screen), or fills the screen.
    func sizingForTest(_ window: StreamWindow) -> (points: CGSize, keptShape: Bool, actualSize: Bool, fitsScreen: Bool)? {
        guard let shape = desktopShape(window), let points = desktopPoints(window) else { return nil }
        let c = window.contentLayoutRect.size
        let kept = abs(c.width * shape.height / shape.width - c.height) <= 1.5
        let room = contentRoom(window)
        let actual = DesktopSizing.actual(points: points, room: room).size
        let fit = DesktopSizing.fit(shape: shape, room: room)
        let near = { (a: CGSize, b: CGSize) in abs(a.width - b.width) <= 1.5 && abs(a.height - b.height) <= 1.5 }
        return (points, kept, near(c, actual), near(c, fit))
    }
    #endif

    /// Full screen hides the toolbar with the menu bar, so the picture has the whole screen.
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposed: NSApplication.PresentationOptions = []) -> NSApplication.PresentationOptions {
        proposed.union([.autoHideToolbar, .autoHideMenuBar, .fullScreen])
    }

    /// From a Dock icon: one window, or every window of the app (the most recent one key).
    private func focus(app: String, window: UInt32?) {
        dockAskedAt = Date()
        if app == DockProxies.desktopApp {
            if let window { open(window == 0 ? .desktop : .window(window)); return }
            let mine = NSApp.orderedWindows.compactMap { $0 as? StreamWindow }.filter { $0.source == .desktop || display(of: $0.source) != nil }
            for w in mine.reversed() { if w.isMiniaturized { w.deminiaturize(nil) }; w.orderFront(nil) }
            mine.first?.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        if let window { open(.window(window)); return }
        let mine = NSApp.orderedWindows.compactMap { $0 as? StreamWindow }.filter {
            guard case .window(let id) = $0.source else { return false }
            return appOf[id] == app
        }
        for w in mine.reversed() { if w.isMiniaturized { w.deminiaturize(nil) }; w.orderFront(nil) }
        mine.first?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }


    /// Apps whose Dock icon, kept in the Dock, was clicked before the other Mac was connected.
    private var dockLaunches: Set<String> = []
    private var lastDockLaunch: [String: Date] = [:]

    /// A kept Dock icon clicked with none of its app's windows open here: its windows on the other
    /// Mac open here, or, with none there, the app is launched there (its first window then streams
    /// here, as an app opened from the status item does).
    /// When a Dock icon of the other Mac's last asked for its windows, or a window was brought forward here
    /// (from the launcher, the menu bar's menu): Sill Viewer coming forward then is for them, not for its
    /// launcher (AppDelegate).
    private(set) var dockAskedAt = Date.distantPast

    private func launchFromDock(_ app: String) {
        dockAskedAt = Date()
        guard client.connected, known != nil || (withheld && app == DockProxies.desktopApp) else { dockLaunches.insert(app); return }
        if app == DockProxies.desktopApp {
            // The Desktop's icon kept in the Dock, clicked with no Desktop open: the Desktop (the main display's).
            if let main = client.hostDisplays.first(where: { $0.main == true }) ?? client.hostDisplays.first {
                open(.window(DesktopWindow.id(display: main.id)))
            } else {
                open(.desktop)
            }
            return
        }
        dockLaunches.remove(app)
        // The Dock icon asks as it starts and as it becomes active: one answer.
        if let last = lastDockLaunch[app], Date().timeIntervalSince(last) < 3 { return }
        lastDockLaunch[app] = Date()
        windowLog("dock: \(app) asked for from the Dock")
        openApp(app)
    }

    /// An app chosen here (the launcher, a kept Dock icon): its windows on the other Mac open here, the
    /// front one focused, when it has any (LauncherModel.openableWindows); with none, it is launched
    /// there and its first window streams here.
    func openApp(_ bundleID: String) {
        // On the Virtual Desktop in use here, with Open apps on it: there, an app running already too (a launch: the other
        // Mac brings its window over, and picks nothing), as the iPhone's Apps list does. A window's own tile still opens here.
        if appsOpenOnDesktop {
            windowLog("open app \(bundleID): on the Virtual Desktop")
            // One it cannot bring there (in full screen) it picks as before, and that window opens here.
            closedHere.launched(windows: appOf.filter { $0.value == bundleID }.map(\.key))
            // It waits up to 30 s for the app's first window there (VirtualDesktopApps.Waits), before it picks one.
            closedHere.launching(bundleID, until: ProcessInfo.processInfo.systemUptime + 35)
            client.launch(bundleID: bundleID)
            open(.desktop)
            return
        }
        let theirs = LauncherModel.openableWindows(of: bundleID, in: client.windows)
        windowLog("open app \(bundleID): \(theirs.isEmpty ? "launching it" : "\(theirs.count) window(s) open there")")
        guard let front = theirs.first else {
            closedHere.launched(windows: appOf.filter { $0.value == bundleID }.map(\.key))
            closedHere.launching(bundleID, until: .infinity)
            client.launch(bundleID: bundleID)
            return
        }
        for w in theirs.dropFirst().reversed() { open(.window(w.id), focus: false) }
        open(.window(front.id), focus: true)
    }

    /// An app chosen in the Virtual Desktop's app bar (AppBar). It opens there, as `openApp` does; with an app's window streaming
    /// instead (the bar was clicked in a window behind it), the Desktop comes back first and the app is asked for once it
    /// streams, since the other Mac opens an app on its Virtual Desktop only while that shows. `ownWindow` (⌥): the app's
    /// windows open as windows of this Mac; one with none there is opened on the Virtual Desktop all the same.
    func openFromBar(_ bundleID: String, ownWindow: Bool) {
        LauncherMemory.shared.used(bundleID)
        barApp = nil
        let theirs = LauncherModel.openableWindows(of: bundleID, in: client.windows)
        if ownWindow, let front = theirs.first {
            windowLog("app bar: \(bundleID) in its own windows")
            for w in theirs.dropFirst().reversed() { open(.window(w.id), focus: false) }
            open(.window(front.id), focus: true)
            return
        }
        guard stops.opensApps == true, open[.desktop] != nil, client.active != .desktop || requested != nil else {
            return openApp(bundleID)
        }
        windowLog("app bar: \(bundleID) once the Virtual Desktop streams")
        barApp = (bundleID, Date())
        open(.desktop)
    }
    /// The app the bar was asked for while the Desktop was not streaming.
    private var barApp: (id: String, at: Date)?

    /// The Virtual Desktop streams again: the app the bar was asked for meanwhile, within 8 s.
    private func openBarApp() {
        guard let app = barApp else { return }
        guard Date().timeIntervalSince(app.at) < 8 else { barApp = nil; return }
        guard requested == nil, appsOpenOnDesktop else { return }
        barApp = nil
        openApp(app.id)
    }

    /// ⌃⌘A on the Virtual Desktop: its Apps panel. False anywhere else, where the keys go to the other Mac.
    private func toggleApps(isRepeat: Bool) -> Bool {
        guard let bar = (input.window as? StreamWindow)?.toolbarController?.appBar, bar.isShown else { return false }
        if !isRepeat { bar.togglePanel() }
        return true
    }

    /// Whether an app chosen here opens on the other Mac's Virtual Desktop: the Desktop window streams it, and the other Mac
    /// says apps open on it (HostSettingsState.opensAppsOnVirtualDesktop).
    private var appsOpenOnDesktop: Bool {
        client.active == .desktop && open[.desktop] != nil && stops.onVirtual && client.settings.host?.opensAppsOnVirtualDesktop == true
    }

    func closeAll() {
        keeping = false
        defer { keeping = true; restored = false }
        for window in open.values { window.delegate = nil; window.close() }
        open.removeAll()
        known = nil
        closedHere.forgetAll()
        sideFeeds.removeAll()
        client.requestSideStreams([], wholeApp: true, screen: Self.largestScreen)
        dock.quitAll()
        router.reset()
        showing = nil
        forgetPick()
        input.dropHeld()
        withheld = false
        unlockSettling = false
        lockDesktop = nil
        barApp = nil
    }

    private func forgetPick() {
        requested = nil
        unsettled = false
    }

    func letGo() { input.letGo() }

    // MARK: Following the host

    /// The host streams `active`: a source this Mac chose, or one the host picked (an app opened
    /// from the status item streams its new window). The window for it gets the picture, made if
    /// there is none.
    /// The host's source as this Mac's windows know it: on a host that lists its displays, the Desktop is
    /// the Desktop window of the display it shows (DesktopWindow), one window per display.
    func local(_ source: StreamSource) -> StreamSource {
        guard source == .desktop, !client.hostDisplays.isEmpty, let d = client.desktopDisplay else { return source }
        return .window(DesktopWindow.id(display: d))
    }

    /// The display a Desktop window shows; nil for the other Mac's windows.
    private func display(of source: StreamSource) -> DisplayInfo? {
        guard case .window(let id) = source, let d = DesktopWindow.display(of: id) else { return nil }
        return client.hostDisplays.first { $0.id == d }
    }

    private func isDesktop(_ source: StreamSource) -> Bool {
        if source == .desktop { return true }
        guard case .window(let id) = source else { return false }
        return DesktopWindow.display(of: id) != nil
    }

    /// The other Mac locked, or unlocked. Locked, its lists name no windows and it streams its lock screen (or
    /// a placeholder) as the Desktop: nothing closes here, and what waited for a window is dropped. Unlocked,
    /// the window in front here streams again.
    private func lockChanged() {
        let now = client.connected && client.lockWhy != nil && !client.lockView
        guard now != withheld else { return }
        withheld = now
        windowLog(now ? "the other Mac is locked: the windows here stay" : "the other Mac is unlocked")
        if now {
            unlockSettling = false
            closedHere.locked()
            forgetPick()
            input.dropHeld()
            return
        }
        guard client.connected else { return }
        unlockSettling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.unlockSettling else { return }
            self.unlockSettling = false
            self.closedHere.unlockOver()
            self.windowsChanged(self.client.windows)   // one really closed meanwhile closes here now
            self.keep()
        }
        let desktop = lockDesktop.flatMap { open[$0] }
        lockDesktop = nil
        if let desktop {
            desktop.close()   // the next window here takes the stream (windowWillClose)
        }
        // Also after the close: a window chosen during the lock is the key one already, and is not told again.
        if let key = NSApp.keyWindow as? StreamWindow, open[key.source] === key, requested != key.source {
            focused(key)
        }
    }

    private func activeChanged(_ active: StreamSource) {
        windowLog("host streams \(active) (requested \(String(describing: requested)), showing \(String(describing: showing)))")
        let now = ProcessInfo.processInfo.systemUptime
        let own = closedHere.came(active, wanted: active == requested && !unsettled, now: now)
        let expected = closedHere.expected(active, app: app(of: active), now: now)
        guard client.connected, active != .none else { return }
        if withheld {
            // The lock screen, or its placeholder: in the Desktop's window, without taking the front from
            // another app, and the windows open here behind it.
            forgetPick()
            input.dropHeld()
            guard isDesktop(active) else { return }   // the lock's own switch is still to come
            if open[active] == nil {
                if !open.isEmpty { lockDesktop = active }
                open(active, focus: NSApp.isActive)
            }
            attach(to: active)
            requestSideStreams()
            return
        }
        // A focus the host dropped while it switched: asked for again, once its list has come.
        if let wanted = requested, wanted != active, (NSApp.keyWindow as? StreamWindow)?.source == wanted, open[wanted] != nil {
            pick(wanted)
            input.renewHeld()
            return
        }
        // Closed here while the other Mac was still on its way to it: it stays closed, and what is in use here streams.
        // Or another device chose it (nothing done here asked for it): none opens here, closed before or never open, and the
        // stream is that device's until a window here is chosen (a click in it, `onBackgroundPress`); what is typed here
        // meanwhile goes nowhere, never into that window.
        let locked = client.lockWhy != nil && isDesktop(active)
        if open[active] == nil, !closedHere.opens(active, locked: client.lockWhy != nil) || !(own || expected || locked) {
            windowLog(own ? "\(active) was closed here: not opened again" : "\(active) is another device's: not opened here")
            forgetPick()
            input.dropHeld()
            guard own else {
                input.letGo()
                input.removeFromSuperview()
                showing = nil
                return
            }
            if let showing, open[showing] != nil { pick(showing) } else { streamNothing() }
            return
        }
        // What waited goes only into the window it was made for.
        if let wanted = requested, wanted != active { input.dropHeld() } else { input.flushHeld() }
        forgetPick()
        OpenTiming.mark("main thread: host streams \(active); attach (viewport at the window's size)")
        if open[active] == nil { open(active) }
        attach(to: active)
        requestSideStreams()
        openBarApp()
    }

    /// A gesture for the other Mac, from a menu or a swipe. Over an app's window the client asks for the Desktop first, where
    /// what the gesture opens shows: its window opens here for it.
    func sendGesture(_ gesture: TrackpadGestures.Gesture, fingers: Int) {
        guard client.sendGesture(gesture, fingers: fingers), !isDesktop(client.active) else { return }
        closedHere.opened(.desktop)
        closedHere.desktopAsked(now: ProcessInfo.processInfo.systemUptime)
    }

    /// The app a window of the other Mac's is of.
    private func app(of source: StreamSource) -> String? {
        guard case .window(let id) = source else { return nil }
        return client.windows.first { $0.id == id }?.bundleID ?? appOf[id]
    }

    /// A window the host no longer lists has closed there (a moment's absence is the host's to wait
    /// out: it lists a window again within a poll): its window here closes too.
    /// A locked Mac's list says nothing of its windows.
    private func windowsChanged(_ list: [WindowInfo]) {
        if withheld {
            if dockLaunches.contains(DockProxies.desktopApp) { launchFromDock(DockProxies.desktopApp) }
            return
        }
        let ids = Set(list.map(\.id))
        // New windows of an app open here open by themselves: in front when the app is the one in use.
        // Not while apps open on the Virtual Desktop: theirs show in its window.
        if let seen = known, client.connected, !appsOpenOnDesktop {
            let openApps = Set(open.keys.compactMap { source -> String? in
                guard case .window(let id) = source else { return nil }
                return client.windows.first { $0.id == id }?.bundleID ?? appOf[id]
            })
            let focusedApp: String? = {
                guard case .window(let id)? = (NSApp.keyWindow as? StreamWindow)?.source else { return nil }
                return appOf[id]
            }()
            // Not an app's untitled strips (a browser's full-screen bar, 115 points tall across the display).
            for w in list where !seen.contains(w.id) && openApps.contains(w.bundleID) && w.width >= 80 && w.height >= 150
                                && !w.title.isEmpty {
                open(.window(w.id), focus: w.bundleID == focusedApp)
            }
        }
        known = (known ?? []).union(ids)
        restore()
        for app in dockLaunches { launchFromDock(app) }
        for w in list { appOf[w.id] = w.bundleID }
        defer { syncDock() }
        for (source, window) in open {
            guard case .window(let id) = source else { continue }
            if DesktopWindow.display(of: id) != nil {
                // A Desktop window: closes once its display is gone from the other Mac.
                if display(of: source) == nil, !client.hostDisplays.isEmpty { window.close() } else { setTitle(window, title(source)) }
                continue
            }
            if ids.contains(id) {
                setTitle(window, title(source))
            } else if !unlockSettling {
                if source == showing, let app = appOf[id] { closedHere.gone(app: app, now: ProcessInfo.processInfo.systemUptime) }
                window.close()
            }
        }
    }

    private func thumbnailsChanged(_ thumbs: [UInt32: NSImage]) {
        for (source, window) in open where source != showing {
            if case .window(let id) = source, let image = thumbs[id], window.placeholder.image !== image { window.placeholder.image = image }
        }
    }

    /// A window's title, set only when it changed: every list from the other Mac sets them all.
    private func setTitle(_ window: NSWindow, _ title: String) {
        if window.title != title { window.title = title }
    }

    /// The stream view goes into `source`'s window, with the window's own viewport: a window
    /// streams 1:1 (the Mac window is sized to this one), the Desktop as it is.
    /// A press on a window in the background, waiting for the other Mac to stream it.
    private var heldPress: (source: StreamSource, at: NSPoint, when: Date)?

    private func attach(to source: StreamSource) {
        guard let window = open[source] else { return }
        defer {
            // The press that brought it forward, still held: it goes on there now (a drag out of a
            // window in the background starts with one press).
            if let held = heldPress, held.source == source {
                heldPress = nil
                if Date().timeIntervalSince(held.when) < 2, NSEvent.pressedMouseButtons & 1 != 0 {
                    windowLog("buttons: the press on \(source) in the background goes on there")
                    input.beginHeldPress(at: held.at)
                }
            }
        }
        showing = source
        applyScale(window)
        input.appWindow = Self.isAppWindow(source, display: display(of: source))
        if input.superview !== window.container {
            input.removeFromSuperview()
            input.frame = window.container.bounds
            input.autoresizingMask = [.width, .height]
            window.container.addSubview(input)
            if let toast = linkToast, toast.superview === window.container {   // the toast stays over the picture
                window.container.addSubview(toast, positioned: .above, relativeTo: nil)
            }
        }
        if window.isKeyWindow { window.makeFirstResponder(input) }
        input.sendViewportNow()
    }

    // MARK: NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? StreamWindow else { return }
        windowLog("key: \(window.source)")
        // Recent: the window's app, or the Desktop (one display's, or the one), used from here now.
        if window.source == .desktop || display(of: window.source) != nil {
            LauncherMemory.shared.used(LauncherModel.recentKey(window.source))
        } else if case .window(let id) = window.source, let app = appOf[id] {
            LauncherMemory.shared.used(app)
        }
        syncDock()   // the Dock menu's ✓ follows the front window
        updateLinkToast()   // a warning that came while no session window was open toasts here now
        focused(window)
    }

    #if DEBUG
    /// -SillFlipTest: what the window becoming key does, without the app being in front (a test
    /// started over ssh cannot take the front from the person using the Mac).
    func flipTest(to source: StreamSource) {
        guard let window = open[source] else { return }
        windowLog("flip test: \(source)")
        window.orderFront(nil)
        focused(window)
    }
    #endif

    private func focused(_ window: StreamWindow) {
        window.container.endBackgroundScroll()
        let streams = local(client.active) == window.source
        // Locked, only the Desktop streams: the stream view stays there, so nothing typed on another window
        // reaches the lock screen.
        if withheld, !streams, !window.isDesktop { return }
        // Also when it streams but another window was asked for since: the host is on its way there.
        if !streams || (requested != nil && requested != window.source) {
            window.placeholder.image = thumbnail(window.source) ?? window.placeholder.image
            pick(window.source)
        } else {
            attach(to: window.source)
        }
    }

    /// Asks the host for `source`: the stream view goes into its window (for the pointer's geometry),
    /// a viewport with no scale goes first (the host fits the window it picks to the last viewport,
    /// which was another window's), and the window's own size once the host has switched (`attach`).
    /// An app's window, which the other Mac stages on a display of its own (ViewportCap); not the Desktop or a display's.
    private static func isAppWindow(_ source: StreamSource, display: Any?) -> Bool {
        if case .window = source, display == nil { return true }
        return false
    }

    private func pick(_ source: StreamSource) {
        windowLog("pick \(source) (window: \(open[source] != nil), active \(client.active))")
        guard let window = open[source] else { return }
        if let other = requested, other != source {
            input.dropHeld()   // made for that window
            unsettled = local(client.active) == source
        } else if local(client.active) != source {
            unsettled = false
        }
        requested = source
        picks += 1
        showing = source
        if input.superview !== window.container {
            input.removeFromSuperview()
            input.frame = window.container.bounds
            input.autoresizingMask = [.width, .height]
            window.container.addSubview(input)
            if let toast = linkToast, toast.superview === window.container {   // the toast stays over the picture
                window.container.addSubview(toast, positioned: .above, relativeTo: nil)
            }
        }
        if window.isKeyWindow { window.makeFirstResponder(input) }
        applyScale(window)
        input.textScale = nil
        // The Virtual Desktop picked while an app's window streams: that window is still the one the host fits to a viewport,
        // so this one is held as an app window's, and `attach` sends the Virtual Desktop's own size.
        let overApp = input.desktopScale != nil && client.active != .none && client.active != .desktop
        input.appWindow = overApp || Self.isAppWindow(source, display: display(of: source))
        OpenTiming.picked(source, "(window \(Int(window.frame.width))×\(Int(window.frame.height)))", feed: window.side.feed)
        input.sendViewportNow()
        ask(source)
        watchPick(source, tries: 0, of: picks)
    }

    /// A window list from the host while a pick is out. The host drops a pick that comes while it
    /// switches to something else (handlePick: only a restart queues one), and its list at the end of
    /// that switch names the other source. `active` may not change then (the same source restarted),
    /// so `activeChanged` never asks again, and the pick waited for `watchPick`'s 1.5 s (2026-11-19:
    /// 1.6 s to a window's picture against 0.4 s for the next). A list naming another source, a moment
    /// after the pick went (not one already on its way), asks again at once. A pick asked twice costs
    /// nothing: the host drops or queues the second as it does the first, and takes a pick of what it
    /// already streams as done.
    private func listCame(_ listed: StreamSource) {
        guard let wanted = requested, client.connected, open[wanted] != nil, local(listed) != wanted else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - askedAt > 0.15 else { return }
        windowLog("pick \(wanted): the host's list names \(listed); asking again")
        OpenTiming.mark("list names another source: asked again")
        ask(wanted)
    }

    /// The host asked for `source`: a Desktop window is the Desktop on its display.
    private func ask(_ source: StreamSource) {
        askedAt = ProcessInfo.processInfo.systemUptime
        closedHere.ask(source, now: askedAt)
        wakeDisplay()
        if let d = display(of: source) {
            if client.desktopDisplay != d.id { client.pickDisplay(d.id) }
            client.select(.desktop)
        } else {
            client.select(source)
        }
    }

    /// A pick made here is a person's (a window or the Desktop chosen), but the host never counts a pick
    /// as someone using the Mac (DisplayWake: devices pick by themselves), so a Mac whose display slept
    /// starts nothing and the pick is not taken. Input does count, from any device and any host since the
    /// first public build: one pointer move, sent only while nothing streams, makes the host declare user
    /// activity (as a key press at the Mac does) and the display comes on; the host then drops the move,
    /// having nowhere to put it, so nothing moves or is clicked. Each ask sends it, the retries too (the
    /// host declares at most once every 5 s); the next ask finds the display on and the stream starts.
    private func wakeDisplay() {
        guard client.connected, client.active == .none else { return }
        OpenTiming.mark("nothing streams: a pointer move to wake the Mac's display")
        client.sendInput(.pointer(.move, x: 0.5, y: 0.5))
    }

    /// A pick the host has not taken (it was switching, or the message went with a connection that
    /// moved) never changes `active`, so nothing would end the hold and every key would wait and be
    /// dropped: asked again after 1.5 s, twice, then input goes to whatever streams. A window that streams
    /// still, 1.5 s after it was chosen again over another (`unsettled`), is where the host stayed.
    private func watchPick(_ source: StreamSource, tries: Int, of pick: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.picks == pick, self.requested == source, self.client.connected else { return }
            if self.local(self.client.active) == source {
                guard self.unsettled else { return }
                windowLog("pick \(source): the host stayed on it")
                self.input.flushHeld()
                self.forgetPick()
                self.attach(to: source)
                self.openBarApp()
                return
            }
            if tries < 2, self.open[source] != nil {
                windowLog("pick \(source) not taken after 1.5 s; asking again")
                OpenTiming.mark("not taken after 1.5 s: asked again")
                self.ask(source)
                self.watchPick(source, tries: tries + 1, of: pick)
            } else {
                windowLog("pick \(source) never taken; input goes on to \(self.client.active)")
                self.forgetPick()
                self.input.dropHeld()   // made for the window that never came: never typed into another
            }
        }
    }


    /// Nothing streams any more: the last window of the other Mac's closed here. The other Mac drops a request that comes
    /// while it switches (handlePick), so one it still has not taken is made again, or it goes on capturing a closed window.
    private func streamNothing(tries: Int = 0) {
        guard client.connected else { return }
        barApp = nil
        forgetPick()
        closedHere.ask(.none, now: ProcessInfo.processInfo.systemUptime)
        client.select(.none)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, tries < 3, self.client.connected, self.showing == nil, self.requested == nil,
                  self.closedHere.nothingIsOut,   // it has streamed nothing since: what it streams now is another device's
                  self.client.active != .none, self.open[self.local(self.client.active)] == nil,
                  !self.closedHere.opens(self.local(self.client.active), locked: self.client.lockWhy != nil) else { return }
            windowLog("still streams \(self.client.active) after its window closed: asking again for nothing")
            self.streamNothing(tries: tries + 1)
        }
    }

    func windowDidMiniaturize(_ notification: Notification) { syncDock() }
    func windowDidDeminiaturize(_ notification: Notification) { syncDock() }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? StreamWindow else { return }
        open[window.source] = nil
        closedHere.closed(window.source, listed: withheld || stillThere(window.source))   // a locked Mac lists no window
        if withheld || unlockSettling { closedHere.closedWhileLocked(window.source) }
        // Asked for and not here yet: what waited for it goes nowhere. The pick itself is not forgotten: the other Mac may
        // still switch there, so the window focused next, streaming already or not, picks and holds its input (`focused`).
        if requested == window.source { input.dropHeld() }
        router.register(window.source, nil)
        if case .window(let id) = window.source { sideFeeds.set(id, nil) }
        if lockDesktop == window.source { lockDesktop = nil }
        defer { requestSideStreams(); syncDock(); keep() }
        guard showing == window.source else { return }
        input.letGo()
        input.dropHeld()
        input.removeFromSuperview()
        showing = nil
        // The next window of the other Mac's takes the stream, or nothing streams.
        if let next = NSApp.orderedWindows.compactMap({ $0 as? StreamWindow }).first(where: { $0 !== window && !$0.isMiniaturized && open[$0.source] === $0 }) {
            next.makeKeyAndOrderFront(nil)
        } else {
            streamNothing()
        }
    }

    /// Whether the other Mac still has `source`: a window its list names, a display it has, its Desktop.
    private func stillThere(_ source: StreamSource) -> Bool {
        guard case .window(let id) = source else { return source == .desktop }
        return DesktopWindow.display(of: id) != nil ? display(of: source) != nil : client.windows.contains { $0.id == id }
    }

    /// Moved to another of this Mac's displays: its rate (120 Hz or 60) and, full screen, its size
    /// are that display's, so the host's desk display for the window follows (a new viewport: the
    /// host makes the desk display again when it must grow, at the new rate).
    func windowDidChangeScreen(_ notification: Notification) {
        guard let window = notification.object as? StreamWindow, window.source == showing else { return }
        input.sendViewport(after: 0.1)
    }

    func windowDidResize(_ notification: Notification) {
        (notification.object as? StreamWindow)?.toolbarController?.fitApps()
        guard let window = notification.object as? StreamWindow, window.source == showing else { return }
        input.sendViewport(after: 0.25)
    }

    // MARK: Helpers

    private func initialSize(_ source: StreamSource) -> NSSize {
        let room = (NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900))
        var size: NSSize
        switch source {
        case .window(let id) where DesktopWindow.display(of: id) != nil:
            let d = display(of: source)
            size = NSSize(width: CGFloat(d?.width ?? 1440), height: CGFloat(d?.height ?? 900))
        case .window(let id):
            let w = client.windows.first { $0.id == id }
            size = NSSize(width: CGFloat(w?.width ?? 1000), height: CGFloat(w?.height ?? 700))
            // At its app's size (StreamScale), so the window there keeps the size it has: opened at that size here, one at
            // 75% would grow there by a third at every opening.
            if let app = w?.bundleID ?? appOf[id] {
                let scale = CGFloat(StreamScale.scale(mac: client.macName, app: app))
                size = NSSize(width: size.width * scale, height: size.height * scale)
            }
        default:
            // The Desktop: the frame's shape when known, else 16:10.
            let video = client.videoSize
            size = video.width > 0 && client.active == .desktop
                ? NSSize(width: 1280, height: 1280 * video.height / video.width)
                : NSSize(width: 1280, height: 800)
        }
        let fit = min(1, (room.width - 40) / size.width, (room.height - 80) / size.height)
        return NSSize(width: (size.width * fit).rounded(), height: (size.height * fit).rounded())
    }

    func title(_ source: StreamSource) -> String {
        if let d = display(of: source) { return "\(client.macName) — \(d.name)" }
        switch source {
        case .window(let id):
            guard let w = client.windows.first(where: { $0.id == id }) else { return client.macName }
            return w.title.isEmpty ? w.appName : "\(w.appName) — \(w.title)"
        case .desktop: return "\(client.macName) — Desktop"
        case .none: return client.macName
        }
    }

    private func thumbnail(_ source: StreamSource) -> NSImage? {
        if case .window(let id) = source { return client.thumbnails[id] }
        return nil
    }
}

/// The other Mac's windows by ID, each with its side stream's decoder, for the network queue.
final class FeedBox: @unchecked Sendable {
    private let lock = NSLock()
    private var map: [UInt32: HEVCSampleFeed] = [:]
    func get(_ id: UInt32) -> HEVCSampleFeed? { lock.lock(); defer { lock.unlock() }; return map[id] }
    func set(_ id: UInt32, _ feed: HEVCSampleFeed?) { lock.lock(); map[id] = feed; lock.unlock() }
    func removeAll() { lock.lock(); map.removeAll(); lock.unlock() }
}

/// A window's own picture while it is not the main stream: its side stream, decoded by its own layer.
final class SideView: NSView {
    private let displayLayer = AVSampleBufferDisplayLayer()
    private(set) lazy var feed = HEVCSampleFeed(layer: displayLayer)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.addSublayer(displayLayer)
        _ = feed
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }
}

/// A stream window's content: takes files dropped on the picture (the focused window's own view
/// takes them first), as the point they were let go at, a fraction of the picture from its top left.
final class DropContainer: NSView {
    var onDrop: ((NSDraggingInfo, CGPoint) -> Bool)?
    /// What a drop would do at that point (a fraction of the picture from its top left).
    var over: ((NSDraggingInfo, CGPoint) -> NSDragOperation)?
    var exited: ((NSDraggingInfo) -> Void)?
    /// A press on the picture of a window in the background (the stream view is elsewhere): the
    /// window comes forward, and the press goes on once the other Mac streams it.
    var onBackgroundPress: ((NSEvent) -> Void)?
    /// Input over the picture of a window in the background that does not bring it forward, as on a
    /// Mac: a scroll, and the pointer moving over it (a fraction of the picture from its top left).
    var onBackgroundInput: ((InputEvent) -> Void)?
    private var scrollState = ScrollState()
    /// The stream view, while it is in this window (`StreamInputView`).
    private var input: StreamInputView? { subviews.lazy.compactMap { $0 as? StreamInputView }.first }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if input != nil { return super.hitTest(point) }
        return frame.contains(point) ? self : nil   // the picture and placeholder take no presses of their own
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if let input { input.mouseDown(with: event) } else { onBackgroundPress?(event) }
    }
    // The press began here: its drag and its up go to the stream view once it has come (it ignores
    // them until the held press is begun, `beginHeldPress`).
    override func mouseDragged(with event: NSEvent) { input?.mouseDragged(with: event) }
    override func mouseUp(with event: NSEvent) { input?.mouseUp(with: event) }

    /// A scroll begun while this window was in the background ends there (the window came forward).
    func endBackgroundScroll() {
        for e in scrollState.finish() { onBackgroundInput?(e) }
    }

    override func scrollWheel(with event: NSEvent) {
        if let input {
            endBackgroundScroll()
            input.scrollWheel(with: event)
            return
        }
        guard let p = pictureFraction(event) else { return }
        for e in scrollState.events(for: event, at: p, picture: bounds.size) { onBackgroundInput?(e) }
    }
    override func mouseMoved(with event: NSEvent) {
        guard input == nil, let p = pictureFraction(event) else { return }   // the stream view tracks its own
        onBackgroundInput?(.pointer(.move, x: Double(p.x), y: Double(p.y)))
    }
    /// The picture fills the window, the other Mac's window at 1:1.
    private func pictureFraction(_ event: NSEvent) -> CGPoint? {
        let at = convert(event.locationInWindow, from: nil)
        guard bounds.width > 0, bounds.height > 0, bounds.contains(at) else { return nil }
        return CGPoint(x: at.x / bounds.width, y: isFlipped ? at.y / bounds.height : 1 - at.y / bounds.height)
    }
    // Moves while the window is in the background too.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { at(sender).flatMap { over?(sender, $0) } ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { at(sender).flatMap { over?(sender, $0) } ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { if let sender { exited?(sender) } }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let p = at(sender) else { return false }
        return onDrop?(sender, p) ?? false
    }
    private func at(_ sender: NSDraggingInfo) -> CGPoint? {
        let p = convert(sender.draggingLocation, from: nil)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        return CGPoint(x: min(max(p.x / bounds.width, 0), 1), y: min(max(1 - p.y / bounds.height, 0), 1))
    }
}

/// One of the other Mac's windows: its picture at 1:1, filling a window with no frame of its own.
final class StreamWindow: NSWindow {
    let source: StreamSource
    /// This window's ⌘ keys (Capture shortcuts), its toolbar's button: from the launcher's switch at first.
    var capturesShortcuts = SystemKeyTap.shared.enabled
    /// Its toolbar, kept as long as the window.
    var toolbarController: WindowToolbar?
    /// One of the other Mac's Desktops (a display's), sized by DesktopSizing; an app's window is not.
    var isDesktop = false
    /// A Desktop showing the other Mac's Virtual Desktop, which takes this window's size (StreamWindows sets it).
    var onVirtualDesktop = false
    /// The Desktop's frame in pixels, the last its stream carried while this window showed it (zero
    /// before), so its shape is kept while another window streams.
    var desktopFrame: CGSize = .zero
    /// Actual Size and Fit to Screen (StreamWindows.size).
    var sizer: ((DesktopSizing.Command) -> Void)?
    let container = DropContainer()
    let placeholder = NSImageView()
    let side = SideView()

    init(source: StreamSource, size: NSSize) {
        self.source = source
        // This Mac's title bar, a compact toolbar (WindowToolbar: its traffic lights, the title and the
        // window's buttons), and the picture under it; the other Mac's title bar and buttons, with that
        // Mac's own window menu, are in the picture.
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable],
                   backing: .buffered, defer: false)
        collectionBehavior.insert(.fullScreenPrimary)
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        backgroundColor = .black
        // The bar at its top is black in light and dark (David, 2026-12-24): the title bar draws nothing of its own over the
        // window's black, and its title and buttons are the dark appearance's.
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        appearance = NSAppearance(named: .darkAqua)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        placeholder.imageScaling = .scaleProportionallyUpOrDown
        placeholder.frame = container.bounds
        placeholder.autoresizingMask = [.width, .height]
        // An NSImageView registers for file and image drags itself and, not editable, refuses them;
        // as the deepest view under the pointer it took every drop meant for the container.
        placeholder.unregisterDraggedTypes()
        container.addSubview(placeholder)
        side.frame = container.bounds
        side.autoresizingMask = [.width, .height]
        container.addSubview(side)
        contentView = container
    }

    // The app menu's and the toolbar's Actual Size and Fit to Screen, through the responder chain to
    // the key window.
    @objc func actualSize(_ sender: Any?) { sizer?(.actual) }
    @objc func fitToScreen(_ sender: Any?) { sizer?(.fit) }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(actualSize(_:)) || item.action == #selector(fitToScreen(_:)) {
            return isDesktop && !onVirtualDesktop && !styleMask.contains(.fullScreen)
        }
        return super.validateMenuItem(item)
    }
}
