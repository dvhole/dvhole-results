# lowRISC Ibex: the compliance tests never saw the multiplier OpenTitan uses

**Project:** [lowRISC/ibex](https://github.com/lowRISC/ibex), the RISC-V core in OpenTitan, with the compliance step of its own CI (`.github/actions/ibex-rtl-ci-steps/action.yml`) and the RISC-V compliance suite at the commit the CI names (`ci/vars.env`).

**Requirement:** the core built for a configuration is the core that configuration describes. The `opentitan` configuration in `ibex_configs.yaml` selects the single-cycle multiplier (`RV32M: ibex_pkg::RV32MSingleCycle`).

## What happened

The CI builds the compliance model with the options of a configuration. FuseSoC passes the type-valued options (base ISA, multiplier, bit-manipulation, compressed extensions, register file) as macros, but the compliance top-level, `dv/riscv_compliance/rtl/ibex_riscv_compliance.sv`, had its own fixed defaults for those five parameters and never read the macros. Every configuration therefore got the same multiplier, the fast one, and the single-cycle multiplier was never in the model the compliance tests ran on.

We planted 35 single-line bugs in the single-cycle multiplier and ran the compliance step on each. Built the way the CI builds it, none of the 35 was reached. With the five parameters following the configuration, the same unchanged tests caught all 32 bugs that change the arithmetic. The other 3 only swap one correct multiplier for another.

We reported it to lowRISC, who changed the compliance top-level to take the five parameters from FuseSoC: commit [`2d47fd3`](https://github.com/lowRISC/ibex/commit/2d47fd33a151ea6ec847687b25e1d6e234666e84), "[dv] Use the enum defines in the compliance top". It is part of a three-commit change that ends at [`4abb569`](https://github.com/lowRISC/ibex/commit/4abb56993de5b972c98a1158fca4e644eabb15e1).

This finding is about the test flow, not the design. The multiplier itself was fine. The tests were good too. They just never ran on it.

## The planted bug

One line in `rtl/ibex_multdiv_fast.sv`, inside the `gen_mult_single_cycle` block ([`planted_bug.patch`](planted_bug.patch)). The file is the same before and after the fix.

```verilog
-    assign mac_res        = mac_res_ext[33:0];
+    assign mac_res        = 34'h0;
```

With it, every multiply in the single-cycle multiplier returns 0.

## Result

Each run builds the model exactly as the CI step does, with the `opentitan` options, and runs the five compliance test groups (88 tests). "Passes" means the four known failures the CI accepts ([lowRISC/ibex#100](https://github.com/lowRISC/ibex/issues/100)) and nothing else.

| Run | Design | Multiplier in the built model | Result |
|---|---|---|---|
| 1 | before the fix (`741f02a`), as published | fast | passes |
| 2 | before the fix, planted bug | fast | **passes** (the bug is not in the model) |
| 3 | after the fix (`4abb569`), planted bug | single-cycle | fails: `MUL`, `MULH`, `MULHSU`, `MULHU` |
| 4 | after the fix, as published | single-cycle | passes |

## Run it yourself

You need bash, git, `patch`, Python 3 with PyYAML, Verilator (we used 5.020), FuseSoC 2.4.3 with edalize 0.6.8, a RISC-V GCC (we used Ubuntu's `riscv64-unknown-elf-gcc` 13), `srec_cat` from srecord, and libelf. The four builds run in parallel and take about 5 minutes on a 20-core machine.

```sh
./findings/ibex-multiplier-never-built/run.sh
```

[`compliance.sh`](compliance.sh) runs the suite the way the CI does, with two adaptations that change no test: it uses Ubuntu's GCC with `-misa-spec=2.2`, and it judges each test by its signature, not by the summary line.

## What this shows, and what it doesn't

It shows that a test flow can be green for a configuration while the part that configuration selects is never built. Counting tests or reading coverage of the model would not reveal it, because the coverage is of a different core. A planted bug in the part that should be there does reveal it. It doesn't show a bug in the multiplier: the published design passes in every run.
