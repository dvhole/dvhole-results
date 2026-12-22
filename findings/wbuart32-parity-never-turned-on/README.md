# ZipCPU wbuart32: parity is never turned on

**Project:** [ZipCPU/wbuart32](https://github.com/ZipCPU/wbuart32) at commit `f43a6b8`, with its own tests `linetest` and `speechtest` (C++ programs around Verilator models, in `bench/cpp` and `bench/verilog`).

**Requirement** (WBU-RX-002, from sections 2 and 4.3 of the core's specification): the receiver flags a parity error when the received parity does not match.

## What the shipped tests check

Both tests run the core with one line format and never change it. `linetest` uses setup value 868 and `speechtest` uses 25. In both, setup bit 26 (parity) is 0, so the receiver's parity check never runs. Any bug in it stays invisible to these tests.

## The planted bug

One line in `rtl/rxuart.v` (line 421), in [`planted_bug.patch`](planted_bug.patch):

```verilog
-			o_parity_err <= (calc_parity != ck_uart);
+			o_parity_err <= (calc_parity == ck_uart);
```

With it, the even-parity check is inverted: a correct character is flagged as a parity error, and a bad one is accepted.

## Our test

[`wbuart_suggested.v`](wbuart_suggested.v) is a plain Icarus Verilog testbench around the `wbuart` core. It decodes the transmit line itself and drives frames onto the receive line. It covers every word length, one and two stop bits, every parity mode in both directions, break, hardware flow control, setup changes, and the interrupt lines. With the bug, a correctly received character in even-parity mode comes back with the parity-error bit (RXDATA bit 9) set: `00000225` instead of `00000025`.

## Result

| Run | Design | Test | Result |
|---|---|---|---|
| 1 | original | shipped tests | pass |
| 2 | planted bug | shipped tests | **pass** (the bug goes unnoticed) |
| 3 | planted bug | our test | fails: `ERROR received character 1 (no strobe, no error bits): read 00000225, expected 00000025` |
| 4 | original | our test | passes (no false alarm) |

## Run it yourself

You need bash, git, `patch`, make, a C++ compiler, Verilator (we used 5.020) and Icarus Verilog (we used version 12). It takes under a minute, most of it building the Verilator models.

```sh
./findings/wbuart32-parity-never-turned-on/run.sh
```

## What this shows, and what it doesn't

It shows that tests which never leave one line format cannot tell a working parity check from a broken one. It doesn't show a bug in the design: the original core passes every run. In our full audit of this block, the shipped tests failed the run for 19 of 100 planted bugs, and 56 bugs were never even reached. With our test added, 54 fail the run and 9 are never reached. Our test doesn't check the sticky parity- and frame-error bits. With one stop bit the published RTL does not latch them, so a test there would have to expect what the RTL does.
