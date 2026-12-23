#!/bin/bash
# The Mac client's StreamScale (Sources/MacClient/StreamScale.swift): the size things are drawn at in a stream window.
#   Tests/checks/stream-scale/run.sh             compile and run the check
#   Tests/checks/stream-scale/run.sh --mutants   one-line mutants of StreamScale.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py" "$root"; exit; fi
rm -f "$out/check"
"$here/build.sh" "$root" "$out/check"
[ -x "$out/check" ] || { echo "$name: did not compile" >&2; exit 1; }
"$out/check"
