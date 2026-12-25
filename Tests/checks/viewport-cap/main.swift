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

func vp(_ w: Double, _ h: Double, _ scale: Double?, fps: Int? = 60, app: Bool = true) -> Viewport {
    ViewportCap.viewport(width: w, height: h, scale: scale, fps: fps, appWindow: app)
}

// A Desktop: as it is, however large, with a scale or without.
let desk = vp(2560, 1440, nil, fps: 120, app: false)
check(desk.width == 2560 && desk.height == 1440 && desk.scale == nil && desk.fps == 120, "a Desktop's viewport as it is: \(desk)")
let desk1 = vp(2560, 1440, 1, app: false)
check(desk1.width == 2560 && desk1.scale == 1, "a Desktop's viewport with a scale, as it is: \(desk1)")

// A window that fits: as it is.
let small = vp(1000, 900, 1)
check(small.width == 1000 && small.height == 900 && small.scale == 1, "a window that fits: as it is: \(small)")
let edge = vp(ViewportCap.longest, 700, 1)
check(edge.width == ViewportCap.longest && edge.scale == 1, "a window of exactly the longest side: as it is")
let smallPick = vp(1000, 900, nil)
check(smallPick.width == 1000 && smallPick.scale == nil, "a pick's viewport that fits: as it is")

// A large window: its size on the other Mac kept, its display held.
for (w, h) in [(1482.0, 1344.0), (2100.0, 1300.0), (1759.0, 2034.0), (1400.0, 2400.0), (3840.0, 2160.0), (3000.0, 3000.0)] {
    let v = vp(w, h, 1, fps: 120)
    let (ww, wh) = window(v)
    check(abs(ww - w) <= 1.5 && abs(wh - h) <= 1.5, "\(w)×\(h): the window stays \(w)×\(h) there, got \(ww)×\(wh)")
    check(envelope(v) <= ViewportCap.longest / 0.5 + 1, "\(w)×\(h): the display at most \(ViewportCap.longest / 0.5), got \(envelope(v))")
    check(envelope(v) < 2400, "\(w)×\(h): a display the virtual machine made, not one it failed at")
    check(ViewportBounds.refusal(v) == nil, "\(w)×\(h): a viewport a host takes: \(ViewportBounds.refusal(v) ?? "")")
    check(abs(v.width / v.height - w / h) < 0.01, "\(w)×\(h): the panel keeps its shape")
    check(v.fps == ViewportCap.appWindowFPS, "\(w)×\(h): the rate held to \(ViewportCap.appWindowFPS), got \(v.fps.map { "\($0)" } ?? "nil")")

    // The pick's viewport, no scale: the panel held all the same, still no scale.
    let p = vp(w, h, nil, fps: 120)
    check(p.scale == nil, "\(w)×\(h) picked: still no scale, got \(p.scale.map { "\($0)" } ?? "nil")")
    check(envelope(p) <= ViewportCap.longest / 0.5 + 1, "\(w)×\(h) picked: the display at most \(ViewportCap.longest / 0.5), got \(envelope(p))")
    check(abs(p.width / p.height - w / h) < 0.01 && ViewportBounds.refusal(p) == nil, "\(w)×\(h) picked: its shape kept, taken by a host")
}

// 60, not the 120 a ProMotion screen asks: the host makes the stage display at the stream's rate.
check(ViewportCap.appWindowFPS == 60 && vp(1000, 900, 1, fps: 120).fps == 60, "an app window asks at most 60 fps")

// The rate: an app window's held, whatever its size; a Desktop's as it is; a lower one and none kept.
check(vp(1000, 900, 1, fps: 120).fps == ViewportCap.appWindowFPS, "a window that fits: its rate held too")
check(vp(1000, 900, nil, fps: 120).fps == ViewportCap.appWindowFPS, "a pick's viewport: its rate held too")
check(vp(1000, 900, 1, fps: 30).fps == 30, "a lower rate kept")
check(vp(1000, 900, 1, fps: nil).fps == nil, "no rate stays none")
check(vp(1000, 900, nil, fps: 120, app: false).fps == 120, "a Desktop's rate as it is")

// The scale never under a host's least (0.25): a panel too long to hold keeps that scale.
let huge = vp(12000, 2000, 1)
check(huge.scale == 0.25 && ViewportBounds.refusal(huge) == nil, "a panel past 4 × the longest: scale 0.25, still taken: \(huge)")

// A text scale other than 1 (StreamScale) is shrunk by the same factor.
let larger = vp(2000, 1000, 1.25)
check(abs(window(larger).0 - 1600) <= 2 && envelope(larger) <= 2201, "125%: the window a fifth smaller there, got \(window(larger)), the panel held")
let room = vp(1200, 800, 0.75)
check(abs(window(room).0 - 1600) <= 2 && abs(window(room).1 - 1067) <= 2, "75%: a third more room, got \(window(room))")

// Under 100% the window there is larger than here: never past the display it is staged on.
for (w, h, s) in [(2000.0, 1000.0, 0.5), (1600, 1000, 0.5), (1100, 700, 0.5), (900, 2000, 0.75), (2100, 1300, 0.75)] {
    let v = vp(w, h, s), (ww, wh) = window(v)
    check(max(ww, wh) <= 2202, "\(w)×\(h) at \(s): fits a 2200-point display, got \(ww)×\(wh)")
    check(max(ww, wh) >= max(w, h), "\(w)×\(h) at \(s): never smaller than at 100%, got \(ww)×\(wh)")
    check(abs(ww / wh - w / h) < 0.01, "\(w)×\(h) at \(s): the window's shape, got \(ww)×\(wh)")
}
check(abs(window(vp(1100, 700, 0.5)).0 - 2200) <= 2, "1100 points at 50%: all of it, got \(window(vp(1100, 700, 0.5)))")
check(ViewportCap.held(0.75, width: 1000, height: 800) == 0.75 && ViewportCap.held(1.5, width: 3000, height: 800) == 1.5, "a scale that fits, and any over 100%, as asked")
check(ViewportCap.held(0.5, width: 1650, height: 800) == 0.75, "1650 points: 75% at the least, got \(ViewportCap.held(0.5, width: 1650, height: 800))")
check(ViewportCap.held(0.5, width: 3000, height: 800) == 1, "longer than the display: 100%, not less, not more")
check(vp(2000, 1000, 0.5, app: false).scale == 0.5, "a Desktop's scale is not held")

print("viewport-cap: \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
