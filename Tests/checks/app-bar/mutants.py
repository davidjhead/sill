"""Mutants of the Mac client's AppBarModel.swift: each changes it in one place, is compiled with the check by
build.sh and must make it fail. usage: mutants.py WORKTREE"""
import os, subprocess, sys, tempfile
WT = sys.argv[1]; HERE = os.path.dirname(os.path.abspath(__file__))
F = os.path.join(WT, "Sources/MacClient/AppBarModel.swift")
MUTANTS = [
    ("strips count", "!LauncherModel.openableWindows(of: w.bundleID, in: [w]).isEmpty", "true"),
    ("an entry a window", "where !now.contains(w.bundleID) && ", "where "),
    ("closed ones stay", "previous.filter(now.contains)", "previous"),
    ("the other Mac's order", "return previous.filter(now.contains) + now.filter { !previous.contains($0) }", "return now"),
    ("the launcher's order", "input.appOrder = .name", ""),
    ("the pick ignored", "let frontID = picked ?? front", "let frontID = front"),
    ("a window's name ignored", " || input.windows.contains { $0.bundleID == id && $0.appName == name }", ""),
    ("the search passes over open ones", ".filter { kept.contains($0.bundleID) }", ""),
    ("Return without a search", "searching ? found.first?.bundleID : nil", "found.first?.bundleID"),
    ("spaces a search", "!query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty", "!query.isEmpty"),
    ("no room for the label", "let beside = Int((room - label) / icon)", "let beside = Int(room / icon)"),
    ("a label with no front app", "front != nil && beside", "beside"),
    ("a label that crowds the icons out", "beside >= min(fewest, open.count)", "beside >= 1"),
    ("few apps never named", "min(fewest, open.count)", "fewest"),
    ("the front app cut off", "guard let front, front >= n else { return (Array(open.prefix(n)), named) }", "guard let front, front < 0 else { return (Array(open.prefix(n)), named) }"),
    ("one past the room", "front >= n else", "front > n else"),
    ("open here lost", "openHere: a.openHere", "openHere: false"),
]
caught = 0
for name, old, new in MUTANTS:
    src = open(F).read()
    if src.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {src.count(old)} times)"); continue
    with tempfile.TemporaryDirectory() as t:
        mf = os.path.join(t, "AppBarModel.swift"); open(mf, "w").write(src.replace(old, new, 1))
        exe = os.path.join(t, "c")
        subprocess.run([os.path.join(HERE, "build.sh"), WT, exe, f"AppBarModel.swift={mf}"], capture_output=True)
        if not os.path.exists(exe): print(f"{name}: did not compile"); continue
        r = subprocess.run([exe], capture_output=True)
        if r.returncode != 0: caught += 1; print(f"{name}: caught")
        else: print(f"{name}: NOT CAUGHT")
print(f"mutants caught: {caught} of {len(MUTANTS)}")
sys.exit(0 if caught == len(MUTANTS) else 1)
