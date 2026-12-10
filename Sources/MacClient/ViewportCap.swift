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
/// panel's alone. So a panel longer than `longest` is sent shrunk to it, with the scale shrunk by the same factor: the
/// window is still this window's size, one of its points to one of ours, and the display is at most `longest` ÷ 0.5 a
/// side (3960 points for 1980, a size the virtual machine made that day). The Desktop has no scale and is never staged:
/// it is sent as it is. Pure (Foundation); checked by Tests/checks/viewport-cap.
enum ViewportCap {
    /// The longest panel side sent for an app window, in points.
    static let longest: Double = 1980

    /// The viewport for a stream view `width` × `height` points: as it is for the Desktop (`scale` nil) or a window that
    /// fits; else its panel shrunk to `longest` and its scale with it, within what a host takes (ViewportBounds).
    static func viewport(width: Double, height: Double, scale: Double?, fps: Int?) -> Viewport {
        let long = max(width, height)
        guard let scale, long > longest, scale > 0 else {
            return Viewport(width: width, height: height, scale: scale, fps: fps)
        }
        let k = max(longest / long, ViewportBounds.scales.lowerBound / scale)
        return Viewport(width: (width * k).rounded(), height: (height * k).rounded(), scale: scale * k, fps: fps)
    }
}
