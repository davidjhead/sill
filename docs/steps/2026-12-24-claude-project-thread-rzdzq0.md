**Sill Viewer's builds name no folder of the Mac they were made on (2026-12-24, branch
`claude/project-thread-rzdzq0` from mac-client-sync-upstream at 0582f005).** David: "id prefer not to put my
path in." The published build 1720 named the home folder, user name included, 154 times (151 in
SillClient, 3 in SillDockProxy), all in the binaries' string table: the linker's debug map lists every
object file by its full path.
- `Scripts/make-client-app.sh`, release builds only: `strip -S` on both binaries before signing, then a
  search of the whole app for the repository's folder and the home folder, which stops the script, unsigned,
  if either is still named. A debug build keeps its symbols. `.build/release` keeps the unstripped binaries,
  with the same UUIDs, for reading a crash report.
- A copy to publish is signed ad hoc (`SILL_SIGN_IDENTITY=-`), so it names no personal certificate.
- Verified on David's Mac (Xcode 27.3, Swift 6.4.4): the script's release build, ad hoc, passes `codesign
  --verify --deep --strict`; with the strip made a no-op it stops with the error; 1720's source built with
  this script (0.6.3, 1720, bfc4031, arm64) has no user name, computer name, `/Users/`, `/private/tmp` or
  `/var/folders` anywhere in it, and names no certificate.
- Not run: a build signed with the local or an Apple identity, and `--notarize`.
