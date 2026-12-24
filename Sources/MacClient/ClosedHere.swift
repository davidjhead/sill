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
/// Pure (StreamProtocol); checked by Tests/checks/closed-here.
struct ClosedHere {
    private var sources: Set<StreamSource> = []

    /// Closed here while the other Mac still has it (`listed`): one that closed there is only gone.
    mutating func closed(_ source: StreamSource, listed: Bool) {
        if listed { sources.insert(source) } else { sources.remove(source) }
    }

    /// Chosen again here.
    mutating func opened(_ source: StreamSource) { sources.remove(source) }

    /// An app launched from here: whichever of its windows the other Mac shows for it may open.
    mutating func launched(windows: [UInt32]) { for id in windows { sources.remove(.window(id)) } }

    mutating func forgetAll() { sources.removeAll() }

    /// Whether a stream of `source`, with no window here, opens one. A locked Mac's lock screen always does.
    func opens(_ source: StreamSource, locked: Bool) -> Bool {
        if locked, case .desktop = source { return true }
        return !sources.contains(source)
    }
}
