# OpenCores UART 16550: the shipped test compares nothing

**Project:** [olofk/uart16550](https://github.com/olofk/uart16550) at commit `dbc4d72`, with its own test `bench/verilog/uart_test.v`.

**Requirement** (U16-IIR-001, from section 4.3 of the core's specification): IIR reports the highest-priority pending interrupt in bits 3:1, and bit 0 reads 0 when an interrupt is pending.

## What the shipped test checks

The test connects two UARTs, sends eight characters from one to the other, and prints what the receiving side reads: IIR, LSR and the received data. It never compares any of it with an expected value. Its own header says so: "A very simple test bench" and "More complete testing should be done!!!".

To run it at all, we adapted it to the core's 8-bit data bus: five register writes put their byte in the low 8 bits instead of the high ones ([`adapt_8bit_bus.patch`](adapt_8bit_bus.patch)). The script applies this adaptation in every run of the shipped test. Since the test has no pass or fail of its own, we count it as passing when it finishes, prints no `ERROR`, and prints the first two characters the original design receives (`81` and `42`).

## The planted bug

One line in `rtl/verilog/uart_regs.v` (line 388), in [`planted_bug.patch`](planted_bug.patch):

```verilog
-		`UART_REG_II	: wb_dat_o = {4'b1100,iir};
+		`UART_REG_II	: wb_dat_o = {4'b1100,iir} ^ 8'h01;
```

With it, IIR bit 0 is inverted: the register says "no interrupt pending" exactly when one is. The shipped test even prints the wrong values. In its interrupt handler, the original design shows `IIR : 000000c2` and `000000cc`, and the planted bug shows `000000c3` and `000000cd`. The received data is the same, so nothing else changes.

## Our test

[`uart_modes_test.v`](uart_modes_test.v) checks what the shipped test leaves out: every word length, stop-bit and parity setting (it decodes the serial line itself), line errors, FIFO clears, break, loopback, modem inputs, reset values, and every interrupt source with its IIR code and what clears it. With the bug, it fails at the first IIR read after reset.

## Result

| Run | Design | Test | Result |
|---|---|---|---|
| 1 | original | shipped test | passes |
| 2 | planted bug | shipped test | **passes** (the bug goes unnoticed) |
| 3 | planted bug | our test | fails: `ERROR IIR after reset: read c0, expected c1` |
| 4 | original | our test | passes (no false alarm) |

## Run it yourself

You need bash, git, `patch` and Icarus Verilog (we used version 12). It takes a few seconds.

```sh
./findings/uart16550-test-compares-nothing/run.sh
```

## What this shows, and what it doesn't

It shows that a test that prints results without comparing them catches nothing, even when the wrong value is right there in its own output. In our full audit of this block, the shipped test noticed none of the 65 bugs we planted; with our test added, all 65 fail the run. Writing our test also showed four places where the published RTL behaves differently from the specification. There our test checks what the RTL does and says so in its messages. This finding is about the test, not about those differences.
