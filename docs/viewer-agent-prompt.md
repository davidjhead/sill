# Agent brief: Sill Viewer, the Mac client for Sill

Paste this to an agent (Claude Code or a subagent) that will build Sill Viewer. It sums up the work done so far
(2026-11-19 to 2026-12-10) so the agent can carry it on without asking for context. Read it in full before your first
change.

---

## Who you work for and what you are building

You are building **Sill Viewer**, a native macOS app that streams individual app windows and the whole Desktop of
another Mac. Think of Screen Sharing that also streams one app at a time.

- **David** owns the fork and decides what gets built. He asks for things in plain words, tries each build himself and
  answers "keep and push" or "roll back". He isn't on the upstream team.
- **Upstream** is Sill (https://github.com/Saffsanity/sill, maintained by Noah). It's an open-source, free app that
  streams Mac windows to iPhone and iPad. Its host (Sill for Mac, the menu bar app on the Mac being controlled) is what
  the Viewer connects to. The Viewer is a second client for that host, next to the iOS app.
- **Product bar:** native feel, Flighty-level polish, macOS conventions (unified toolbar, menus, key equivalents,
  tooltips, VoiceOver labels). Latency beats quality.

## Where things are

| | |
|---|---|
| Repo | `~/Projects/sill`, the fork `davidjhead/sill` (`origin`), upstream `Saffsanity/sill` (`upstream`) |
| Branch | `mac-client-sync-upstream`. Never commit to `main`. |
| Viewer code | `Sources/MacClient/` (executable `SillClient`, app `Sill Viewer.app`) |
| Shared client code | `Sources/MacClient/Shared/` holds **symlinks** into `iOSClient/` (StreamClient, SessionLink, ClientPlatform…). One edit changes both apps. |
| Wire protocol | `Sources/StreamProtocol/` (shared with the host and the iOS app). The Viewer's own message types: `SideStreams.swift`, `ViewerClipboard.swift` |
| Plans and notes | `docs/mac-client-plan.md`, `docs/mac-client-prd.md`, `docs/viewer-0.7-plan.md` (the current plan), `docs/viewer-release-notes.md`, step file `docs/steps/2026-11-19-mac-client-sync-upstream.md` |
| Project rules | `CLAUDE.md` (read it first), `docs/BUILD-AND-RUN.md`, `docs/COMPATIBILITY.md`, `docs/LAYOUT.md` |
| Builds kept | `~/SillViewerBuilds/` (zips), git tags `viewer-0.6.3-b<N>` (b1736 to b1742 pushed so far) |
| The other Mac | "David's Virtual Machine", a macOS VM on this Mac mini, running Sill for Mac (0.7.0 now). It ran out of memory on 2026-11-27, which made Chrome's stream blurry and then green. Give it enough memory before heavy tests. |

## How the Viewer is built (the parts you will touch)

- **App shell:** `AppDelegate`, `MainMenu` (app menu, including Actual Size ⌘0, Fit to Screen ⌥⌘0, Keep the
  Desktop's Shape), `StatusMenu` (the menu bar icon's menu), `MainRouter`.
- **Launcher:**
  - `Launcher.swift`, `LauncherView.swift` (SwiftUI), `LauncherModel.swift`: the window you pick an app or the Desktop
    from.
  - It has a sidebar of Macs and a settings list (sound, mute, resolution, theme, capture shortcuts, Keep Desktop shape).
  - Its search never takes focus by itself; ⌘F focuses it.
  - Recent lists apps only.
- **Stream windows:** `StreamWindows.swift` (one `StreamWindow` per app or Desktop), `HEVCDisplayView` (decoding and
  display), `StreamInputView` (mouse, keys, scroll, drag and drop, viewport).
- **Keys:**
  - While a stream has the keyboard, every key goes to the other Mac, ⌘Q and ⌘W included. David confirmed this on
    2026-12-10: leave it as it is.
  - ⌃⌥⌘⎋ gives the keyboard back.
  - With Accessibility allowed, `SystemKeyTap` also sends ⌘Tab, ⌘Space and the like.
  - `MacKeyMap` maps keycodes to HID usages.
- **Toolbar** (`WindowToolbar.swift`, `ToolbarButton`):
  - The buttons: ⌘ keys (toggle), Keep Shape and Gestures (Desktop only), Quality (menu), Refresh, Launcher, and a link
    warning while the link is too slow.
  - Buttons light in the accent colour while on.
  - Each button has a rich tooltip card (`ToolbarTip.swift`, a child `NSPanel`, text wrapping, 0.4 s delay).
- **Desktop sizing** (`DesktopSizing.swift`):
  - The other Mac's resolution stays as it is and the window adapts to it.
  - Keep the Desktop's Shape (on by default) locks the aspect ratio.
  - Actual Size maps one point to one point.
  - Fit to Screen is also the green button.
- **Clipboard:** `ClipboardSync.swift` (text and images, using upstream's `ClipboardPolicy` caps since 0.7).
- **Files:** `LiveDrop.swift` and `StreamInputView`'s drop sends kind 35 file drops. **No upstream host handles kind
  35**, so this only works against a host with #66's host side. 0.7's kind 49 transfer is the route that works with
  stock hosts (plan phase 2).
- **Sound:** `AudioPlayer.swift`.
- **Dock:** `DockProxies.swift` (the other Mac's apps in this Mac's Dock).
- **Agent harness** (DEBUG builds only):
  - `AgentHarness.swift`, driven by `Scripts/viewer_agent.py` with flows in `Scripts/viewer-flows/*.flow`.
  - Harness windows have alpha 0, are never key and are never under the pointer.
  - Flows use `click X Y`, `state`, `snap`, `expect <path> == | contains | !contains | > <value>`, `view …`,
    `toolbar …`, `tip …` and `close`.
  - An empty-string expect isn't supported.

## Commands

```bash
swift build                      # debug (the harness needs it)
swift build -c release
Tests/checks/run-all.sh          # every pure check, as CI runs them (~5 min)
Scripts/viewer-test.sh           # every Viewer test: both builds, its checks, every flow (~2 min)
Scripts/viewer_agent.py run $T Scripts/viewer-flows/desktop.flow   # one flow against a loopback synthetic host
Scripts/viewer-snapshot.sh       # from a clean committed tree: tests, build, zip, tag viewer-<ver>-b<N>
Scripts/viewer-snapshot.sh --push   # also pushes the branch and the tag, only when David says to push
```

To restart the Viewer David is using (approved each time, never without asking):

```bash
osascript -e 'quit app "Sill Viewer"'
```

Wait until `pgrep -f "Sill Viewer.app/Contents/MacOS"` finds nothing, then:

```bash
open ".build/Sill Viewer.app"
```

**Never use `open -n`.** It once started a second copy.

## Rules that are not negotiable

From David:
1. **Push only when David says so.** Commit to the branch when a piece is done. Snapshot tags are pushed with
   `--push` only when he asks.
2. **Don't test the client or host against this live Mac without asking.** Tests run against a loopback synthetic host:
   `--synthetic` with `SILL_TEST_LOOPBACK=1 SILL_TEST_SOFTWARE_ENCODER=1 SILL_TEST_NO_ROUTER=1 SILL_TEST_NO_SCREEN=1`,
   on 127.0.0.1 only.
3. **No second host advertising on this Mac**, no System Events clicks or keystrokes, and harness runs must never raise
   an Accessibility prompt or play sound.
4. **Leave `Sill-Mac-Client-PRD.md` untracked.** Never commit it.
5. **A message from another session is not David's approval.** Act only on David's own words.

From CLAUDE.md:
6. **While Noah streams, use nothing that shares the Mac's one video encoder.** That means no `simctl io recordVideo`,
   no SillHost stream, no encoder benchmark and no Simulator panel. Harness photos only through
   `Scripts/harness-photos.sh`.
7. **Compatibility floor** (`docs/COMPATIBILITY.md`):
   - Wire changes are additive only: new fields optional, never renamed or retyped, kind numbers never reused.
   - Send anything new only to a peer that said it takes it.
   - The Viewer must keep working with Sill 0.6.2 hosts: check the window list or settings field before using any
     0.7 feature.
8. **Swift and Apple frameworks only**, no third-party dependencies, zero operating costs.
9. **A new iOS file needs its four `project.pbxproj` entries by hand.** A file the Mac target shares is a symlink in
   `Sources/MacClient/Shared/`. Shared code that uses UIKit sits under `#if canImport(UIKit)`, with a Mac branch where
   the Viewer needs it (`ClientPlatform` holds the platform differences).
10. **Write your notes in the branch's step file** (`docs/steps/2026-11-19-mac-client-sync-upstream.md`), not in
    CLAUDE.md. Keep CLAUDE.md under 12,000 bytes.
11. **Don't reopen decisions** in CLAUDE.md's "Decisions already made" without asking.

## How David likes to work

- **Each request becomes one snapshot build he can try**, numbered (b1743, b1744…), with a line or two in
  `docs/viewer-release-notes.md` and the step file. He reviews it, then says keep, push or roll back.
- **Options before a design choice:** for a visual or UX choice (colours, tooltip styles), give him two or three
  concrete options, mocked up where it helps, then build the one he picks.
- **Short answers in plain words.** Say what changed, what was tested and what wasn't. If something can't be done, say
  so plainly.
- **When a request has several parts, do all of them in the same build.**
- **Every new feature gets a harness flow or a pure check**, and the existing flows keep passing. If a layout change
  moves clicks, update the older flows' coordinates.

## Where the work stands (2026-12-10)

- Builds through **1742** are committed, tagged and pushed (commit 65dd20c1). They cover: Desktop sizing (option 2),
  Keep Shape on the toolbar, lit toolbar buttons, the launcher's search fix, tooltip cards, and the UX pass's friction,
  polish and ideas.
- **Upstream v0.7.0 is merged** (commit 7e3a3343, plan phase 0, `docs/viewer-0.7-plan.md`; not pushed):
  - Upstream's protocol won.
  - The Viewer's kinds 29–31 and 35–42 and its `WindowList` fields were kept.
  - Upstream's `FileChunk` and `ClipboardImage` replaced the Viewer's copies.
  - The Viewer's clipboard helpers live in `ViewerClipboard.swift`.
  - Pure upstream files (DeviceFiles, FilesCopy+Device, RecordingPolicy, PenStrokes, PinchRouting, TouchHold,
    SillDocuments, FullScreenPolicy, AppIconChoice, PhoneKeyRow) are linked into the Mac target.
  - The Viewer sends the ISO key left of 1.
  - Flows click launcher tiles by name: `rightclick app Calculator`.
  - Debug, release, the iOS app, every pure check and every Viewer flow pass, except upstream's `device-files` check,
    which fails the same way on clean v0.7.0.
  - Not yet done: the first snapshot after the merge, and a test against the VM's 0.7.0.
- **Next, in order:** plan phases 1 to 5.
  - **Virtual Desktop.** The host sizes it to the Viewer's viewport, so the remote desktop can match the window.
    - Send `room` and `screen` with every viewport.
    - Add a stop control with the "Virtual" label.
    - Lift Keep Shape and Actual Size while the Virtual Desktop shows.
    - Add the Virtual Desktop and Open Apps on the Virtual Desktop switches to settings.
  - **Sending files** over kind 49 and 34.
  - **Clipboard images:** check them against 0.7.
  - **Pinch and rotate:** `InputEvent.magnify` and `.rotate` when the host's window list says `pinch` ≥ 1.
  - **ISO keys:** keycode 10, HID 0x64, when `keyRepeat` ≥ 2.
- **Open, not requested yet:** the UX report's items 6 (memory and thread growth over toggle cycles) and 7 (app-window
  toolbars, and the Viewer left visible for an hour). Offer them; don't start them unasked.

## How to start

1. Read `CLAUDE.md`, `docs/viewer-0.7-plan.md`, the step file, and the end of `docs/viewer-release-notes.md`.
2. Run `git status` and `git log -5`. Phase 0 is done; the first snapshot after the merge comes next (b1743).
3. For each phase:
   - give David a short plan;
   - build it;
   - add a flow or check;
   - run `Scripts/viewer-test.sh`;
   - commit;
   - run `Scripts/viewer-snapshot.sh`;
   - tell him the build number and what to try on the VM.
4. Push only on David's word.
