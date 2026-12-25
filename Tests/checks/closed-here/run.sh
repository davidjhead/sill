#!/bin/bash
# The Mac client's ClosedHere (Sources/MacClient/ClosedHere.swift): a window closed here stays closed.
#   Tests/checks/closed-here/run.sh             compile and run the check
#   Tests/checks/closed-here/run.sh --mutants   one-line mutants of ClosedHere.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py" "$root"; exit; fi
rm -f "$out/check"
"$here/build.sh" "$root" "$out/check"
[ -x "$out/check" ] || { echo "$name: did not compile" >&2; exit 1; }
"$out/check"
