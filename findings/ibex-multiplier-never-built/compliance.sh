#!/usr/bin/env bash
# Runs the RISC-V compliance suite on a built Ibex compliance model, the way Ibex's CI does
# (.github/actions/ibex-rtl-ci-steps/action.yml): rv32i, rv32im, rv32imc, rv32Zicsr and
# rv32Zifencei. Prints "compliance: <n> tests, failing: <list>".
# Usage: compliance.sh <ibex work tree with the model built> <riscv-compliance checkout>
# Two adaptations, neither of which changes a test:
#   - Ubuntu's riscv64-unknown-elf GCC instead of lowRISC's rv32 build; -misa-spec=2.2 makes it
#     accept CSR and fence.i instructions in rv32i code, as the GCC the suite was written for did;
#   - each test is judged here (its signature against the reference), not from the summary line.
set -u
ibex="$(cd "$1" && pwd)"; suite="$(cd "$2" && pwd)"
out="$ibex/compliance_run"
rm -rf "$out" && mkdir "$out"
# The suite's makefile writes next to itself, so it runs from a folder of links.
for f in Makefile riscv-target riscv-test-env riscv-test-suite; do ln -s "$suite/$f" "$out/$f"; done
export TARGET_SIM="$ibex/build/lowrisc_ibex_ibex_riscv_compliance_0.1/sim-verilator/Vibex_riscv_compliance"
export RISCV_PREFIX=riscv64-unknown-elf-
export RISCV_TARGET=ibex
export RISCV_DEVICE=rv32imc
export RISCV_GCC_OPTS="-static -mcmodel=medany -fvisibility=hidden -nostdlib -nostartfiles -misa-spec=2.2"
failed=(); total=0
for isa in rv32i rv32im rv32imc rv32Zicsr rv32Zifencei; do
  make -C "$out" RISCV_ISA=$isa simulate > "$out/$isa.log" 2>&1
  for ref in "$suite"/riscv-test-suite/$isa/references/*.reference_output; do
    stub=$(basename "$ref" .reference_output)
    sig="$out/work/$isa/$stub.signature.output"
    total=$((total + 1))
    if [ ! -s "$sig" ] || ! diff -q --strip-trailing-cr "$ref" "$sig" > /dev/null; then
      failed+=("$isa/$stub")
    fi
  done
done
echo "compliance: $total tests, failing: $(printf '%s ' "${failed[@]}" | sed 's/ $//')"
