# `held-input`

**Checks:** the Mac client's `HeldInput`: input made in a window the other Mac still switches to waits, in order, and goes at `flush` or never (`drop`); moves collapse to the latest; nothing waits past 2 s unless renewed; at most 500 events; the release of a key, a button, a scroll or a pinch whose beginning went out before the switch goes out at once, so what is dropped leaves nothing down (2,000 random sessions)

**Compiles:** `Sources/MacClient/HeldInput.swift` with StreamProtocol's sources as one module (`swiftc`)
