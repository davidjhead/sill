#!/bin/bash
# The Mac client's ViewportCap (Sources/MacClient/ViewportCap.swift): an app window's viewport keeps its size on the
# other Mac while the display the host stages it on stays within what that Mac can make.
#   Tests/checks/viewport-cap/run.sh             compile and run the check
#   Tests/checks/viewport-cap/run.sh --mutants   one-line mutants of ViewportCap.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py" "$root"; exit; fi
rm -f "$out/check"
"$here/build.sh" "$root" "$out/check"
[ -x "$out/check" ] || { echo "$name: did not compile" >&2; exit 1; }
"$out/check"
