**Sill Viewer's stream windows can be closed by the harness, and a closed window's toolbar buttons are freed (2026-11-22, branch `viewer-harness-close` from `mac-client-sync-upstream` at a6c498a4).**

What: a recursive UX and performance pass over Sill Viewer (open, use, close, reopen, many times, against
a synthetic host) found that the harness could not close a stream window, so close → reopen was never
tested. With a `close` command added, 25 close/reopen cycles showed the Viewer growing ~0.3 MB and one
thread per close. Two causes, one in the harness and one in the app:

- **App (real, every user):** `ToolbarButton.holder` was a stored `lazy var` whose view had the button as
  its subview: button and holder kept each other, so every closed stream window left its seven buttons
  (with their symbol images, constraints and KVO) for good. `heap`: 21 buttons after 3 closes, 231 after
  33. Now `holder` is computed (the button's superview once made), so the holder keeps the button and
  not the other way round. After: 7 buttons with a window open, 0 after it closes, still 0 after 33
  cycles; Viewer memory over 25 cycles +0.5% (was +6.9%).
- **Harness only:** `key cmd-w` goes to the launcher's window (the harness's key window, shown or not),
  and the title bar's close button is out of `click`'s and `press`'s reach. New `close [window]`:
  `performClose` on the named or frontmost stream window, as its close button does. It sets
  `animationBehavior = .none` first: on a harness window (alpha 0, the app never active) AppKit's close
  animation runs on a worker thread (`NSAnimation _runBlocking`) that never finishes, one thread kept
  per close. A visible Viewer (sampled after 22 h of use) had none of those threads.

Also: `Scripts/viewer-flows/windowcycle.flow` (the Desktop opened and closed three times: the stream
stops, no stream window stays, still connected); `close` in AgentHarness's command list and
docs/BUILD-AND-RUN.md.

Verified: `swift build`; `Scripts/viewer-test.sh` (every flow, the new one included, and its pure
checks) passes; 25 close/reopen cycles flat in memory, threads, fds and timings (open ~470 ms, close
~470 ms on loopback).

Untested for Noah: a visible Viewer closing windows for an hour with Instruments' Allocations (the
holder fix is the same code path there, but only the harness measured it); app (non-Desktop) windows'
toolbars, which share `ToolbarButton`, were not cycled (the harness has no app windows without
screen recording).
