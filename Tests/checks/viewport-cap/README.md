# `viewport-cap`

**Checks:** the Mac client's `ViewportCap`: an app window's viewport keeps the window's size on the other Mac (panel ÷ scale) while its panel, which alone sizes the display the host stages it on (a square of the longer side ÷ 0.5), is held to 1980 points, so that display stays within what the other Mac can make; the Desktop's (no scale) and a window that fits are sent as they are; every viewport is one a host takes (ViewportBounds)

**Compiles:** `Sources/MacClient/ViewportCap.swift` with StreamProtocol's sources as one module (`swiftc`)
