# Targets, tools and budgets

What the library is checked on, with which tools and flags, and the limits
of the hardware target. Measurements were taken on 2026-12-16 and change
with the compiler; the limits are enforced by the scripts.

## Targets

| Profile | Triple | CPU / ABI | Runs on | Memory |
|---|---|---|---|---|
| `host` | Linux (container), macOS | native | `swift test`, debug and release | – |
| `wasm` | `wasm32-unknown-none-wasm` | wasm32, no imports | Node.js | linear memory, exchange range of 2048 bytes |
| `cortex-m0` | `armv6m-none-none-eabi` | Cortex-M0, Thumb | QEMU `-M microbit` | 256 KiB flash, 16 KiB RAM |
| `rv32` | `riscv32-none-none-eabi` | `rv32imac_zicsr`, `ilp32` | QEMU `-M virt` | 128 KiB RAM |
| `esp32c6` | `riscv32-none-none-eabi` | `rv32imac_zicsr`, `ilp32` | Seeed Studio XIAO ESP32-C6, 160 MHz | low 128 KiB of the 512 KiB HP SRAM; flash is not used |

The corrupted-message corpus and the probes run on every target above. Only
the ESP32-C6 is real hardware: Cortex-M0 is confirmed in QEMU alone.

QEMU and Node.js runs of the images are stopped after 300 seconds.

## Tools

`Containers/toolchain.lock` pins the versions and checksums; this table is
for reading.

| Tool | Version |
|---|---|
| Swift, with its clang / LLD | 6.4.3, LLVM 21.0.0 |
| flatc and npm `flatbuffers` | 25.9.23 |
| TypeScript | 5.9.3 |
| Node.js | 24.22.3 |
| QEMU | 8.2.2 |
| Python (container) | 3.12.3 |

## Flags

Every Swift module for a target:

```
-swift-version 6 -parse-as-library -wmo -Osize -no-allocations
-enable-experimental-feature Embedded -enable-experimental-feature Lifetimes
-Xfrontend -function-sections
```

RV32 adds `-Xcc -march=rv32imac_zicsr -Xcc -mabi=ilp32`. The C support files
use `-Os -ffreestanding -fno-builtin -ffunction-sections -fdata-sections
-Wall -Werror`. Images are linked with `--gc-sections`. The audit refuses an
image with undefined symbols (ARM, RISC-V) or an allocator.

## Budget of the ESP32-C6

The limits live in `Integration/MCU/esp32c6/budget.json` and are checked by
`Scripts/check-budget.py` (its tests are `Scripts/test-check-budget.py`, run
by the `host` profile). A missing or zero measurement is a failure; only
`.data` and `.bss` may be empty.

| What | Limit | Measured | Checked by |
|---|---:|---:|---|
| Stack of one `verifyRoot` (`D = 8`) | 1024 bytes | 912 bytes | board run |
| Stack of the heaviest probe | 4096 bytes | 3312 bytes | board run; `rv32` in QEMU |
| Code, `.text` with constants | 40 960 bytes | 33 024 bytes | `esp32c6` build |
| Static data, `.data` + `.bss` | 1024 bytes | 804 bytes | `esp32c6` build |
| Mean time of one `verifyRoot` | 250 µs | 160 µs | board run, system timer |
| Slowest `verifyRoot` | 40 000 cycles | 25 549 cycles | board run, cycle counter |

- The reference load is part of the check: the probe's Telemetry frame of
  536 bytes and 21 objects, verified 256 times at 160 MHz. 40 000 cycles are
  250 µs at that clock. The slowest of 256 calls is an observation, not a
  guaranteed worst case (WCET).
- The cycle count moves by a few percent with the placement of the code: earlier
  images with the same verifier took from 25 012 to 25 976 cycles.
- The code runs from SRAM. From flash, through the cache, the time differs.
- Code is the library, the Telemetry bindings, the probes and the board
  support, without the corrupted-message corpus. It is not the size of the
  library alone: that depends on the specialisations a client uses.
- The stack figures are distances from the stack pointer of the measuring
  function to the deepest word written, the thin C entry point included.
  The meter does not paint the first 64 bytes (`FB_MARGIN`) below that
  pointer, but the distance counts them: they are part of the figure, not
  a reserve on top of it.

Where the image of the code measurement lies in SRAM:

| Section | Bytes | |
|---|---:|---|
| `.text` | 33 024 | code and constants |
| `.swift_modhash` | 48 | constant, 16 bytes per Swift module |
| `.data` | 148 | mutable |
| `.bss` | 656 | mutable, 640 of them the message buffer |
| Total, start of the image to `__bss_end` | 33 880 | |

The static data limit covers the mutable sections. The build prints the
total as well; it has no limit.

## Emulated targets

No limits are set for these; the numbers are for comparison.

| | Cortex-M0 | RV32 |
|---|---:|---:|
| Code, `.text` with constants | 28 020 bytes | 31 164 bytes |
| `.data` / `.bss` | 144 / 0 bytes | 148 / 0 bytes |
| Stack of `fb_probe` | 752 bytes | 672 bytes |
| Stack of `fb_probe_large_struct` | 2520 bytes | 2420 bytes |
| Stack of `fb_probe_telemetry` | 3392 bytes | 3312 bytes |

QEMU does not model timing, so there are no time figures here.

## Commands

```sh
sh Scripts/podman-test.sh all       # everything but the board; CI runs the same
sh Scripts/podman-test.sh esp32c6   # build the board image, check its code size
python3 -I Scripts/esp32c6-run.py /dev/cu.usbmodemXXXX   # run it and check the rest
```

The board run is manual and not part of `all`: containers cannot reach the
USB device. It loads the image into RAM and never writes flash.
Link maps, section tables and symbol sizes are in
`artifacts/<profile>/probe-<target>/` (`code.map` and `code-sections.txt`
describe the image whose code is measured).
