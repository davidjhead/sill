"""Mutants of the Mac client's ClosedHere.swift: each changes it in one place, is compiled with the check by
build.sh and must make it fail. usage: mutants.py WORKTREE"""
import os, subprocess, sys, tempfile
WT = sys.argv[1]; HERE = os.path.dirname(os.path.abspath(__file__))
F = os.path.join(WT, "Sources/MacClient/ClosedHere.swift")
MUTANTS = [
    ("nothing remembered", "sources.insert(source) }", "_ = source }"),
    ("one closed there remembered", "if listed { sources.insert(source) } else { sources.remove(source) }", "sources.insert(source)"),
    ("one closed there kept", "else { sources.remove(source) }", "else { }"),
    ("a choice not enough", "mutating func opened(_ source: StreamSource) { sources.remove(source) }", "mutating func opened(_ source: StreamSource) { }"),
    ("a launch not enough", "for id in windows { sources.remove(.window(id)) }", "_ = windows"),
    ("a launch forgets all", "for id in windows { sources.remove(.window(id)) }", "sources.removeAll()"),
    ("the lock screen stays closed", "if locked, case .desktop = source { return true }", ""),
    ("anything opens on a locked Mac", "if locked, case .desktop = source { return true }", "if locked { return true }"),
    ("kept across sessions", "mutating func forgetAll() { self = ClosedHere() }", "mutating func forgetAll() { }"),
    ("always opens", "return !sources.contains(source)", "return true"),
    ("every stream its own", "return own\n", "return true\n"),
    ("no stream its own", "return own\n", "return false\n"),
    ("an ask never old", "now - $0 <= Self.late", "now - $0 <= .infinity"),
    ("an ask counted twice", "else { asked[source] = nil }", "else { }"),
    ("an earlier ask still comes", "if wanted { asked.removeAll(); nothingAsked = nil }", "if wanted { asked[source] = nil; nothingAsked = nil }"),
    ("nothing waited for after a window came", "if wanted { asked.removeAll(); nothingAsked = nil }", "if wanted { asked.removeAll() }"),
    ("nothing keeps the asks", "if let at = nothingAsked { asked = asked.filter { $0.value > at } }", ""),
    ("nothing forgets every ask", "asked = asked.filter { $0.value > at }", "_ = at; asked.removeAll()"),
    ("the last nothing counts", "nothingAsked = nothingAsked ?? now", "nothingAsked = now"),
    ("nothing never answered", "            nothingAsked = nil\n", ""),
    ("a close in the lock forgotten", "{ returning.insert(source) }", "{ _ = source }"),
    ("a launch counted twice", "{ launch = nil; return now <= l.until }", "{ return now <= l.until }"),
    ("a launch never late", "return now <= l.until", "return true"),
    ("any app is the launched one", "l.app == app {", "!l.app.isEmpty {"),
    ("the lock keeps the launch", "mutating func locked() { launch = nil }", "mutating func locked() { }"),
    ("a tab followed twice", "{ replaced = nil; return now <= r.until }", "{ return now <= r.until }"),
    ("a tab followed late", "return now <= r.until", "return true"),
    ("any app follows a tab", "r.app == app {", "!r.app.isEmpty {"),
    ("the Desktop expected twice", "defer { desktopUntil = -Double.infinity }", ""),
    ("the Desktop always expected", "return now <= desktopUntil", "return true"),
    ("the unlock never over", "{ returning.removeAll() }", "{ }"),
]
caught = 0
for name, old, new in MUTANTS:
    src = open(F).read()
    if src.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {src.count(old)} times)"); continue
    with tempfile.TemporaryDirectory() as t:
        mf = os.path.join(t, "ClosedHere.swift"); open(mf, "w").write(src.replace(old, new, 1))
        exe = os.path.join(t, "c")
        subprocess.run([os.path.join(HERE, "build.sh"), WT, exe, f"ClosedHere.swift={mf}"], capture_output=True)
        if not os.path.exists(exe): print(f"{name}: did not compile"); continue
        r = subprocess.run([exe], capture_output=True)
        if r.returncode != 0: caught += 1; print(f"{name}: caught")
        else: print(f"{name}: NOT CAUGHT")
print(f"mutants caught: {caught} of {len(MUTANTS)}")
sys.exit(0 if caught == len(MUTANTS) else 1)
