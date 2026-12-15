#!/usr/bin/env python3
"""Tests of Scripts/check-budget.py: limits, missing and implausible values.

  python3 -I Scripts/test-check-budget.py
"""
import contextlib, importlib.util, io, os, unittest

path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "check-budget.py")
spec = importlib.util.spec_from_file_location("check_budget", path)
budget = importlib.util.module_from_spec(spec)
spec.loader.exec_module(budget)

SECTIONS = """
Sections:
Idx Name              Size     VMA      Type
  0                   00000000 00000000
  1 .text             00008240 40800000 TEXT
  2 .swift_modhash    00000030 40808240 DATA
  3 .data             00000094 40808270 DATA
  4 .bss              00000290 40808308 BSS
  5 .comment          000000db 00000000
"""
REPORT = """FB-BEGIN esp32c6 round 1
stack fb_probe: 800 bytes
stack fb_probe_large_struct: 2532 bytes
stack fb_probe_telemetry: 3312 bytes
corpus 0/0: 512 mutants, accepted 3, violations 0, digest 0xc8441eff ok
stack verifyRoot: 912 bytes
verifyRoot: message 536 bytes, 21 objects, cycles min 25976 max 25976 mean 25976
cpu clock: 159 MHz (cycles / system timer), 41589 us for 256 runs
FB-END PASS"""


class BudgetTests(unittest.TestCase):
    def verdict(self, kind, text, *changes):
        for old, new in changes:
            self.assertEqual(text.count(old), 1, old)
            text = text.replace(old, new)
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            passed = budget.check(kind, text)
        return passed, output.getvalue()

    def accepts(self, kind, text, *changes):
        passed, output = self.verdict(kind, text, *changes)
        self.assertTrue(passed, output)

    def rejects(self, kind, text, word, *changes):
        passed, output = self.verdict(kind, text, *changes)
        self.assertFalse(passed, output)
        self.assertIn(word, output)

    def test_real_measurements(self):
        self.accepts("board", REPORT)
        self.accepts("stack", REPORT)
        self.accepts("code", SECTIONS)
        self.assertIn("image in SRAM: 34200 bytes, 0x40800000...0x40808598", self.verdict("code", SECTIONS)[1])

    def test_code(self):
        self.accepts("code", SECTIONS, ("00008240 4", "0000a000 4"))
        self.rejects("code", SECTIONS, "EXCEEDED", ("00008240 4", "0000a001 4"))
        self.rejects("code", SECTIONS, "INVALID", ("00008240 4", "00000000 4"))
        self.rejects("code", SECTIONS, "MISSING", (" .text ", " .code "))
        self.rejects("code", "", "MISSING")
        line = "  1 .text             00008240 40800000 TEXT\n"
        self.rejects("code", SECTIONS, "MISSING", (line, line + line))

    def test_static_data(self):
        self.accepts("code", SECTIONS, ("00000290", "0000036c"))            # 148 + 876 = 1024
        self.rejects("code", SECTIONS, "EXCEEDED", ("00000290", "0000036d"))
        # An empty section is fine, a missing one is not.
        self.accepts("code", SECTIONS, ("00000290", "00000000"))
        self.accepts("code", SECTIONS, ("00000290", "00000000"), ("00000094", "00000000"))
        self.rejects("code", SECTIONS, "MISSING", ("  4 .bss ", "  4 .sbss"))
        self.rejects("code", SECTIONS, "MISSING", ("  3 .data ", "  3 .sdata"))

    def test_stack(self):
        for kind in ("stack", "board"):
            self.accepts(kind, REPORT, ("telemetry: 3312", "telemetry: 4096"))
            self.rejects(kind, REPORT, "EXCEEDED", ("telemetry: 3312", "telemetry: 4097"))
            self.rejects(kind, REPORT, "INVALID", ("telemetry: 3312", "telemetry: 0"))
            self.rejects(kind, REPORT, "MISSING", ("telemetry: 3312", "telemetry: -8"))
            self.rejects(kind, REPORT, "MISSING", ("stack fb_probe: 800 bytes\n", ""))
            self.rejects(kind, REPORT, "MISSING", ("stack fb_probe: 800 bytes\n", "stack fb_probe: 800 bytes\n" * 2))
            self.rejects(kind, "", "MISSING")
        self.accepts("board", REPORT, ("verifyRoot: 912", "verifyRoot: 1024"))
        self.rejects("board", REPORT, "EXCEEDED", ("verifyRoot: 912", "verifyRoot: 1025"))
        self.rejects("board", REPORT, "INVALID", ("verifyRoot: 912", "verifyRoot: 0"))
        self.rejects("board", REPORT, "MISSING", ("stack verifyRoot: 912 bytes\n", ""))

    def test_mean_time(self):
        self.accepts("board", REPORT, ("41589 us", "64000 us"))             # 250 us each
        self.rejects("board", REPORT, "EXCEEDED", ("41589 us", "64001 us"))
        self.rejects("board", REPORT, "INVALID", ("41589 us", "0 us"))
        self.rejects("board", REPORT, "MISSING", ("41589 us", "? us"))

    def test_slowest_call(self):
        # The mean stays fine; only the maximum shows the one slow call.
        self.accepts("board", REPORT, ("max 25976", "max 40000"))
        passed, output = self.verdict("board", REPORT, ("max 25976", "max 40001"))
        self.assertFalse(passed)
        self.assertIn("mean time of verifyRoot, us: 163 of 250 ok", output)
        self.assertIn("slowest verifyRoot, cycles: 40001 of 40000 EXCEEDED", output)
        self.rejects("board", REPORT, "INVALID", ("min 25976 max 25976 mean 25976", "min 0 max 0 mean 0"))
        self.rejects("board", REPORT, "INVALID", ("max 25976", "max 25975"))
        self.rejects("board", REPORT, "INVALID", ("min 25976", "min 0"))

    def test_reference_load(self):
        self.rejects("board", REPORT, "WRONG LOAD", ("message 536", "message 1"))
        self.rejects("board", REPORT, "WRONG LOAD", ("21 objects", "20 objects"))
        self.rejects("board", REPORT, "WRONG LOAD", ("21 objects, ", ""))
        self.rejects("board", REPORT, "WRONG LOAD", ("256 runs", "255 runs"))
        self.rejects("board", REPORT, "WRONG LOAD", ("256 runs", "0 runs"))
        # 40 000 cycles are 250 us only at 160 MHz.
        self.rejects("board", REPORT, "WRONG LOAD", ("159 MHz", "80 MHz"))
        self.rejects("board", REPORT, "WRONG LOAD", ("159 MHz", "240 MHz"))


if __name__ == "__main__":
    unittest.main()
