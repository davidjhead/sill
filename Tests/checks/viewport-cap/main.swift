import Foundation

var checks = 0, failures = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL (line \(line)): \(what())") }
}

/// The host's display for a staged window (VirtualDisplaySize.envelope): a square of the panel's longer side ÷ 0.5.
func envelope(_ v: Viewport) -> Double { max(v.width, v.height) / 0.5 }
/// The window's size there (VirtualStage.windowSize): the panel ÷ the scale.
func window(_ v: Viewport) -> (Double, Double) { (v.width / (v.scale ?? 1), v.height / (v.scale ?? 1)) }

// The Desktop: as it is, however large.
let desk = ViewportCap.viewport(width: 2560, height: 1440, scale: nil, fps: 120)
check(desk.width == 2560 && desk.height == 1440 && desk.scale == nil && desk.fps == 120, "the Desktop's viewport as it is: \(desk)")

// A window that fits: as it is.
let small = ViewportCap.viewport(width: 1482, height: 1344, scale: 1, fps: 60)
check(small.width == 1482 && small.height == 1344 && small.scale == 1, "a window that fits: as it is: \(small)")
let edge = ViewportCap.viewport(width: 1980, height: 1200, scale: 1, fps: 60)
check(edge.width == 1980 && edge.scale == 1, "a window of exactly the longest side: as it is")

// A large window: its size on the other Mac kept, its display held.
for (w, h) in [(2100.0, 1300.0), (2560.0, 1400.0), (1400.0, 2400.0), (5120.0, 2800.0), (3000.0, 3000.0)] {
    let v = ViewportCap.viewport(width: w, height: h, scale: 1, fps: 120)
    let (ww, wh) = window(v)
    check(abs(ww - w) <= 1.5 && abs(wh - h) <= 1.5, "\(w)×\(h): the window stays \(w)×\(h) there, got \(ww)×\(wh)")
    check(envelope(v) <= ViewportCap.longest / 0.5 + 1, "\(w)×\(h): the display at most \(ViewportCap.longest / 0.5), got \(envelope(v))")
    check(envelope(v) < 4096, "\(w)×\(h): never the 4096-point square that failed")
    check(ViewportBounds.refusal(v) == nil, "\(w)×\(h): a viewport a host takes: \(ViewportBounds.refusal(v) ?? "")")
    check(abs(v.width / v.height - w / h) < 0.01, "\(w)×\(h): the panel keeps its shape")
    check(v.fps == 120, "\(w)×\(h): the rate as it was")
}

// The scale never under a host's least (0.25): a panel too long to hold keeps that scale.
let huge = ViewportCap.viewport(width: 12000, height: 2000, scale: 1, fps: 60)
check(huge.scale == 0.25 && ViewportBounds.refusal(huge) == nil, "a panel past 4 × the longest: scale 0.25, still taken: \(huge)")

// A text scale other than 1 is shrunk by the same factor.
let half = ViewportCap.viewport(width: 2970, height: 1000, scale: 0.5, fps: 60)
let (hw, _) = window(half)
check(abs(hw - 5940) <= 3 && max(half.width, half.height) <= ViewportCap.longest, "a scale of 0.5: the window as before (\(hw)), the panel held")

print("viewport-cap: \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
