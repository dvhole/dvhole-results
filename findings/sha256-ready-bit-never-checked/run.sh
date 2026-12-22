#!/usr/bin/env bash
# Reproduces the SHA-256 ready-bit finding with Icarus Verilog only. Four runs on a clean copy of the project:
#   1. original design, the project's own test                      -> passes
#   2. planted bug (STATUS.ready stuck at 0), the project's own test -> passes: the bug goes unnoticed
#   3. planted bug, our test                                         -> fails
#   4. original design, our test                                     -> passes (no false alarm)
# Exits 0 only if all four come out as listed.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
"$root/fetch.sh" secworks_sha256 >/dev/null || exit 1
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
git -C "$root/third_party/secworks_sha256" archive HEAD | tar -x -C "$work"
cd "$work"
RTL="src/rtl/sha256.v src/rtl/sha256_core.v src/rtl/sha256_k_constants.v src/rtl/sha256_w_mem.v"
sim() {  # testbench file, line that marks a complete run; prints "pass" or "FAIL (...)"
  iverilog -g2012 -s tb_sha256 -o sim.vvp "$1" $RTL 2>build.log || { echo "build error ($(grep -m1 -i error build.log))"; return; }
  out="$(timeout 300 vvp -n sim.vvp 2>&1)"; rc=$?
  if [ $rc -eq 0 ] && echo "$out" | grep -q "$2" && ! echo "$out" | grep -q -E "ERROR|errors detected"; then echo pass
  else echo "FAIL ($(echo "$out" | grep -m1 -E "ERROR|errors detected"))"; fi
}
ok=1
check() { printf '%-36s %s\n' "$1" "$3"; case "$3" in "$2"*) ;; *) ok=0 ;; esac; }
own=src/tb/tb_sha256.v; ours="$here/tb_sha256_busy_load.v"
check "1. original, own test"     pass "$(sim $own "test cases completed successfully")"
patch -s -p1 < "$here/planted_bug.patch"
check "2. planted bug, own test"  pass "$(sim $own "test cases completed successfully")"
check "3. planted bug, our test"  FAIL "$(sim "$ours" "suggested test passed")"
patch -s -R -p1 < "$here/planted_bug.patch"
check "4. original, our test"     pass "$(sim "$ours" "suggested test passed")"
[ $ok -eq 1 ] && echo "reproduced" || { echo "NOT reproduced"; exit 1; }
