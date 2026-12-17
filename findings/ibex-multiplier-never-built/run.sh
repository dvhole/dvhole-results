#!/usr/bin/env bash
# Reproduces the Ibex test-flow finding. Ibex's compliance CI step builds the core with the
# options of a configuration; the "opentitan" configuration selects the single-cycle
# multiplier. Before lowRISC's fix, the compliance top-level ignored that choice and always
# built the fast multiplier, so a bug in the single-cycle multiplier could not be seen.
# Four runs, each built exactly as the CI step builds it, "opentitan" options:
#   1. before the fix (741f02a), design as published   -> passes
#   2. before the fix, planted bug in the single-cycle multiplier -> passes: the bug is not in the model
#   3. after the fix (4abb569), planted bug             -> fails the multiply tests
#   4. after the fix, design as published               -> passes
# "passes" means the same four known failures CI accepts (lowRISC/ibex#100) and nothing else.
# Exits 0 only if all four come out as listed. The builds run in parallel; allow 15-30 minutes.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
"$root/fetch.sh" ibex_before ibex_fixed riscv_compliance >/dev/null || exit 1
KNOWN="rv32i/I-EBREAK-01 rv32i/I-ECALL-01 rv32i/I-MISALIGN_JMP-01 rv32i/I-MISALIGN_LDST-01"
work="$(mktemp -d)"
build_and_test() {  # name, project, bug(yes/no)
  local d="$work/$1"; mkdir -p "$d"
  git -C "$root/third_party/$2" archive HEAD | tar -x -C "$d"
  ( cd "$d"
    if [ "$3" = yes ]; then patch -s -p1 < "$here/planted_bug.patch" || { echo "patch error"; exit; }; fi
    opts=$(python3 util/ibex_config.py opentitan fusesoc_opts)
    if ! fusesoc --cores-root=. run --target=sim --setup --build lowrisc:ibex:ibex_riscv_compliance \
         $opts --verilator_options=-Wno-fatal > fusesoc.log 2>&1; then
      echo "build error (see $d/fusesoc.log)"; exit
    fi
    # Which multiplier the built model contains: Verilator keeps generate-block names.
    if grep -rqs gen_mult_single_cycle build/*/sim-verilator/*.h; then m=single-cycle; else m=fast; fi
    r=$(bash "$here/compliance.sh" "$d" "$root/third_party/riscv_compliance" | sed -n 's/^compliance: [0-9]* tests, failing: //p')
    got=$(printf '%s\n' $r | sort | tr '\n' ' ' | sed 's/ $//')
    want=$(printf '%s\n' $KNOWN | sort | tr '\n' ' ' | sed 's/ $//')
    if [ "$got" = "$want" ]; then echo "pass [model: $m multiplier]"
    else echo "FAIL [model: $m multiplier] extra failures: $(printf '%s\n' $r | grep -v -x -F -f <(printf '%s\n' $KNOWN) | tr '\n' ' ')"; fi
  ) > "$work/$1.result" 2>&1
}
build_and_test r1 ibex_before no &
build_and_test r2 ibex_before yes &
build_and_test r3 ibex_fixed yes &
build_and_test r4 ibex_fixed no &
wait
ok=1
check() { local r; r="$(cat "$work/$1.result")"; printf '%-48s %s\n' "$2" "$r"; case "$r" in "$3"*) ;; *) ok=0 ;; esac; }
check r1 "1. before the fix, as published"   pass
check r2 "2. before the fix, planted bug"     pass
check r3 "3. after the fix, planted bug"      FAIL
check r4 "4. after the fix, as published"     pass
[ $ok -eq 1 ] && { rm -rf "$work"; echo "reproduced"; } || { echo "NOT reproduced (work kept in $work)"; exit 1; }
