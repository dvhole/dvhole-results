# DVhole results

Findings from auditing the test benches of open-source hardware blocks, each with a script you can run yourself using free tools.

## How we audit a test bench

For each requirement of a block, we plant small bugs in the signals that implement it. Then we run the project's own tests, unchanged, and record whether they notice. Each requirement ends up in one of three states:

- **checked**: the tests fail when the behaviour is broken;
- **exercised, not checked**: the tests run the behaviour, but nothing notices when it breaks;
- **never exercised**: the tests never reach the behaviour at all.

A bug counts as noticed only when the test fails with a confirmed difference in the design's outputs. A run that hangs after the bug took effect counts as missed.

When a requirement is not checked, we write the test that closes the gap and measure it with the same planted bugs.

## What is in this repository

Each folder under [`findings/`](findings/) holds one finding:

- a README with the requirement, what the shipped test does, and the result;
- the planted bug as a small patch against the project at a pinned commit (or, for a real design bug, the commits before and after the fix);
- the added test or check, as a patch or a file;
- `run.sh`, which reproduces the result and prints `reproduced` or `NOT reproduced`.

You don't need any DVhole software. The scripts use git, bash, `patch` and the simulator the project itself uses.

| Finding | Project | What it shows |
|---|---|---|
| [i2c-rxack](findings/i2c-rxack/) | OpenCores I2C master | The shipped test passes when the core reports every transfer as refused. A two-line check catches it. |
| [aes-init-while-busy](findings/aes-init-while-busy/) | secworks AES | A real design bug: init during block processing gave a wrong ciphertext with no error. Found by a test for a requirement the shipped test never exercised; the author fixed the design. |
| [ibex-multiplier-never-built](findings/ibex-multiplier-never-built/) | lowRISC Ibex | The compliance CI never built the single-cycle multiplier its OpenTitan configuration selects: a planted bug in it went unseen. lowRISC fixed the test flow. |
| [ibex-test-that-closes-the-gap](findings/ibex-test-that-closes-the-gap/) | lowRISC Ibex | The compliance CI noticed 368 of 657 planted bugs. With one added test written from the requirements, 612; every bug left is one no test can notice or one this build doesn't contain. A sample of eight reproduces with free tools. |
| [sha256-ready-bit-never-checked](findings/sha256-ready-bit-never-checked/) | secworks SHA-256 | The shipped test passes with the ready bit stuck at 0, because it waits for any non-zero status. Our test waits for ready itself and catches it. |
| [uart16550-test-compares-nothing](findings/uart16550-test-compares-nothing/) | OpenCores UART 16550 | The shipped test prints what it receives and compares none of it: it noticed none of 65 planted bugs, even one it prints on screen. Our test catches all 65. |
| [wbuart32-parity-never-turned-on](findings/wbuart32-parity-never-turned-on/) | ZipCPU wbuart32 | The shipped tests never turn parity on, so an inverted parity check goes unseen. Our test runs every line format and catches it. |

## What you need

A Linux machine with free tools. On Ubuntu 24.04:

```sh
sudo apt-get install build-essential python3-venv iverilog verilator gcc-riscv64-unknown-elf srecord libelf-dev
# FuseSoC, for the two Ibex findings only:
python3 -m venv ~/dvhole-venv
~/dvhole-venv/bin/pip install -r requirements.txt
export PATH="$HOME/dvhole-venv/bin:$PATH"
```

The I2C, AES, SHA-256 and UART 16550 findings need only Icarus Verilog and take seconds. The wbuart32 finding also builds the project's own Verilator tests and takes under a minute. The Ibex findings also use Verilator, FuseSoC and a RISC-V GCC, and take minutes (each script says how long). The results were measured with the Ubuntu 24.04 versions: Icarus Verilog 12.0, Verilator 5.020, GCC 13.2, and FuseSoC 2.4.3 as pinned in [`requirements.txt`](requirements.txt).

## Running

```sh
./findings/<name>/run.sh
```

`fetch.sh` clones each project at the commit the result was measured on, into `third_party/`, which is not part of this repository.

The same scripts run on a clean Ubuntu machine on every change and once a week ([`reproduce.yml`](.github/workflows/reproduce.yml)).

## Getting your test bench audited

Want a test bench audited? The first audit of a public block is free. Open an issue with a link to the project, or write to [audit@dvhole.com](mailto:audit@dvhole.com). How the audit works and what you get back is on [dvhole.com](https://dvhole.com).

## License

Our files (scripts, patches, tests and text) are under the Apache License 2.0 ([`LICENSE`](LICENSE)). The audited projects keep their own licences. They are fetched from their own repositories, and none of their files are copied here.
