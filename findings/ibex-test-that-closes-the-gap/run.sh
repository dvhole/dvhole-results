#!/usr/bin/env bash
# Reproduces a sample of the Ibex result: planted bugs that Ibex's compliance CI does not
# notice, and that our added test does. The Ibex commit is the one the full audit was
# measured on (3d524f1); the compliance step is built as the CI builds it ("small" options).
#
# For the published design and for each patch in planted_bugs/:
#   - the compliance suite: "passes" means the four known failures the CI accepts
#     (lowRISC/ibex#100) and nothing else;
#   - our test (suggested_test/), a self-checking program on its own top-level around the
#     same core: PASS, or FAIL with the number of the check that failed.
# Expected: the published design passes both; every planted bug passes the compliance suite
# and fails our test. Exits 0 only if that is what happens.
# Builds run JOBS at a time (default: a quarter of the cores). About 3 to 4 minutes on 20 cores.
# KEEP=1 keeps the work folder (each build's suggested.log shows how far the program got).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
"$root/fetch.sh" ibex_audit riscv_compliance >/dev/null || exit 1
KNOWN="rv32i/I-EBREAK-01 rv32i/I-ECALL-01 rv32i/I-MISALIGN_JMP-01 rv32i/I-MISALIGN_LDST-01"
want=$(printf '%s\n' $KNOWN | sort | tr '\n' ' ')
JOBS=${JOBS:-$(( $(nproc) / 4 > 0 ? $(nproc) / 4 : 1 ))}
work="$(mktemp -d)"

one() {  # name, patch file or "-"
  local d="$work/$1"; mkdir -p "$d"
  git -C "$root/third_party/ibex_audit" archive HEAD | tar -x -C "$d"
  ( cd "$d"
    if [ "$2" != - ]; then patch -s -p1 < "$2" || { echo "patch error"; exit; }; fi
    # The compliance model, as the CI step builds it.
    fusesoc --cores-root=. run --target=sim --setup --build lowrisc:ibex:ibex_riscv_compliance \
      $(python3 util/ibex_config.py small fusesoc_opts) --verilator_options=-Wno-fatal \
      > fusesoc.log 2>&1 || { echo "build error (see $d/fusesoc.log)"; exit; }
    r=$(bash "$here/../ibex-multiplier-never-built/compliance.sh" "$d" "$root/third_party/riscv_compliance" \
        | sed -n 's/^compliance: [0-9]* tests, failing: //p')
    got=$(printf '%s\n' $r | sort | tr '\n' ' ')
    if [ "$got" = "$want" ]; then c=pass
    else c="FAIL: $(printf '%s\n' $r | grep -v -x -F -f <(printf '%s\n' $KNOWN) | tr '\n' ' ')"; fi
    # Our test: its own top-level next to the compliance one, the same core and parameters.
    mkdir -p dv/reqproof_suggested && cp "$here"/suggested_test/* dv/reqproof_suggested/
    fusesoc --cores-root=. run --target=sim --setup --build reqproof:ibex:suggested \
      --verilator_options=-Wno-fatal > fusesoc_sug.log 2>&1 || { echo "build error (see $d/fusesoc_sug.log)"; exit; }
    riscv64-unknown-elf-gcc -march=rv32im_zicsr_zifencei -mabi=ilp32 -static -nostdlib -nostartfiles \
      -T dv/reqproof_suggested/link.ld dv/reqproof_suggested/suggested.S -o suggested.elf &&
    riscv64-unknown-elf-objcopy -O binary suggested.elf suggested.bin &&
    srec_cat suggested.bin -binary -offset 0x0000 -byte-swap 4 -o suggested.vmem -vmem ||
      { echo "program build error"; exit; }
    build/reqproof_ibex_suggested_0.1/sim-verilator/Vreqproof_suggested_top \
      --raminit=suggested.vmem --term-after-cycles=200000 > suggested.log 2>&1
    s=$(grep -aoE "SUGGESTED IBEX (PASS|FAIL check [0-9]+)" suggested.log | head -1)
    s=${s#SUGGESTED IBEX }; [ -n "$s" ] || s="FAIL (no verdict)"
    echo "compliance $c | our test $s"
  ) > "$work/$1.result" 2>&1
}

names=(published); patches=(-)
for p in "$here"/planted_bugs/*.patch; do names+=("$(basename "$p" .patch)"); patches+=("$p"); done
for i in "${!names[@]}"; do
  while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n; done
  one "${names[$i]}" "${patches[$i]}" &
done
wait

ok=1
for n in "${names[@]}"; do
  r="$(cat "$work/$n.result")"
  printf '%-14s %s\n' "$n" "$r"
  if [ "$n" = published ]; then case "$r" in "compliance pass | our test PASS") ;; *) ok=0 ;; esac
  else case "$r" in "compliance pass | our test FAIL"*) ;; *) ok=0 ;; esac; fi
done
[ "${KEEP:-0}" = 1 ] && echo "work kept in $work"
[ $ok -eq 1 ] && { [ "${KEEP:-0}" = 1 ] || rm -rf "$work"; echo "reproduced"; } || { echo "NOT reproduced (work kept in $work)"; exit 1; }
