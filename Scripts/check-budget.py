#!/usr/bin/env python3
"""Checks measurements against Integration/MCU/esp32c6/budget.json.

  check-budget.py code SECTIONS.txt   .text and .data + .bss in `llvm-objdump -h`
  check-budget.py stack RUN.log       peak stack of the probes (QEMU RV32, board)
  check-budget.py board REPORT.txt    everything the board reports

A measurement that is missing, repeated or zero is a failure, and so is a
board report about another load than the reference one. Only .data and .bss
may be empty, but both must be listed. Standard library only: the board
runner (Scripts/esp32c6-run.py) uses it on the host as well.
Tests: Scripts/test-check-budget.py.
"""
import json, os, re, sys

BUDGET = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..",
                      "Integration", "MCU", "esp32c6", "budget.json")
PROBES = ("fb_probe", "fb_probe_large_struct", "fb_probe_telemetry")
CLOCK_TOLERANCE = 2  # MHz; the board rounds down and times the loop as well


def single(pattern, text):
    """The numbers of the only line that matches, or None."""
    found = [m for m in re.finditer(pattern, text, re.M)]
    return [int(g) for g in found[0].groups()] if len(found) == 1 else None


class Checker:
    def __init__(self):
        with open(BUDGET) as file:
            budget = json.load(file)
        self.limits, self.load = budget["limits"], budget["reference_load"]
        self.passed = True

    def line(self, ok, text):
        self.passed = self.passed and ok
        print(f"budget: {text}")

    def limit(self, label, value, key, zero_allowed=False):
        most = self.limits[key]
        if value is None:
            verdict = "MISSING"
        elif value < 0 or value == 0 and not zero_allowed:
            verdict = "INVALID"
        else:
            verdict = "ok" if value <= most else "EXCEEDED"
        self.line(verdict == "ok", f"{label}: {'none' if value is None else value} of {most} {verdict}")

    def equal(self, label, value, want, tolerance=0):
        ok = value is not None and abs(value - want) <= tolerance
        self.line(ok, f"{label}: {'none' if value is None else value}, expected {want} {'ok' if ok else 'WRONG LOAD'}")

    def code(self, text):
        sections = {}
        for parts in map(str.split, text.splitlines()):
            # Idx Name Size VMA Type; only sections that occupy memory have a type.
            if len(parts) == 5 and parts[0].isdigit() and parts[1] in (".text", ".data", ".bss"):
                sections.setdefault(parts[1], []).append((int(parts[2], 16), int(parts[3], 16)))
        one = {name: found[0] for name, found in sections.items() if len(found) == 1}
        self.limit("code (.text), bytes", one[".text"][0] if ".text" in one else None, "code_bytes")
        static = one[".data"][0] + one[".bss"][0] if ".data" in one and ".bss" in one else None
        self.limit("static data (.data + .bss), bytes", static, "static_data_bytes", zero_allowed=True)
        if len(one) == 3:
            start, end = one[".text"][1], one[".bss"][1] + one[".bss"][0]
            print(f"budget: image in SRAM: {end - start} bytes, 0x{start:08x}...0x{end:08x} (no limit)")

    def stack(self, text):
        for name in PROBES:
            found = single(rf"^stack {re.escape(name)}: (\d+) bytes$", text)
            self.limit(f"stack of {name}, bytes", found and found[0], "probe_stack_bytes")

    def board(self, text):
        self.stack(text)
        found = single(r"^stack verifyRoot: (\d+) bytes$", text)
        self.limit("stack of verifyRoot, bytes", found and found[0], "verify_stack_bytes")

        load = single(r"^verifyRoot: message (\d+) bytes, (\d+) objects, cycles min (\d+) max (\d+) mean (\d+)$", text)
        size, objects, least, most, mean = load or [None] * 5
        self.equal("message, bytes", size, self.load["message_bytes"])
        self.equal("objects", objects, self.load["objects"])
        clock, elapsed, runs = single(
            r"^cpu clock: (\d+) MHz \(cycles / system timer\), (\d+) us for (\d+) runs$", text) or [None] * 3
        self.equal("runs", runs, self.load["runs"])
        self.equal("CPU clock, MHz", clock, self.load["cpu_mhz"], CLOCK_TOLERANCE)

        # The mean by the system timer, true whatever the CPU clock is; a
        # single slow call shows only in the maximum of the cycle counter.
        average = -(-elapsed // runs) if runs else None  # rounded up
        self.limit("mean time of verifyRoot, us", average, "verify_mean_microseconds")
        self.limit("slowest verifyRoot, cycles", most, "verify_max_cycles")
        if load and not 0 < least <= mean <= most:
            self.line(False, f"cycles min {least} mean {mean} max {most} INVALID")


def check(kind, text):
    """Prints one line per measurement; True when everything is in order."""
    checker = Checker()
    {"code": checker.code, "stack": checker.stack, "board": checker.board}[kind](text)
    return checker.passed


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("code", "stack", "board"):
        sys.exit(__doc__)
    with open(sys.argv[2]) as source:
        sys.exit(0 if check(sys.argv[1], source.read()) else 1)
