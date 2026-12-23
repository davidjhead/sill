import Foundation
import StreamProtocol

/// What an app window's viewport says, so the display the other Mac makes for it stays within what that Mac can make
/// (David, 2026-12-10: Chrome reopened at its old size with blurred bars, and the virtual machine's own screen stopped
/// drawing until Chrome closed).
///
/// The host stages a picked window on a display of its own (VirtualStage, its Virtual Display setting) sized for an
/// iPad's text slider: a square of the panel's longer side ÷ 0.5, up to 4096 points, at 2×
/// (`VirtualDisplaySize.envelope`). A Mac's windows are large: one 2048 points long asks for 4096 × 4096 points, an
/// 8192-pixel square, which the virtual machine's graphics could not make ("online but not at 4096×4096 @2×: backing
/// 0×0 px", Sill.log 2026-12-10 12:14:26). The host fell back to the real window at its own size, and the half-made
/// display left the virtual machine's screen undrawn until it went.
///
/// The window's size on the other Mac is the panel ÷ the text scale (`VirtualStage.windowSize`), but the display's is the
/// panel's alone. So an app window's panel longer than `longest` is sent shrunk to it, with the scale shrunk by the same
/// factor: the window is still this window's size, one of its points to one of ours, and the display at most `longest` ÷ 0.5
/// a side. A pick's viewport has no scale (the host leaves the window it leaves alone); its panel is held all the same, or
/// the host stages the picked window on a display of the whole panel ÷ 0.5 (4068 points for a 2034-point window, 13:47:05
/// the same day, after the cap first went in only for viewports with a scale). The Desktop, a display's, is never staged
/// and its size is the Virtual Desktop's: sent as it is.
///
/// 1100 points (a display of 2200, 4400 pixels a side): the virtual machine made 2220-point displays all afternoon and
/// failed at 3840 and 4096 (13:46:28, 12:14:26); 1980 was the first cap's. Pure (Foundation); checked by
/// Tests/checks/viewport-cap.
enum ViewportCap {
    /// The longest panel side sent for an app window, in points.
    static let longest: Double = 1100

    /// The most frames a second asked for an app window: the host makes its stage display at the stream's rate, and a
    /// 2200-point display at 120 Hz still left the virtual machine's screen undrawn and its picture green (14:30:57 to
    /// 14:31:10 the same day). A trial (David: "Try 60 fps"): whether the rate is what its graphics cannot take.
    /// A `var` for the virtual machine rig's matrix only (AgentHarness `appfps`, DEBUG); the app never changes it.
    nonisolated(unsafe) static var appWindowFPS = 60

    /// The smallest scale an app window `long` points on its longer side can have (StreamScale: under 1 it is larger there
    /// than here): the window has to fit the display it is staged on, at most `longest` ÷ 0.5 points a side, or the host
    /// clips it to that display and the picture loses this window's shape. Never above 1: a window longer than the
    /// display is asked for 1:1, as before.
    static func smallestScale(long: Double) -> Double { min(1, long / (longest / 0.5)) }

    /// `scale` as an app window `width` × `height` points can have it.
    static func held(_ scale: Double, width: Double, height: Double) -> Double {
        max(scale, smallestScale(long: max(width, height)))
    }

    /// The viewport for a stream view `width` × `height` points: as it is for a Desktop (`appWindow` false) or a window that
    /// fits (an app window's rate held to `appWindowFPS`); else its panel shrunk to `longest`, and its scale with it if it has one, within what a host takes (ViewportBounds).
    static func viewport(width: Double, height: Double, scale: Double?, fps: Int?, appWindow: Bool) -> Viewport {
        let long = max(width, height)
        let fps = appWindow ? fps.map { min($0, appWindowFPS) } : fps
        let scale = appWindow ? scale.map { $0 > 0 ? held($0, width: width, height: height) : $0 } : scale
        guard appWindow, long > longest else {
            return Viewport(width: width, height: height, scale: scale, fps: fps)
        }
        guard let scale else {
            let k = longest / long
            return Viewport(width: (width * k).rounded(), height: (height * k).rounded(), scale: nil, fps: fps)
        }
        guard scale > 0 else { return Viewport(width: width, height: height, scale: scale, fps: fps) }
        let k = max(longest / long, ViewportBounds.scales.lowerBound / scale)
        return Viewport(width: (width * k).rounded(), height: (height * k).rounded(), scale: scale * k, fps: fps)
    }
}
