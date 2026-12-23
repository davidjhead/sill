#!/bin/bash
# The Mac client's HeldInput (Sources/MacClient/HeldInput.swift): input made while the other Mac switches
# windows waits for its own window or is dropped, and nothing is left down on the other Mac.
#   Tests/checks/held-input/run.sh             compile and run the check
#   Tests/checks/held-input/run.sh --mutants   one-line mutants of HeldInput.swift; each must fail it
here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../common.sh"
if [ "${1:-}" = "--mutants" ]; then run_mutants python3 "$here/mutants.py" "$root"; exit; fi
rm -f "$out/check"
"$here/build.sh" "$root" "$out/check"
[ -x "$out/check" ] || { echo "$name: did not compile" >&2; exit 1; }
"$out/check"
