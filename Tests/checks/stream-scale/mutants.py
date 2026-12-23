"""Mutants of the Mac client's StreamScale.swift: each changes it in one place, is compiled with the check by
build.sh and must make it fail. usage: mutants.py WORKTREE"""
import os, subprocess, sys, tempfile
WT = sys.argv[1]; HERE = os.path.dirname(os.path.abspath(__file__))
F = os.path.join(WT, "Sources/MacClient/StreamScale.swift")
MUTANTS = [
    ("multiplied, not divided", "var k = 1 / scale", "var k = scale"),
    ("no shortest side", "k = max(k, desktopShortest / min(width, height))", "k = max(k, 0)"),
    ("no longest side", "k = min(k, desktopLongest / max(width, height))", "k = min(k, 1e9)"),
    ("a longer longest side", "static let desktopLongest: Double = 2048", "static let desktopLongest: Double = 4096"),
    ("a shorter shortest side", "static let desktopShortest: Double = 800", "static let desktopShortest: Double = 540"),
    ("the scale said not held", "return max(min(scale, min(width, height) / desktopShortest), max(width, height) / desktopLongest)", "return scale"),
    ("every size offered", "abs(scale - held) < 0.01", "abs(scale - held) < 10"),
    ("one size for every Mac", 'mac + "\\n" + app', 'app'),
    ("one size for every app", 'mac + "\\n" + app', 'mac'),
    ("any stored size taken", "choices.contains(kept) ? kept : 1", "kept"),
    ("100% stored", "scale == 1 ? nil : scale", "scale"),
    ("the others forgotten", "var all = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]", "var all: [String: Double] = [:]"),
]
caught = 0
for name, old, new in MUTANTS:
    src = open(F).read()
    if src.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {src.count(old)} times)"); continue
    with tempfile.TemporaryDirectory() as t:
        mf = os.path.join(t, "StreamScale.swift"); open(mf, "w").write(src.replace(old, new, 1))
        exe = os.path.join(t, "c")
        subprocess.run([os.path.join(HERE, "build.sh"), WT, exe, f"StreamScale.swift={mf}"], capture_output=True)
        if not os.path.exists(exe): print(f"{name}: did not compile"); continue
        r = subprocess.run([exe], capture_output=True)
        if r.returncode != 0: caught += 1; print(f"{name}: caught")
        else: print(f"{name}: NOT CAUGHT")
print(f"mutants caught: {caught} of {len(MUTANTS)}")
sys.exit(0 if caught == len(MUTANTS) else 1)
