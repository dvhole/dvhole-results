#!/usr/bin/env bash
# Reproduces the secworks AES finding with Icarus Verilog only. Four runs:
#   1. before the fix (80dc471), the project's own test      -> passes
#   2. before the fix, our test (init written while busy)     -> fails: the block comes out wrong
#   3. after the author's fix (c1adfd2), the project's own test -> passes
#   4. after the fix, our test                                -> passes
# Exits 0 only if all four come out as listed.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
"$root/fetch.sh" secworks_aes_before secworks_aes_fixed >/dev/null || exit 1
RTL="src/rtl/aes.v src/rtl/aes_core.v src/rtl/aes_key_mem.v src/rtl/aes_sbox.v src/rtl/aes_inv_sbox.v
     src/rtl/aes_encipher_block.v src/rtl/aes_decipher_block.v"
sim() {  # project, testbench file, top; prints "pass" or "FAIL (...)"
  local work; work="$(mktemp -d)"
  git -C "$root/third_party/$1" archive HEAD | tar -x -C "$work"
  ( cd "$work"
    iverilog -s "$3" -o sim.vvp "$2" $RTL || { echo "build error"; exit; }
    out="$(timeout 300 vvp -n sim.vvp 2>&1)"; rc=$?
    if [ $rc -eq 0 ] && ! echo "$out" | grep -q "ERROR"; then echo pass
    else echo "FAIL ($(echo "$out" | grep -m1 ERROR))"; fi )
  rm -rf "$work"
}
ok=1
check() { printf '%-40s %s\n' "$1" "$3"; case "$3" in "$2"*) ;; *) ok=0 ;; esac; }
ours="$here/tb_aes_init_while_busy.v"
check "1. before the fix, own test"  pass "$(sim secworks_aes_before src/tb/tb_aes.v tb_aes)"
check "2. before the fix, our test"  FAIL "$(sim secworks_aes_before "$ours" tb_aes)"
check "3. after the fix, own test"   pass "$(sim secworks_aes_fixed src/tb/tb_aes.v tb_aes)"
check "4. after the fix, our test"   pass "$(sim secworks_aes_fixed "$ours" tb_aes)"
[ $ok -eq 1 ] && echo "reproduced" || { echo "NOT reproduced"; exit 1; }
