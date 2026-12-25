import Foundation
import StreamProtocol

/// Input made in a stream window while the other Mac still switches to it: it waits here, for that window
/// alone, and goes once the window streams (`flush`) or not at all (`drop`), never into another window.
///
/// A release never waits without its press: the up of a key or a button, or the end of a scroll or a pinch,
/// whose beginning went out before the switch goes out at once, so dropping what waits can leave nothing
/// down on the other Mac. Pure (Tests/checks/held-input).
struct HeldInput {
    /// The longest input waits, seconds: older than this it is dropped rather than typed late.
    static let longest = 2.0
    /// The most events that wait; the releases of presses among them come on top.
    static let most = 500

    private(set) var events: [InputEvent] = []
    private var since: Double?

    /// `event`, made at `now`: returned to be sent now, or nil when it waits (or there is no room for it).
    mutating func take(_ event: InputEvent, holding: Bool, now: Double) -> InputEvent? {
        guard holding else { return event }
        if let since, now - since > Self.longest { drop() }
        let release = Self.span(event).map { !$0.begins } ?? false
        if release, !pressWaits(for: event) { return event }
        if since == nil { since = now }
        // Moves collapse to the latest.
        if case .pointer(.move, _, _) = event, case .pointer(.move, _, _)? = events.last { events.removeLast() }
        if release || events.count < Self.most { events.append(event) }
        return nil
    }

    /// The window streams: what waited, in order.
    mutating func flush() -> [InputEvent] {
        defer { drop() }
        return events
    }

    /// The window will not stream, or another was chosen: nothing of it is sent.
    mutating func drop() {
        events.removeAll()
        since = nil
    }

    /// The other Mac was asked for the same window again: what waits has its whole time again.
    mutating func renew(now: Double) {
        if since != nil { since = now }
    }

    private func pressWaits(for release: InputEvent) -> Bool {
        guard let what = Self.span(release)?.what else { return false }
        return events.last { Self.span($0)?.what == what }.flatMap(Self.span)?.begins == true
    }

    private enum What: Equatable { case key(UInt16), left, right, middle, scroll, momentum, magnify, rotate }

    /// What `event` begins or ends; nil for one that does neither.
    private static func span(_ event: InputEvent) -> (what: What, begins: Bool)? {
        switch event {
        case .key(let usage, let down, _): return (.key(usage), down)
        case .pointer(let action, _, _):
            switch action {
            case .move: return nil
            case .leftDown: return (.left, true)
            case .leftUp: return (.left, false)
            case .rightDown: return (.right, true)
            case .rightUp: return (.right, false)
            case .middleDown: return (.middle, true)
            case .middleUp: return (.middle, false)
            }
        case .scrollGesture(let phase, _, _):
            switch phase {
            case .began: return (.scroll, true)
            case .ended: return (.scroll, false)
            case .momentumBegan: return (.momentum, true)
            case .momentumEnded: return (.momentum, false)
            }
        case .magnify(let phase, _, _, _): return phase == .changed ? nil : (.magnify, phase == .began)
        case .rotate(let phase, _, _, _): return phase == .changed ? nil : (.rotate, phase == .began)
        case .scroll, .text: return nil
        }
    }
}
