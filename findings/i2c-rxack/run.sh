#!/usr/bin/env bash
# Reproduces the I2C RxACK finding with Icarus Verilog only. Four runs on a clean copy of the project:
#   1. original design, the project's own test               -> passes
#   2. planted bug (RxACK stuck at 1), the project's own test -> passes: the bug goes unnoticed
#   3. planted bug, own test plus the one added check         -> fails
#   4. original design, own test plus the added check         -> passes (no false alarm)
# Exits 0 only if all four come out as listed.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
"$root/fetch.sh" freecores_i2c >/dev/null
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
git -C "$root/third_party/freecores_i2c" archive HEAD | tar -x -C "$work"
cd "$work"
SRC="rtl/verilog/i2c_master_top.v rtl/verilog/i2c_master_bit_ctrl.v rtl/verilog/i2c_master_byte_ctrl.v
     bench/verilog/wb_master_model.v bench/verilog/i2c_slave_model.v bench/verilog/tst_bench_top.v"
sim() {  # prints "pass" or "FAIL"
  iverilog -g2005 -gspecify -I rtl/verilog -s tst_bench_top -o sim.vvp $SRC || { echo "build error"; return; }
  out="$(timeout 300 vvp -n sim.vvp 2>&1)"; rc=$?
  if [ $rc -eq 0 ] && echo "$out" | grep -q "Testbench done" && ! echo "$out" | grep -q "ERROR"; then echo pass
  else echo "FAIL ($(echo "$out" | grep -m1 ERROR))"; fi
}
ok=1
check() {  # label expected got
  printf '%-48s %s\n' "$1" "$3"
  case "$3" in "$2"*) ;; *) ok=0 ;; esac
}
check "1. original, own test"                 pass "$(sim)"
patch -s -p1 < "$here/planted_bug.patch"
check "2. planted bug, own test"              pass "$(sim)"
patch -s -p1 < "$here/added_check.patch"
check "3. planted bug, own test + added check" FAIL "$(sim)"
patch -s -R -p1 < "$here/planted_bug.patch"
check "4. original, own test + added check"   pass "$(sim)"
[ $ok -eq 1 ] && echo "reproduced" || { echo "NOT reproduced"; exit 1; }
