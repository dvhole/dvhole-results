#!/usr/bin/env bash
# Reproduces the UART 16550 finding with Icarus Verilog only. Four runs on a clean copy of the project, with the
# project's own test adapted to the 8-bit data bus (adapt_8bit_bus.patch):
#   1. original design, the project's own test                  -> passes
#   2. planted bug (IIR bit 0 inverted), the project's own test -> passes: the bug goes unnoticed
#   3. planted bug, our test                                     -> fails
#   4. original design, our test                                 -> passes (no false alarm)
# The project's test compares nothing; it counts as passing here when it finishes, prints no ERROR and prints the
# first two characters the original design receives (81 and 42).
# Exits 0 only if all four come out as listed.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
"$root/fetch.sh" olofk_uart16550 >/dev/null || exit 1
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
git -C "$root/third_party/olofk_uart16550" archive HEAD | tar -x -C "$work"
cd "$work"
patch -s -p1 < "$here/adapt_8bit_bus.patch"
cp "$here/uart_modes_test.v" bench/verilog/
RTL="rtl/verilog/raminfr.v rtl/verilog/uart_receiver.v rtl/verilog/uart_regs.v rtl/verilog/uart_rfifo.v
     rtl/verilog/uart_sync_flops.v rtl/verilog/uart_tfifo.v rtl/verilog/uart_top.v rtl/verilog/uart_transmitter.v
     rtl/verilog/uart_wb.v bench/verilog/wb_mast.v"
sim() {  # testbench file, then the lines a complete run prints; prints "pass" or "FAIL (...)"
  local tb=$1; shift
  iverilog -g2012 -DUART_ADDR_WIDTH=3 -DUART_DATA_WIDTH=8 -I rtl/verilog -I bench/verilog -s uart_test -o sim.vvp \
    $RTL "$tb" 2>build.log || { echo "build error ($(grep -m1 -i error build.log))"; return; }
  out="$(timeout 300 vvp -n sim.vvp 2>&1)"; rc=$?
  [ $rc -eq 0 ] || { echo "FAIL ($(echo "$out" | grep -m1 ERROR))"; return; }
  echo "$out" | grep -q ERROR && { echo "FAIL ($(echo "$out" | grep -m1 ERROR))"; return; }
  for want in "$@"; do echo "$out" | grep -q "$want" || { echo "FAIL (no \"$want\")"; return; }; done
  echo pass
}
ok=1
check() { printf '%-36s %s\n' "$1" "$3"; case "$3" in "$2"*) ;; *) ok=0 ;; esac; }
own=bench/verilog/uart_test.v; ours=bench/verilog/uart_modes_test.v
check "1. original, own test"     pass "$(sim $own Finish "Data out: 00000081" "Data out: 00000042")"
patch -s -p1 < "$here/planted_bug.patch"
check "2. planted bug, own test"  pass "$(sim $own Finish "Data out: 00000081" "Data out: 00000042")"
check "3. planted bug, our test"  FAIL "$(sim $ours "suggested test passed")"
patch -s -R -p1 < "$here/planted_bug.patch"
check "4. original, our test"     pass "$(sim $ours "suggested test passed")"
[ $ok -eq 1 ] && echo "reproduced" || { echo "NOT reproduced"; exit 1; }
