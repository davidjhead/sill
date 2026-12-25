import CoreGraphics
import Foundation

var checks = 0, failures = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL (line \(line)): \(what())") }
}
func win(_ id: UInt32, _ title: String, _ app: String, _ bundle: String, h: Int = 600) -> WindowInfo {
    WindowInfo(id: id, title: title, appName: app, bundleID: bundle, width: 800, height: h)
}
let safari = win(1, "Sill", "Safari", "safari"), safari2 = win(2, "News", "Safari", "safari")
let notes = win(3, "Today", "Notes", "notes"), mail = win(4, "Inbox", "Mail", "mail")
let strip = win(5, "Bar", "Chrome", "chrome", h: 115), untitled = win(6, "", "Dock", "dock")
let apps = [("Safari", "safari"), ("Notes", "notes"), ("Mail", "mail"), ("Calendar", "ical"), ("App Store", "store")]
    .map { AppInfo(name: $0.0, bundleID: $0.1) }

// The order: one an app, kept as windows come forward, new ones last, closed ones gone.
var order = AppBarModel.order([], windows: [safari, notes, safari2, strip, untitled])
check(order == ["safari", "notes"], "one entry an app, no strip, nothing untitled: \(order)")
order = AppBarModel.order(order, windows: [mail, notes, safari])
check(order == ["safari", "notes", "mail"], "icons keep their places, the new one last: \(order)")
order = AppBarModel.order(order, windows: [mail, safari])
check(order == ["safari", "mail"], "a closed app goes: \(order)")
order = AppBarModel.order(order, windows: [notes, mail, safari])
check(order == ["safari", "mail", "notes"], "opened again, it is last: \(order)")

// The model.
let input = LauncherModel.Input(windows: [notes, safari, mail], apps: apps, open: [.window(4)], appOrder: .recent)
let m = AppBarModel.make(input, order: order, front: "Notes")
check(m.open.map(\.bundleID) == order, "the open apps in their order: \(m.open.map(\.bundleID))")
check(m.open.filter(\.front).map(\.bundleID) == ["notes"], "the front one by its menus' name: \(m.open.filter(\.front))")
check(m.open.filter(\.openHere).map(\.bundleID) == ["mail"], "one with a window open here: \(m.open.filter(\.openHere))")
check(m.all.map(\.name) == ["App Store", "Calendar", "Mail", "Notes", "Safari"], "every app A to Z whatever the launcher's order: \(m.all.map(\.name))")
check(m.firstChoice == nil, "Return opens nothing without a search")
check(AppBarModel.make(input, order: order, front: nil).open.allSatisfy { !$0.front }, "no front app said: none lit")
check(AppBarModel.make(input, order: order, front: "Finder").open.allSatisfy { !$0.front }, "a front app with no window: none lit")
check(AppBarModel.make(input, order: order, front: "Notes", picked: "mail").open.filter(\.front).map(\.bundleID) == ["mail"], "the one just picked is lit first")
var odd = input; odd.windows = [win(9, "Doc", "Pages Helper", "notes")]
check(AppBarModel.make(odd, order: ["notes"], front: "Pages Helper").open.first?.front == true, "the front app by its window's name too")

// The search.
let s = AppBarModel.make(input, order: order, front: "Notes", query: " ma ")
check(s.open.map(\.name) == ["Mail"] && s.all.map(\.name) == ["Mail"], "a search keeps what matches in both: \(s)")
check(s.firstChoice == "mail", "Return opens the best match")
let c = AppBarModel.make(input, order: order, front: "Notes", query: "cal")
check(c.open.isEmpty && c.firstChoice == "ical", "an app not open is found: \(c)")
let none = AppBarModel.make(input, order: order, front: "Notes", query: "zzz")
check(none.all.isEmpty && none.open.isEmpty && none.firstChoice == nil, "no match: nothing")
check(AppBarModel.make(input, order: order, front: nil, query: "  ").firstChoice == nil, "spaces are no search")

// The icons that fit: 40 points each, the front app's label 100 more.
func fit(_ room: CGFloat, _ front: Int?) -> String {
    let open = (0..<6).map { (i: Int) in AppBarModel.App(bundleID: "\(i)", name: "", front: i == front) }
    let r = AppBarModel.shown(open, room: room, icon: 40, label: 100)
    return r.apps.map(\.bundleID).joined() + (r.named ? " named" : "")
}
func fits(_ room: CGFloat, _ front: Int?, _ wanted: String, line: Int = #line) {
    check(fit(room, front) == wanted, "\(room) points, front \(front.map(String.init) ?? "none"): \(fit(room, front)), not \(wanted)", line: line)
}
fits(340, 1, "012345 named")     // all fit exactly, the label counted
fits(339, 1, "01234 named")      // one short
fits(240, nil, "012345")         // no front app: no label's room
fits(260, nil, "012345")         // nor is it named with room for one
fits(300, 5, "01235 named")      // the front app takes the last place
fits(300, 4, "01234 named")      // within the room it stays put
fits(260, 4, "0124 named")       // the first one past the room too; four are enough for the label
fits(259, 5, "012345")           // under four beside the label: no label, and all fit without it
fits(120, 5, "015")              // still the front app, unnamed
fits(40, 5, "5")                 // room for one: the front app
fits(39, 5, "")
fits(-50, nil, "")
let two = [AppBarModel.App(bundleID: "a", name: "", front: true), AppBarModel.App(bundleID: "b", name: "")]
check(AppBarModel.shown(two, room: 180, icon: 40, label: 100).named, "fewer than four open: named when they all fit")

print("app-bar: \(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
