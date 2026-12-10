"""Mutants of the Mac client's ViewportCap.swift: each changes it in one place, is compiled with the check by
build.sh and must make it fail. usage: mutants.py WORKTREE"""
import os, subprocess, sys, tempfile
WT = sys.argv[1]; HERE = os.path.dirname(os.path.abspath(__file__))
F = os.path.join(WT, "Sources/MacClient/ViewportCap.swift")
MUTANTS = [
    ("no cap", "guard let scale, long > longest, scale > 0 else {", "guard let scale, long > 1e9, scale > 0 else {"),
    ("the Desktop capped too", "        guard let scale, long > longest, scale > 0 else {", "        let scale: Double? = scale ?? 1\n        guard let scale, long > longest, scale > 0 else {"),
    ("the scale left as it was", "scale: scale * k, fps: fps)", "scale: scale, fps: fps)"),
    ("the panel left as it was", "Viewport(width: (width * k).rounded(), height: (height * k).rounded()", "Viewport(width: width, height: height"),
    ("no floor on the scale", "let k = max(longest / long, ViewportBounds.scales.lowerBound / scale)", "let k = longest / long"),
    ("the rate dropped", "scale: scale * k, fps: fps)", "scale: scale * k, fps: nil)"),
    ("a larger cap", "static let longest: Double = 1980", "static let longest: Double = 2048"),
]
caught = 0
for name, old, new in MUTANTS:
    src = open(F).read()
    if src.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {src.count(old)} times)"); continue
    with tempfile.TemporaryDirectory() as t:
        mf = os.path.join(t, "ViewportCap.swift"); open(mf, "w").write(src.replace(old, new, 1))
        exe = os.path.join(t, "c")
        subprocess.run([os.path.join(HERE, "build.sh"), WT, exe, f"ViewportCap.swift={mf}"], capture_output=True)
        if not os.path.exists(exe): print(f"{name}: did not compile"); continue
        r = subprocess.run([exe], capture_output=True)
        if r.returncode != 0: caught += 1; print(f"{name}: caught")
        else: print(f"{name}: NOT CAUGHT")
print(f"mutants caught: {caught} of {len(MUTANTS)}")
sys.exit(0 if caught == len(MUTANTS) else 1)
