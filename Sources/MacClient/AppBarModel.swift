import CoreGraphics
import Foundation
import StreamProtocol

/// The app bar of a Desktop window showing the other Mac's Virtual Desktop (AppBar.swift): the apps open on that Mac as
/// icons, and what its Apps panel lists (David, 2026-12-24, option A of four mock-ups: "toolbar like on the iPadOS with all
/// the apps and search function along with what's open").
///
/// - Open: every app with a window worth opening (LauncherModel.openableWindows), one entry an app, in the order each was
///   first seen, so an icon never moves as windows come forward; a new one goes at the end.
/// - Front: the app whose menus the other Mac sends while the Desktop streams, its frontmost one; until the other Mac says
///   so, the app picked last.
/// - All: every app the other Mac lists, A to Z.
/// - A search keeps what matches in both, ranked as the launcher's; Return opens the best match (`firstChoice`), and
///   nothing without a search.
///
/// The other Mac does not say which display a window is on, so an app open on one of its screens is listed as well:
/// choosing it brings its window over.
///
/// Pure, checked by Tests/checks/app-bar with LauncherModel.
struct AppBarModel: Equatable {
    struct App: Equatable {
        var bundleID: String
        var name: String
        var front = false
        /// It has a window of its own open here too.
        var openHere = false
    }

    var open: [App] = []
    var all: [App] = []
    var firstChoice: String?

    /// The open apps' order: those of `previous` still open, then the new ones as the other Mac lists them.
    static func order(_ previous: [String], windows: [WindowInfo]) -> [String] {
        var now: [String] = []
        for w in windows where !now.contains(w.bundleID) && !LauncherModel.openableWindows(of: w.bundleID, in: [w]).isEmpty {
            now.append(w.bundleID)
        }
        return previous.filter(now.contains) + now.filter { !previous.contains($0) }
    }

    /// `order` from `order(_:windows:)`; `front` the front app's name as the other Mac gives it with its menus; `picked` the
    /// app chosen last, while the other Mac is still bringing it forward.
    static func make(_ input: LauncherModel.Input, order: [String], front: String?, picked: String? = nil, query: String = "") -> AppBarModel {
        var input = input
        input.appOrder = .name
        let every = LauncherModel.make(input).apps
        let byID = Dictionary(every.map { ($0.bundleID, $0) }, uniquingKeysWith: { a, _ in a })
        let frontID = picked ?? front.flatMap { name in
            order.first { id in byID[id]?.name == name || input.windows.contains { $0.bundleID == id && $0.appName == name } }
        }
        func app(_ a: LauncherModel.App) -> App {
            App(bundleID: a.bundleID, name: a.name, front: a.bundleID == frontID, openHere: a.openHere)
        }
        let found = LauncherModel.make(input, query: query).apps
        let kept = Set(found.map(\.bundleID))
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return AppBarModel(open: order.compactMap { byID[$0] }.filter { kept.contains($0.bundleID) }.map(app),
                           all: found.map(app), firstChoice: searching ? found.first?.bundleID : nil)
    }

    /// The icons that fit in `room` points, each `icon` wide and the front app's `label` more: the first ones, the front app
    /// always among them (in the last place when it would not be). The Apps panel lists them all.
    /// `named`: whether the front app has its label: only where that leaves every icon, or `fewest`, their room.
    static func shown(_ open: [App], room: CGFloat, icon: CGFloat, label: CGFloat) -> (apps: [App], named: Bool) {
        let front = open.firstIndex(where: \.front)
        let beside = Int((room - label) / icon)
        let named = front != nil && beside >= min(fewest, open.count)
        let n = named ? beside : max(0, Int(room / icon))
        guard n < open.count else { return (open, named) }
        guard n > 0 else { return ([], false) }
        guard let front, front >= n else { return (Array(open.prefix(n)), named) }
        return (Array(open.prefix(n - 1)) + [open[front]], named)
    }
    static let fewest = 4
}
