"""Mutants of the Mac client's HeldInput.swift: each changes it in one place, is compiled with the check by
build.sh and must make it fail. usage: mutants.py WORKTREE"""
import os, subprocess, sys, tempfile
WT = sys.argv[1]; HERE = os.path.dirname(os.path.abspath(__file__))
F = os.path.join(WT, "Sources/MacClient/HeldInput.swift")
MUTANTS = [
    ("nothing held", "guard holding else { return event }", "guard false else { return event }"),
    ("a release always waits", "if release, !pressWaits(for: event) { return event }", ""),
    ("a release never waits", "if release, !pressWaits(for: event) { return event }", "if release { return event }"),
    ("any press will do", "Self.span($0)?.what == what }", "Self.span($0) != nil }"),
    ("nothing too old", "now - since > Self.longest", "now - since > 1e9"),
    ("the clock never starts", "if since == nil { since = now }", ""),
    ("every event restarts the clock", "if since == nil { since = now }", "since = now"),
    ("moves pile up", "{ events.removeLast() }", "{ }"),
    ("no room for a release", "if release || events.count < Self.most", "if events.count < Self.most"),
    ("no cap", "if release || events.count < Self.most", "if true"),
    ("flush keeps it", "defer { drop() }", ""),
    ("drop keeps it", "        events.removeAll()\n", ""),
    ("renew does nothing", "if since != nil { since = now }", ""),
    ("renew starts a clock", "if since != nil { since = now }", "since = now"),
    ("scroll and momentum one", "case .momentumEnded: return (.momentum, false)", "case .momentumEnded: return (.scroll, false)"),
    ("a pinch's end ends nothing", "return phase == .changed ? nil : (.magnify, phase == .began)", "return phase != .began ? nil : (.magnify, true)"),
]
caught = 0
for name, old, new in MUTANTS:
    src = open(F).read()
    if src.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {src.count(old)} times)"); continue
    with tempfile.TemporaryDirectory() as t:
        mf = os.path.join(t, "HeldInput.swift"); open(mf, "w").write(src.replace(old, new, 1))
        exe = os.path.join(t, "c")
        subprocess.run([os.path.join(HERE, "build.sh"), WT, exe, f"HeldInput.swift={mf}"], capture_output=True)
        if not os.path.exists(exe): print(f"{name}: did not compile"); continue
        r = subprocess.run([exe], capture_output=True)
        if r.returncode != 0: caught += 1; print(f"{name}: caught")
        else: print(f"{name}: NOT CAUGHT")
print(f"mutants caught: {caught} of {len(MUTANTS)}")
sys.exit(0 if caught == len(MUTANTS) else 1)
