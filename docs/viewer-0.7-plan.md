# Sill Viewer for Sill 0.7

Plan for making Sill Viewer (the Mac client, `Sources/MacClient`) support what the hosts in Sill 0.7.0 offer
(released 2026-12-09, https://github.com/Saffsanity/sill/releases/tag/v0.7.0). Written 2026-12-10 on
`mac-client-sync-upstream`, whose last merge of upstream is eb48ac9f (2026-11-18, PR #388). Upstream has 681
commits after that point, up to `v0.7.0`.

## What 0.7.0 changes on the wire

| Change | Where | Gated by (from the host) |
|---|---|---|
| Virtual Desktop: a display of Sill's own, sized to the client's viewport, the last stop after the Mac's screens | `DesktopDisplays.swift`, `VirtualDesktopWords.swift`, `Viewport.swift` (`room`, `screen`) | `WindowList.desktopVirtual`; `StreamSettings.virtualDesktop` / `virtualDesktopApps` non-nil |
| Virtual Desktop switches settable from a paired device | `HostSettings.swift` (`HostSettingsChange.virtualDesktop`, `.virtualDesktopApps`; `HostSettingsState.virtualDesktopState`) | the settings fields being non-nil, plus `sessionPaired` |
| Files from device to Mac: an offer/answer/ack/end/done flow (kind 49) plus the bytes (kind 34, #66's layout) | `Files.swift`, `FilePolicy.swift` | `WindowList.files` ≥ 1 and `sessionPaired` |
| Images on the clipboard, 8 MB cap (2 MB away from home); clipboard messages up to 12 MiB | `ClipboardImage.swift`, `ClipboardPolicy.swift`, `StreamMessage.maxHostPayload(for:)` | the clipboard generation in the window list |
| Pinch and rotate as the Mac trackpad's own gestures (`InputEvent.magnify`, `.rotate`) | `Input.swift` | `WindowList.pinch` ≥ 1 |
| ISO keyboards' extra keys sent as keys | `ISOKeys.swift` | `WindowList.keyRepeat` ≥ 2 |
| Recording notice (`ClientStats.recording`), Pencil (kind 45), cursor kind (kind 50) | `Viewport.swift`, `Pen.swift` | iOS only |
| `Hello.files`: the device takes files from the Mac | `Compatibility.swift` | Sent by the client. The Viewer leaves it nil, since no 0.7 host sends files |

Message numbers: upstream holds 29–31, 33 and 35–42 for pull request #66 (Sill Viewer), so the Viewer's kinds don't
clash. Kind 34 keeps #66's layout byte for byte. No upstream host handles the Viewer's own kinds (side streams 29–31,
file drop 35 to rebuild desk 42). Against a stock host those features already do nothing, and for files 0.7's kind 49
is the way that works.

Host-only changes that need no Viewer code but need testing: a Mac with no screen gets a display sized to the client,
Darken this Mac's screen, Lock this Mac when the last device leaves, the capture restarting itself, the fix for slow
devices queuing video, apps on other disks, the tabbed-window fix and the Return in pasted text.

## Phase 0: merge v0.7.0

- Merge `v0.7.0` (not upstream `main`) into `mac-client-sync-upstream`. A trial `git merge-tree` conflicts in 15 files:
  - `Sources/StreamProtocol`: `Clipboard`, `ClipboardPolicy`, `StreamMessage`, `Switcher`.
  - `Sources/SillHost`: `HostClipboard`, `InputInjector`, `StreamCoordinator`.
  - `iOSClient`: `StreamClient`, `SessionLink`.
  - Checks: `clipboard`, `display-wake`, `pointer-control`, `protocol`.
  - Docs: `docs/BUILD-AND-RUN.md`, `design/README.md`.
- Rules for the conflicts: upstream's protocol wins wherever it shipped (0.7.0 is in the compatibility floor now). Keep
  the Viewer's kinds as numbered, and keep its `WindowList` fields additive and optional. Our clipboard changes go on
  top of upstream's image-aware `ClipboardPolicy`.
- If the merge brings a CLAUDE.md, Layout or Compatibility change, run `python3 Scripts/migrate-notes.py` once
  afterwards, as CLAUDE.md says.
- The iOS app must still build (`iOSClient/Sill.xcodeproj`). New upstream iOS files that the Mac target compiles
  through shims (`MacPlatformShims.swift`) may need more shims.
- Done when: `swift build -c release`, `Tests/checks/run-all.sh`, `Scripts/viewer-test.sh` and every flow in
  `Scripts/viewer-flows` pass. The Viewer connects to the VM's Sill 0.7.0 and to a loopback test host, with nothing
  regressed. That's the first snapshot build.

## Phase 1: the Virtual Desktop

Built 2026-12-23 with sizes (docs/steps/2026-12-23-claude-project-thread-gs2m7r.md): items 2, 3 and 6, item 1 but `room`, and
item 4's Virtual Desktop switch, in the toolbar's Size menu. Left: `room`, the launcher's and status menu's switches, item 5.

The Viewer already sends its stream view's size as its viewport (`StreamInputView.sendViewportNow`). A 0.7 host sizes
the Virtual Desktop from it (`VirtualDesktopSize.device`): whole points at 2x, the shorter side at least 800 points and
the longer at most 4096. It follows a resize in place, at once when the `room` is unchanged, or after 1 s steady when it
changed. So the remote desktop matching the Viewer window comes almost for free.

1. **Viewport.** Send `room` and `screen` with every viewport.
   - `room`: the window's content size when zoomed to the screen's visible frame, or the full screen's size while in
     full screen. Then the host treats live resizing as a resize to follow once things are steady, and entering or
     leaving full screen as a change to follow at once.
   - `screen`: the display's pixels, its `backingScaleFactor`, and `phone: false`.
   - Check that the 0.25 s resize debounce and the host's 1 s rule don't stack into a sluggish feel. If they do, send
     during the drag and let the host decide.
2. **Desktop stop.** Read `desktopDisplays`, `desktopDisplay`, `desktopDisplayNames` and `desktopVirtual`. Give the
   Desktop window's toolbar (or title) a stop control: next display (kind 47), with the "Virtual" label and the
   `rectangle.dashed` symbol on the Virtual Desktop's stop. Use `DesktopDisplays.button(…, virtual:)` so the words
   match the iPhone's.
3. **Sizing on the Virtual Desktop.** While the Desktop shows the Virtual Desktop, the window drives the size:
   - Keep the Desktop's Shape's aspect lock is lifted, so the window resizes freely.
   - Actual Size and Fit to Screen become no-ops or are disabled, and the Keep Shape button shows as not applying.
   - Back on a real screen, `DesktopSizing` works as it does today.
4. **Settings.** In the launcher's Mac settings, after Sound, add Virtual Desktop and Open Apps on the Virtual Desktop
   switches. Show them only when the host sends the fields, and use them only on a paired session. Show
   `virtualDesktopState` under them: the note ("Needs Screen Recording."), or the size and rate through
   `VirtualDesktopWords.sizeLine`. Mirror both switches in the status menu.
5. **Apps.** With Open Apps on, an app picked from the launcher while the Desktop shows the Virtual Desktop opens there.
   Make sure the Viewer doesn't also open its own app window for it.
6. **Harness.** Add a `virtualdesktop` flow against a loopback host. The note will read "Not on a test host.", so the
   flow checks the rows, the note and the stop words. Then test by hand against the VM: turn the switch on, step to
   the Virtual Desktop, resize the window, go full screen and back, and check that the remote desktop follows each time.

## Phase 2: sending files to the other Mac

1. Read `WindowList.files` and `sessionPaired`. Files can be sent only when `files` is at least 1 and the session is
   paired. Otherwise say why: "Share files with devices is off on ‹Mac›", "Pair with ‹Mac› to send files" or "‹Mac› is
   locked".
2. **Sender.** Upstream's `StreamClient+Files.swift` imports UIKit, but `FilePolicy` and `FileFlow` in
   `StreamProtocol` are pure. Write a Mac sender, `MacFiles.swift`, on those: offer, wait for the answer, send kind 34
   parts paced by the acks (`FileFlow.chunkBytes`), end each file with its SHA-256, then show the result or a cancel.
   If the core can move out of the UIKit file with little churn, prefer sharing it.
3. **Ways in:**
   - drop files on any stream window (the drop point goes in the offer);
   - Send Files to ‹Mac›… in the toolbar's menu and the status menu;
   - Services or Share is not planned.
   - Where a host has no kind 35, `LiveDrop` falls back to kind 49 (every stock host, today).
4. **Feedback.** A small progress chip on the window (the toolbar or a sheet) with Cancel, and the result: "Saved in
   Downloads › Sill on ‹Mac›" or the reason's words from `FileReason`.
5. **Harness.** A loopback host takes files on a paired session, if the test host allows that. Otherwise a pure check of
   the Mac sender's state machine against `FilePolicy`.

## Phase 3: images on the clipboard

1. `ClipboardSync`: when Share Clipboard is on and the host's clipboard generation includes images, send an image copied
   here (`NSPasteboard` TIFF/PNG), shrunk to the cap through `ClipboardImage`: 8 MB at home, 2 MB away. Put an image
   that arrives from the host on this Mac's pasteboard.
2. A setting for whether images are included, matching the iPhone's Include Images (off by default), in the launcher
   and the status menu.
3. Check that a clipboard message of up to 12 MiB is accepted (`StreamMessage.maxHostPayload(for: .clipboard)` after
   the merge).

## Phase 4: pinch and rotate on the other Mac

1. In `StreamInputView`, handle `magnify(with:)` and `rotate(with:)`. When the host says `pinch` ≥ 1, send
   `InputEvent.magnify` and `.rotate` at the pointer's place in the picture, with the event's phases mapped to
   `PinchPhase`. `amount` is `NSEvent.magnification` and `degrees` is `NSEvent.rotation`, with the same unit and sign.
2. A setting, Pinch: Zoom on ‹Mac› (on by default on the Mac, since the Viewer has no picture zoom), and Rotate on
   ‹Mac›. With an older host, pinches do nothing, as now.

## Phase 5: ISO keyboards

`MacKeyMap` has no entry for keycode 10 (`kVK_ISO_Section`, the key left of 1 on ISO layouts, HID 0x64), so the Viewer
never sends it. Add it, and send it only to a host whose `keyRepeat` is 2 or more (`ISOKeys`). Older hosts get nothing,
as now. Extend `Tests/checks` for the key map if it has a check.

## Out of scope

Apple Pencil (kind 45) and cursor kind (kind 50), recording, trackpad mode, hold then drag, modifier lock, follow the
pointer, the arrow key row, app icons, the tour and full-screen Settings are all iOS features. Receiving files from the
Mac (`Hello.files`, `FileOp.pick`) waits for a host that says `files` 2.

## Testing against both hosts

Every phase must keep working with a Sill 0.6.2 host: each feature turns on only from its field (see the table), and
with the field absent the Viewer behaves as it does now. For each phase: a loopback test host (as CLAUDE.md says), a
harness flow, then a snapshot build tried against the VM's Sill 0.7.0. The VM ran out of memory on 2026-11-27, so give
it more memory before the Virtual Desktop tests, since a second display costs memory.

## Order and size

| Phase | Size | Depends on |
|---|---|---|
| 0. Merge | Large (15 conflicts, two weeks of shared-code churn) | — |
| 1. Virtual Desktop | Medium | 0 |
| 2. Files | Medium to large | 0 |
| 3. Clipboard images | Small | 0 |
| 4. Pinch and rotate | Small | 0 |
| 5. ISO keys | Small | 0 |

Phases 1 to 5 are independent of each other once phase 0 is in, but they touch shared files (`StreamInputView`,
`LauncherView`, `StatusMenu`). Done in one session, one after another, each phase is its own snapshot build.
