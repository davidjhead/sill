import Foundation

var checks = 0, failures = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL (line \(line)): \(what())") }
}

// The Virtual Desktop: the window ÷ the scale.
func panel(_ w: Double, _ h: Double, _ s: Double) -> (Double, Double) { StreamScale.desktopPanel(width: w, height: h, scale: s) }
check(panel(1440, 900, 1) == (1440, 900), "1440×900 at 100%: as the window is, got \(panel(1440, 900, 1))")
check(panel(1440, 900, 0.75) == (1920, 1200), "at 75%: a third more room, got \(panel(1440, 900, 0.75))")
check(panel(1500, 1000, 1.25) == (1200, 800), "1500×1000 at 125%: less room, got \(panel(1500, 1000, 1.25))")
check(panel(1440, 900, 1.5) == (1280, 800), "at 150%: no side under 800, got \(panel(1440, 900, 1.5))")
check(panel(1440, 900, 0.5) == (2048, 1280), "at 50%: no side over 2048, got \(panel(1440, 900, 0.5))")
check(panel(0, 900, 1) == (0, 900), "no area: as it is")

for (w, h) in [(700.0, 500.0), (900, 1400), (1280, 800), (1512, 890), (2034, 1759), (2560, 1400), (3840, 2100)] {
    for s in StreamScale.choices {
        let p = panel(w, h, s)
        check(max(p.0, p.1) <= StreamScale.desktopLongest, "\(w)×\(h) at \(s): at most 2048, got \(p)")
        check(min(p.0, p.1) >= StreamScale.desktopShortest - 1, "\(w)×\(h) at \(s): at least 800, got \(p)")
        check(abs(p.0 / p.1 - w / h) < 0.01, "\(w)×\(h) at \(s): the window's shape, got \(p)")
        check(ViewportBounds.refusal(Viewport(width: p.0, height: p.1, scale: nil)) == nil, "\(w)×\(h) at \(s): a viewport a host takes")
        let held = StreamScale.desktopScale(width: w, height: h, scale: s)
        check(abs(w / p.0 - held) < 0.01, "\(w)×\(h) at \(s): the scale said is the one it has, \(held) against \(w / p.0)")
    }
}
check(panel(4000, 500, 1).0 == 2048, "a strip 8 : 1: the longest side rules, got \(panel(4000, 500, 1))")

// Which sizes a 1440 × 900 window can have: 50% and 125% up are past its bounds.
let offered = StreamScale.choices.filter { StreamScale.reached($0, held: StreamScale.desktopScale(width: 1440, height: 900, scale: $0)) }
check(offered == [0.75, 1], "1440×900 offers 75% and 100%, got \(offered)")

// The words.
check(StreamScale.choices.map(StreamScale.title) == ["50% (more space)", "75%", "100%", "125%", "150% (larger text)"], "\(StreamScale.choices.map(StreamScale.title))")

// Kept for each Mac and app.
let suite = "stream-scale-check-\(ProcessInfo.processInfo.processIdentifier)"
let d = UserDefaults(suiteName: suite)!
defer { d.removePersistentDomain(forName: suite) }
func kept(_ mac: String, _ app: String) -> Double { StreamScale.scale(mac: mac, app: app, in: d) }
check(kept("A", "x") == 1, "none chosen: 100%")
StreamScale.set(1.25, mac: "A", app: "x", in: d)
StreamScale.set(0.75, mac: "A", app: StreamScale.desktopApp, in: d)
check(kept("A", "x") == 1.25 && kept("A", StreamScale.desktopApp) == 0.75, "each its own")
check(kept("B", "x") == 1 && kept("A", "y") == 1, "no other Mac's or app's")
StreamScale.set(1, mac: "A", app: "x", in: d)
check(kept("A", "x") == 1 && kept("A", StreamScale.desktopApp) == 0.75, "back to 100%, the other kept")
check((d.dictionary(forKey: StreamScale.key) ?? [:]).count == 1, "100% is not stored")
d.set(["A\nx": 7.0], forKey: StreamScale.key)
check(kept("A", "x") == 1, "a size not offered reads as 100%")

print("stream-scale: \(checks) checks, \(failures) failed")
d.removePersistentDomain(forName: suite)
exit(failures == 0 ? 0 : 1)
