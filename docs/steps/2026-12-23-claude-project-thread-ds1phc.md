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
- **Verified** (2026-12-23, David's Mac, headless, a stand-in host on 127.0.0.1, focus and keys simulated inside the
  Viewer): debug and release builds, no new warning; `held-input` 52,852 checks and 16 of 16 mutants;
  `Scripts/viewer-test.sh` whole, 14 flows; typing through switches of 100, 300 and 1000 ms, nine cases, 16 of 16 each,
  no key left down; lock and unlock, six cases, 10 of 10 each, and 5 of 5 disconnecting without a lock. Before the fix both bugs came
  every time. Found there and fixed: a window chosen during the lock was in front after the unlock and got no stream.
- **Open**: after typing on another window during the lock, the first letters typed in the Desktop's window were
  sometimes lost (26 of 160; 0 of 120 without that typing). The key monitor is not called for them; perhaps the test's
  setup. Two locks and unlocks within 3 s: the first unlock's timer can end the second's wait early (read, not run).
- **Untested, for David:** two real Macs: quick switches while typing; a real lock and unlock with several windows
  open; the password typed in the Desktop's window right after typing on another.
