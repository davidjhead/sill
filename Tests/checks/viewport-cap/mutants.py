"""Mutants of the Mac client's ViewportCap.swift: each changes it in one place, is compiled with the check by
build.sh and must make it fail. usage: mutants.py WORKTREE"""
import os, subprocess, sys, tempfile
WT = sys.argv[1]; HERE = os.path.dirname(os.path.abspath(__file__))
F = os.path.join(WT, "Sources/MacClient/ViewportCap.swift")
MUTANTS = [
    ("no cap", "guard appWindow, long > longest else {", "guard appWindow, long > 1e9 else {"),
    ("the Desktop capped too", "guard appWindow, long > longest else {", "guard long > longest else {"),
    ("a pick's viewport not capped", "            let k = longest / long\n", "            let k = 1.0\n"),
    ("a pick's viewport given a scale", "height: (height * k).rounded(), scale: nil, fps: fps)", "height: (height * k).rounded(), scale: k, fps: fps)"),
    ("the scale left as it was", "scale: scale * k, fps: fps)", "scale: scale, fps: fps)"),
    ("the panel left as it was", "return Viewport(width: (width * k).rounded(), height: (height * k).rounded(), scale: scale * k", "return Viewport(width: width, height: height, scale: scale * k"),
    ("no floor on the scale", "let k = max(longest / long, ViewportBounds.scales.lowerBound / scale)", "let k = longest / long"),
    ("the rate dropped", "scale: scale * k, fps: fps)", "scale: scale * k, fps: nil)"),
    ("no hold on the rate", "let fps = appWindow ? fps.map { min($0, appWindowFPS) } : fps", "let fps = fps"),
    ("the Desktop's rate held too", "let fps = appWindow ? fps.map { min($0, appWindowFPS) } : fps", "let fps = fps.map { min($0, appWindowFPS) }"),
    ("the first cap", "static let longest: Double = 1100", "static let longest: Double = 1980"),
    ("no hold on a scale under 1", "max(scale, smallestScale(long: max(width, height)))", "scale"),
    ("the hold past 100%", "min(1, long / (longest / 0.5))", "long / (longest / 0.5)"),
    ("a higher rate", "static var appWindowFPS = 60", "static var appWindowFPS = 120"),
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
