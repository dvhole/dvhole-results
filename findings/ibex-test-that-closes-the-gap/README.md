# lowRISC Ibex: a test for what the compliance suite never reaches

**Project:** [lowRISC/ibex](https://github.com/lowRISC/ibex) at commit [`3d524f1`](https://github.com/lowRISC/ibex/commit/3d524f19ee8e464b3fb0e29c77dc9ff45934815a), with the compliance step of its own CI (`.github/actions/ibex-rtl-ci-steps/action.yml`): the RISC-V compliance suite, 88 tests, on the Verilator model built with the `small` options, the way the CI builds it.

## What the compliance suite misses

We wrote 56 requirements for Ibex from its documentation and the RISC-V specifications ([`requirements.csv`](requirements.csv)) and planted 657 single-line bugs in the code that implements them, one bug per build. Ibex's compliance step noticed 368. Another 165 changed what the core does and the suite passed anyway. The remaining 124 sat in code the suite never runs. For 15 requirements, not one bug was noticed.

Most of the gap has a simple cause. The compliance top-level ties every interrupt input and the debug request to 0, so interrupts, the NMI, waking from WFI and debug mode can't be reached at all. Other behaviour runs but never reaches a test's signature: the link register after JAL and JALR, mepc, mcause and mtval after a trap, the counters, the byte enables of a misaligned store.

## The test we added

[`suggested_test/`](suggested_test/) is our own top-level around the same core with the same parameters. A small control device takes the place of the compliance test utility, so a program can raise interrupts, the NMI and debug requests, and unmapped addresses return bus errors. The program, [`suggested.S`](suggested_test/suggested.S), checks itself: 19 groups, 146 checks, each with its own failure number. It covers CSRs, counters, traps, reserved compressed encodings, jump links, interrupts, debug mode, misaligned accesses and FENCE.I. Expected values come from the requirements and the specifications, not from running the design. The published core passes it in about 4,000 clock cycles. No Ibex file is changed.

## Result

| 657 planted bugs | Compliance CI | Compliance CI + our test |
|---|---|---|
| Noticed | 368 | **612** |
| Took effect, not noticed | 165 | 13 |
| Never reached | 124 | 32 |
| Requirements with every bug noticed | 22 of 56 | **42 of 56** |
| Requirements with no bug noticed | 15 | **0** |

A bug counts as noticed only when the run fails and the core's memory accesses differ from those of the published design. All 244 extra detections fail the run; none of them is a hang. No bug the compliance suite noticed is lost.

We looked at each of the 45 bugs still unnoticed. 19 are equivalent: they can't change what the core does (for example bit 0 of a fetch address, which the prefetch buffer drops). 25 sit in code this configuration doesn't build or can't reach (the Zcb decoder arms, the internal NMI of the memory integrity check, the register-file branch outside the model). One, `FENC-001-08`, only repeats the FENCE.I refetch a cycle later; it is probably equivalent, but we haven't shown it. Set those aside and every one of the 56 requirements has every bug noticed. [`all_faults.csv`](all_faults.csv) lists all 657 bugs with both results and, for the 45, the reason.

## Reproduce a sample

The full run of 657 bugs used our own tooling, which is not in this repository. [`run.sh`](run.sh) lets you check the result without it: it builds the published design and eight of the planted bugs from different areas, and runs both the compliance suite and our test on each.

| Bug | Requirement | What the bug does | Compliance CI | Our test |
|---|---|---|---|---|
| published design | | | passes | passes |
| `irq-001-03` | IRQ-001 | Interrupts are never enabled: the core ignores every maskable interrupt | passes | fails: a timer interrupt is not taken with MIE set (check 242) |
| `irq-004-03` | IRQ-004 | The NMI input is ignored | passes | fails: the NMI is not taken (check 271) |
| `dbg-002-03` | DBG-002 | On debug entry, dpc gets 0 instead of the address where the core stopped | passes | fails: DRET resumes at address 0, the program runs off course and stops at check 281 |
| `trp-001-11` | TRP-001 | On a trap, mepc gets 0 instead of the trapping instruction's address | passes | fails: MRET returns to address 0, the start of the vector table, and the program lands on an unused vector (check 99) |
| `mem-004-03` | MEM-004 | A misaligned word store is no longer split into two bus accesses | passes | fails: of a word stored across a word boundary, the byte that falls in the next word reads back wrong (check 212) |
| `jmp-001-18` | JMP-001 | JAL builds its link value from a register instead of its own address | passes | fails: wrong link register after JAL (check 342) |
| `cnt-001-06` | CNT-001 | minstret never counts | passes | fails: minstret does not count ten NOPs and the read (check 151) |
| `fenc-001-06` | FENC-001 | FENCE.I no longer refetches the instructions after it | passes | fails: the old, already fetched instruction runs instead of the one just written (check 231) |

For the compliance suite, "passes" means the four known failures the CI accepts ([lowRISC/ibex#100](https://github.com/lowRISC/ibex/issues/100)) and nothing else. Each bug is one patch in [`planted_bugs/`](planted_bugs/).

## Run it yourself

You need bash, git, `patch`, Python 3 with PyYAML, Verilator (we used 5.020), FuseSoC 2.4.3 with edalize 0.6.8, a RISC-V GCC (we used Ubuntu's `riscv64-unknown-elf-gcc` 13), `srec_cat` from srecord, and libelf. The eighteen builds run a few at a time (`JOBS`, default a quarter of the cores) and take about 3 to 4 minutes on a 20-core machine.

```sh
./findings/ibex-test-that-closes-the-gap/run.sh
```

The compliance suite runs through [`../ibex-multiplier-never-built/compliance.sh`](../ibex-multiplier-never-built/compliance.sh), with the same two adaptations described there; neither changes a test.

## What this shows, and what it doesn't

It shows that 88 passing compliance tests left 289 of 657 planted bugs unnoticed, and that one test written from the requirements brings that down to the bugs no test can notice or that this build doesn't contain. It also shows where the effort pays: most of the gain comes from reaching inputs the compliance top-level ties off, and from checking results the suite never writes out.

It doesn't show a bug in Ibex: the published core passes our test. It covers the compliance step only, the open part of the CI, on one configuration. Ibex's main verification is its UVM environment with riscv-dv and co-simulation against Spike, which we did not run (it needs commercial simulators and lowRISC's prebuilt Spike), and which may well cover much of what the compliance step misses.
