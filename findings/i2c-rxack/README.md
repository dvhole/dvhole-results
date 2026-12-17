# OpenCores I2C master: "acknowledged" is never checked

**Project:** [freecores/i2c](https://github.com/freecores/i2c) at commit `3b067f0`, with its own testbench `bench/verilog/tst_bench_top.v`.

**Requirement** (I2C-STAT-001, from section 3.2.6 of the core's specification): the status bit RxACK reads 0 when the slave acknowledged and 1 when it did not.

## What the shipped test checks

The test checks RxACK once, at line 439. It addresses a memory location the slave does not have and expects "not acknowledged". After the transfers that *should* be acknowledged, it reads the status register only to wait for the busy bit to clear. Nothing ever checks that an acknowledged transfer shows RxACK = 0.

## The planted bug

One line in `rtl/verilog/i2c_master_top.v` (line 296), in [`planted_bug.patch`](planted_bug.patch):

```verilog
-        rxack    <= irxack;
+        rxack    <= 1'b1;
```

With it, the core reports every transfer as refused.

## The missing check

Two lines added to the shipped test, right after the first address byte goes to the slave that does exist ([`added_check.patch`](added_check.patch)):

```verilog
      if(q[7])
        $display("ERROR: Expected ACK, received NACK");
```

## Result

| Run | Design | Test | Result |
|---|---|---|---|
| 1 | original | shipped test | passes |
| 2 | planted bug | shipped test | **passes** (the bug goes unnoticed) |
| 3 | planted bug | shipped test + added check | fails: `ERROR: Expected ACK, received NACK` |
| 4 | original | shipped test + added check | passes (no false alarm) |

## Run it yourself

You need bash, git, `patch` and Icarus Verilog (we used version 12).

```sh
./findings/i2c-rxack/run.sh
```

The script clones the project at the pinned commit, works on a temporary copy, makes the four runs and prints `reproduced` if all four come out as in the table.

## What this shows, and what it doesn't

It shows that the shipped test cannot tell a working RxACK bit from one stuck at 1. It doesn't show a bug in the design: the original core behaves correctly in every run. The finding is about the test, and the fix is the two-line check above.
