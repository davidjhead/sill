**Sill Viewer: typing never lands in another window, and windows survive the other Mac's lock (2026-12-23, branch `claude/project-thread-ds1phc` from `mac-client-sync-upstream` at 0582f005).**

David, 2026-12-23: "Can you reproduce it on my Mac please", then "Yes fix it", about two findings of a code review.

- **Typing in the wrong window.** A streams, B is focused, then A again before the host has switched to B: `focused`
  saw A streaming and left B's pick standing, so what was typed for A waited for B and went there. A → B → C sent
  what waited for B to C. Now a window focused while another's pick is out is picked again; what waits belongs to
  one window and is dropped when another is chosen; and a window chosen back over another holds its input until the
  host has shown where it went (`unsettled`: B's list, then A's, or 1.5 s with neither).
- `HeldInput` (new, pure, `Tests/checks/held-input`) keeps what waits. A release whose press went out before the
  switch goes at once, so dropping leaves no key or button down on the other Mac. `letGo` goes through it too: a
  held press's up waits behind it, where it used to overtake it.
- **Windows lost on lock.** A locked Mac's list has no windows, so every window here closed and the saved list was
  emptied. Now (`lockChanged`, `withheld`) nothing closes and nothing is saved while its lists are the lock's; for
  3 s after the unlock a missing window stays open while the host looks again. The off-console view lists its
  windows and is as before.
- While locked the lock screen still opens the Desktop's window by itself. It comes to the front only when Sill
  Viewer is the app in front, and closes at the unlock if windows were open under it. Typing on another window
  meanwhile goes nowhere, never to the lock screen.
- A window being closed is no longer chosen as the next one to stream (`windowWillClose`).
