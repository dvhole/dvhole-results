# secworks SHA-256: the ready bit is never checked

**Project:** [secworks/sha256](https://github.com/secworks/sha256) at commit `837c5cc`, with its own testbench `src/tb/tb_sha256.v`.

**Requirement** (SHA-API-002): STATUS.ready (bit 0 of the STATUS register) is 0 while a block is processed and 1 when the core can accept a command.

## What the shipped test checks

After each command, the testbench waits in `wait_ready` until STATUS reads non-zero. STATUS has two bits, ready and valid, and the valid bit alone ends the wait. So the test never finds out whether the ready bit works. Software that waits for ready, as the register map says it should, depends on exactly that bit.

## The planted bug

One line in `src/rtl/sha256.v` (line 180), in [`planted_bug.patch`](planted_bug.patch):

```verilog
-          ready_reg        <= core_ready;
+          ready_reg        <= 1'b0;
```

With it, STATUS.ready reads 0 forever. The core itself still works and every digest comes out right, which is why the shipped test keeps passing.

## Our test

We wrote [`tb_sha256_busy_load.v`](tb_sha256_busy_load.v) for a different requirement: loading the next block while the core is still processing the previous one (SHA-API-004), which the shipped test never tries. It hashes the NIST two-block messages in SHA-256 and SHA-224 mode and checks both digests against the NIST values. It waits for the ready bit itself, so it also catches this bug. With the bug, ready never comes, and the test reports a time-out. On the original design the whole test ends after 4,130 simulation time units; the time-out is at 500,000.

## Result

| Run | Design | Test | Result |
|---|---|---|---|
| 1 | original | shipped test | passes |
| 2 | planted bug | shipped test | **passes** (the bug goes unnoticed) |
| 3 | planted bug | our test | fails: `ERROR suggested test timed out` |
| 4 | original | our test | passes (no false alarm) |

## Run it yourself

You need bash, git, `patch` and Icarus Verilog (we used version 12). It takes a few seconds.

```sh
./findings/sha256-ready-bit-never-checked/run.sh
```

## What this shows, and what it doesn't

It shows that the shipped test passes with a ready bit stuck at 0, a bug that would hang any driver that waits for ready. It doesn't show a bug in the design: the original core passes every run. In our full audit of this block, the shipped test reported an error for 189 of 236 planted bugs; with our test added, 194. No bug the shipped test caught was lost.
