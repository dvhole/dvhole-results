# secworks AES: init during block processing corrupts the block

**Project:** [secworks/aes](https://github.com/secworks/aes), with its own testbench `src/tb/tb_aes.v`.

**Requirement** (AES-KEY-003): key expansion cannot run in parallel with block processing.

## What happened

The shipped testbench writes init (start key expansion) only while the core is idle, so it never tests what happens if init arrives while a block is being processed. We wrote a test that does exactly that. On the published design, the block came out wrong, with no error flag. We reported it to the author, who changed the design so the core's own state machine controls key init: commit [`c1adfd2`](https://github.com/secworks/aes/commit/c1adfd2eaf331345cca3d66c021aad8d99f2b743), "Make core FSM control key init".

This finding is a real design bug, not a planted one. Nothing is patched here: the same two tests run on the design before and after the fix.

## The test

[`tb_aes_init_while_busy.v`](tb_aes_init_while_busy.v) starts enciphering the first NIST SP 800-38A ECB-AES128 block, writes init while the core is busy, and checks the result against the NIST ciphertext. It then checks that a proper init with the core idle works, for a 128-bit and a 256-bit key.

## Result

| Run | Design | Test | Result |
|---|---|---|---|
| 1 | before the fix (`80dc471`) | shipped test | passes |
| 2 | before the fix | our test | **fails**: block read `c4ef4e91…6d6c`, expected `3ad77bb4…ef97` |
| 3 | after the fix (`c1adfd2`) | shipped test | passes |
| 4 | after the fix | our test | passes |

## Run it yourself

You need bash, git and Icarus Verilog (we used version 12).

```sh
./findings/aes-init-while-busy/run.sh
```

## What this shows, and what it doesn't

The shipped test passes on a design that silently returns a wrong ciphertext when init arrives at the wrong moment. A test written for the one requirement the shipped test never exercises found the bug, and the author fixed it. The wrong value depends on exactly when init arrives. Other timings give other wrong blocks, so treat the value in the table as an example.
