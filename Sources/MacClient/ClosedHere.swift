import StreamProtocol

/// The other Mac's windows (and its Desktop) closed here by the person, which must not open again by themselves (David,
/// 2026-12-25: "when i close the Chrome or Claude App windows, it just relaunches them automatically").
///
/// A window the other Mac streams opens here when it has none, so an app launched from here shows. But a window closed while
/// the other Mac was still on its way to it (closing one brings the next forward, which asks for that one's stream) streamed
/// a moment after its close, and opened again: closing windows one after another brought each back. The other Mac also
/// drops a request made while it switches, "stream nothing" too. So a source closed here is not opened by a stream, but by
/// a choice alone: opened from here, or its app launched from here.
///
/// The other Mac streams one source to every device, so a stream of a source closed here can also be another device's
/// choice (an iPhone, a second Sill Viewer), which this one must leave alone. `came` tells the two apart: what this Mac
/// asked for and has not seen stream yet is its own, and so is a window closed here during the other Mac's lock, which that
/// Mac brings back by itself at the unlock.
///
/// Pure (StreamProtocol); checked by Tests/checks/closed-here.
struct ClosedHere {
    /// An ask older than this, seconds, brings nothing any more.
    static let late = 10.0

    private var sources: Set<StreamSource> = []
    /// What was asked for here and has not streamed since, and when (uptime).
    private var asked: [StreamSource: Double] = [:]
    /// When "stream nothing" was first asked for with no answer yet.
    private var nothingAsked: Double?
    /// Closed here while the other Mac was locked, or just unlocked.
    private var returning: Set<StreamSource> = []
    /// An app launched from here whose first window the other Mac streams when it comes, and until when; the last one alone,
    /// as there (`pendingLaunch`).
    private var launch: (app: String, until: Double)?
    /// The app whose streamed window went from the other Mac's list: a native tab changed there, and its stream follows.
    private var replaced: (app: String, until: Double)?
    /// The Virtual Desktop turned on from here, or a gesture sent over an app's window: the Desktop comes, until when.
    private var desktopUntil = -Double.infinity

    /// Closed here while the other Mac still has it (`listed`): one that closed there is only gone.
    mutating func closed(_ source: StreamSource, listed: Bool) {
        if listed { sources.insert(source) } else { sources.remove(source) }
    }

    /// Chosen again here.
    mutating func opened(_ source: StreamSource) { sources.remove(source) }

    /// An app launched from here: whichever of its windows the other Mac shows for it may open.
    mutating func launched(windows: [UInt32]) { for id in windows { sources.remove(.window(id)) } }

    mutating func forgetAll() { self = ClosedHere() }

    /// Asked of the other Mac, `.none` too.
    mutating func ask(_ source: StreamSource, now: Double) {
        if source == .none { nothingAsked = nothingAsked ?? now } else { asked[source] = now }
    }

    /// Closed during the lock: the other Mac streams it again by itself once unlocked (`unlockOver` ends that).
    mutating func closedWhileLocked(_ source: StreamSource) { returning.insert(source) }
    mutating func unlockOver() { returning.removeAll() }

    /// The other Mac streams `source`; whether this Mac's own ask can have brought it. `wanted`: the last thing asked for
    /// here, which it is then the answer to, so nothing asked before can still come.
    mutating func came(_ source: StreamSource, wanted: Bool, now: Double) -> Bool {
        if source == .none {
            if let at = nothingAsked { asked = asked.filter { $0.value > at } }
            nothingAsked = nil
            return true
        }
        let own = asked[source].map { now - $0 <= Self.late } ?? false || returning.contains(source)
        if wanted { asked.removeAll(); nothingAsked = nil } else { asked[source] = nil }
        return own
    }

    mutating func launching(_ app: String, until: Double) { launch = (app, until) }
    /// The other Mac locked: it forgets the launch too.
    mutating func locked() { launch = nil }
    mutating func gone(app: String, now: Double) { replaced = (app, now + 5) }
    mutating func desktopAsked(now: Double) { desktopUntil = now + Self.late }

    /// Whether something done here, not a pick, has the other Mac stream `source` (`app`: a window's): an app launched, the
    /// Virtual Desktop turned on, a gesture sent, the streamed window's tab changed there. Once each. Any other stream with no
    /// window here is another device's, and opens none.
    mutating func expected(_ source: StreamSource, app: String?, now: Double) -> Bool {
        if case .desktop = source {
            defer { desktopUntil = -Double.infinity }
            return now <= desktopUntil
        }
        guard let app else { return false }
        if let l = launch, l.app == app { launch = nil; return now <= l.until }
        if let r = replaced, r.app == app { replaced = nil; return now <= r.until }
        return false
    }

    /// "Stream nothing" was asked for, and the other Mac has not said that it does.
    var nothingIsOut: Bool { nothingAsked != nil }

    /// Whether a stream of `source`, with no window here, opens one. A locked Mac's lock screen always does.
    func opens(_ source: StreamSource, locked: Bool) -> Bool {
        if locked, case .desktop = source { return true }
        return !sources.contains(source)
    }
}
