#!/usr/bin/env bash
# Reproduces the wbuart32 parity finding. The project's own tests are C++ programs around Verilator models; our test
# runs in Icarus Verilog. Four runs on a clean copy of the project (under a minute, mostly the Verilator builds):
#   1. original design, the project's own tests (linetest, speechtest)      -> pass
#   2. planted bug (even-parity check inverted), the project's own tests    -> pass: the bug goes unnoticed
#   3. planted bug, our test                                                -> fails
#   4. original design, our test                                            -> passes (no false alarm)
# Exits 0 only if all four come out as listed.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
"$root/fetch.sh" zipcpu_wbuart32 >/dev/null || exit 1
fresh() {  # a clean copy of the project in $work, with or without the planted bug
  rm -rf "$work"; mkdir -p "$work"
  git -C "$root/third_party/zipcpu_wbuart32" archive HEAD | tar -x -C "$work"
  [ "$1" = planted ] && patch -s -d "$work" -p1 < "$here/planted_bug.patch"
  return 0
}
own() {  # the project's tests, built and run as its Makefiles do; prints "pass" or "FAIL (...)"
  ( cd "$work"
    make -s -C bench/verilog testline speechfifo VFLAGS='-Wall -Wno-fatal --MMD --trace -y ../../rtl -cc' \
      >build.log 2>&1 && make -s -C bench/cpp linetest speechtest >>build.log 2>&1 \
      || { echo "build error ($(tail -1 build.log))"; exit; }
    cd bench/cpp
    for t in linetest speechtest; do
      out="$(timeout 600 ./$t 2>&1)"; rc=$?
      if [ $rc -ne 0 ] || ! echo "$out" | grep -q PASS || echo "$out" | grep -q -E "FAIL|MISMATCH"; then
        echo "FAIL ($t: $(echo "$out" | grep -m1 -E "FAIL|MISMATCH" || echo "exit $rc"))"; exit
      fi
    done
    echo pass )
}
ours() {  # our test in Icarus Verilog; prints "pass" or "FAIL (...)"
  ( cd "$work"
    iverilog -g2012 -s wbuart_suggested -o sug.vvp "$here/wbuart_suggested.v" \
      rtl/wbuart.v rtl/txuart.v rtl/rxuart.v rtl/ufifo.v rtl/skidbuffer.v || { echo "build error"; exit; }
    out="$(timeout 600 vvp -n sug.vvp 2>&1)"; rc=$?
    if [ $rc -eq 0 ] && echo "$out" | grep -q "suggested test passed"; then echo pass
    else echo "FAIL ($(echo "$out" | grep -m1 ERROR))"; fi )
}
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
ok=1
check() { printf '%-36s %s\n' "$1" "$3"; case "$3" in "$2"*) ;; *) ok=0 ;; esac; }
fresh original; check "1. original, own tests"    pass "$(own)"
fresh planted;  check "2. planted bug, own tests" pass "$(own)"
                check "3. planted bug, our test"  FAIL "$(ours)"
fresh original; check "4. original, our test"     pass "$(ours)"
[ $ok -eq 1 ] && echo "reproduced" || { echo "NOT reproduced"; exit 1; }
