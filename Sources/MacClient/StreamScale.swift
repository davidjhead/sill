import Foundation

/// The size things are drawn at in a stream window (David, 2026-12-23, "Scale both apps and Desktop"): the other Mac lays
/// its app window, or its Virtual Desktop, out for this window's points ÷ the scale. 1.25 makes it a fifth smaller there,
/// so its text shows a quarter larger here; 0.75 gives it a third more room, everything smaller. The window here never
/// changes size for it. Kept for each Mac and app (one for its Virtual Desktop), on this Mac.
///
/// An app window's goes out as its viewport's text scale (kind 9, `Viewport.scale`: every host since the first public
/// build takes it). The Virtual Desktop has no scale on the wire: the host sizes it to the viewport's panel, so its panel
/// is sent already divided (`desktopPanel`). A real screen's Desktop is never scaled: a host cannot change its resolution.
///
/// Pure (Foundation) but for the setting; checked by Tests/checks/stream-scale.
enum StreamScale {
    /// The sizes offered, as the iPhone's Aa has them.
    static let choices: [Double] = [0.5, 0.75, 1, 1.25, 1.5]

    /// "75%", and what the ends mean: "50% (more space)", "150% (larger text)".
    static func title(_ scale: Double) -> String {
        let percent = "\(Int((scale * 100).rounded()))%"
        if scale == choices.first { return percent + " (more space)" }
        if scale == choices.last { return percent + " (larger text)" }
        return percent
    }

    // MARK: The Virtual Desktop's size

    /// Its longest side asked, in points: 4096 pixels at 2×, the backing a host makes it with (VirtualDesktopSize.backingCap),
    /// so it follows this window in place; and within what David's virtual machine could make (a display 2220 points a side
    /// came up, 3840 and 4096 did not: ViewportCap).
    static let desktopLongest: Double = 2048
    /// Its shortest side: a host makes none shorter (VirtualDesktopSize.minSide; macOS keeps smaller ones at 1×).
    static let desktopShortest: Double = 800

    /// The Virtual Desktop's size in points for a picture area `width` × `height` at `scale`: the area ÷ the scale, both sides
    /// grown by one factor to `desktopShortest`, then shrunk by one to `desktopLongest`, so it keeps this window's shape.
    static func desktopPanel(width: Double, height: Double, scale: Double) -> (width: Double, height: Double) {
        guard width > 0, height > 0, scale > 0 else { return (width, height) }
        var k = 1 / scale
        k = max(k, desktopShortest / min(width, height))
        k = min(k, desktopLongest / max(width, height))
        return ((width * k).rounded(), (height * k).rounded())
    }

    /// The Virtual Desktop's scale in a picture area this size once held as `desktopPanel` holds it.
    static func desktopScale(width: Double, height: Double, scale: Double) -> Double {
        guard width > 0, height > 0, scale > 0 else { return scale }
        return max(min(scale, min(width, height) / desktopShortest), max(width, height) / desktopLongest)
    }

    /// Whether `held` is the size asked for (`scale`), within a hundredth: a size it is not is greyed out.
    static func reached(_ scale: Double, held: Double) -> Bool { abs(scale - held) < 0.01 }

    // MARK: The setting

    static let key = "SillClient.streamScale"
    /// The Virtual Desktop's, in place of an app's bundle ID.
    static let desktopApp = "desktop"

    /// The size kept for `app` on `mac`; 1 when none was chosen, or for one not offered.
    static func scale(mac: String, app: String, in defaults: UserDefaults = .standard) -> Double {
        let kept = (defaults.dictionary(forKey: key) as? [String: Double])?[name(mac, app)] ?? 1
        return choices.contains(kept) ? kept : 1
    }

    static func set(_ scale: Double, mac: String, app: String, in defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        all[name(mac, app)] = scale == 1 ? nil : scale
        defaults.set(all, forKey: key)
    }

    private static func name(_ mac: String, _ app: String) -> String { mac + "\n" + app }
}

/// A window's size as its toolbar's menu shows it: the one chosen, and what its picture area can have of each.
struct StreamScaling {
    let chosen: Double
    let held: (Double) -> Double

    /// The size it has now.
    var now: Double { held(chosen) }
    /// Whether the window can have `scale` at the size it is; the chosen one always shows.
    func offers(_ scale: Double) -> Bool { StreamScale.reached(scale, held: held(scale)) }
}
