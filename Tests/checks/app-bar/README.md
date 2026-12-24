# `app-bar`

**Checks:** the Mac client's `AppBarModel`, the app bar over the other Mac's Virtual Desktop: one icon an open app, in the order first seen; strips and untitled windows left out; the front app by its menus' name, or the one just picked; the search and what Return opens; the icons that fit, the front one always among them

**Compiles:** `Sources/MacClient/AppBarModel.swift` and `LauncherModel.swift` with StreamProtocol's sources as one module (`swiftc`)
