#!/usr/bin/env python3
"""Loads the ESP32-C6 probe image into RAM over USB and reads its report.

Runs on the host, standard library only (Python 3.9+): containers on macOS
cannot reach USB devices. Build first, then run, lending the port from Pult:

  sh Scripts/podman-test.sh esp32c6
  pult yield PORT -- python3 -I Scripts/esp32c6-run.py /dev/cu.usbmodemXXXX

Uses the ROM loader commands SYNC, GET_SECURITY_INFO, MEM_BEGIN, MEM_DATA and
MEM_END only. Nothing here can write flash: the next reset starts the
firmware that was on the board. Exit status 0 only for `FB-END PASS` within
the limits of Integration/MCU/esp32c6/budget.json.
"""
import fcntl, importlib.util, os, select, struct, sys, termios, time, tty

RAM = (0x40800000, 0x40820000)  # the region of link.ld
CHIP_ID = 13                    # ESP32-C6
SYNC, SECURITY_INFO = 0x08, 0x14
MEM_BEGIN, MEM_END, MEM_DATA = 0x05, 0x06, 0x07
BLOCK = 1024


class Failure(Exception):
    pass


def within_budget(report):
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "check-budget.py")
    spec = importlib.util.spec_from_file_location("check_budget", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.check("board", report)


def load_segments(path):
    """Entry point and [(address, bytes)] of a 32-bit little-endian RISC-V ELF."""
    elf = open(path, "rb").read()
    if elf[:6] != b"\x7fELF\x01\x01" or struct.unpack_from("<H", elf, 18)[0] != 243:
        raise Failure(f"{path}: not a 32-bit RISC-V ELF")
    entry, table = struct.unpack_from("<II", elf, 24)
    size, count = struct.unpack_from("<HH", elf, 42)
    segments = []
    for i in range(count):
        kind, offset, address, _, filesz, memsz = struct.unpack_from("<6I", elf, table + i * size)
        if kind != 1 or memsz == 0:
            continue
        if not (RAM[0] <= address and address + memsz <= RAM[1]):
            raise Failure(f"segment 0x{address:08x}+{memsz} outside the image's RAM")
        if filesz:
            data = elf[offset:offset + filesz]
            segments.append((address, data + b"\0" * (-len(data) % 4)))
    if not segments or not RAM[0] <= entry < RAM[1]:
        raise Failure("nothing to load")
    return entry, segments


class Board:
    def __init__(self, port):
        self.fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
        self.saved = termios.tcgetattr(self.fd)
        tty.setraw(self.fd)
        self.pending = b""

    def close(self):
        termios.tcsetattr(self.fd, termios.TCSANOW, self.saved)
        os.close(self.fd)

    def lines(self, dtr, rts):
        bits = struct.unpack("i", fcntl.ioctl(self.fd, termios.TIOCMGET, b"\0" * 4))[0]
        bits &= ~(termios.TIOCM_DTR | termios.TIOCM_RTS)
        bits |= (termios.TIOCM_DTR if dtr else 0) | (termios.TIOCM_RTS if rts else 0)
        fcntl.ioctl(self.fd, termios.TIOCMSET, struct.pack("i", bits))

    def read(self, timeout):
        if select.select([self.fd], [], [], timeout)[0]:
            try:
                return os.read(self.fd, 4096)
            except BlockingIOError:
                pass
        return b""

    def write(self, data):
        while data:
            if not select.select([], [self.fd], [], 5)[1]:
                raise Failure("the port does not accept data")
            data = data[os.write(self.fd, data):]

    def enter_loader(self):
        # USB Serial/JTAG: the download flag (DTR) first, then the reset (RTS).
        for dtr, rts, pause in ((0, 0, .1), (1, 0, .1), (1, 1, 0), (0, 1, .1), (0, 0, .3)):
            self.lines(dtr, rts)
            time.sleep(pause)
        banner, end = b"", time.time() + 3
        while b"waiting for download" not in banner:
            if time.time() > end:
                raise Failure(f"no ROM loader: {banner!r}")
            banner += self.read(.1)
        while self.read(.1):
            pass

    def command(self, op, data, checksum=0, timeout=3):
        packet = struct.pack("<BBHI", 0, op, len(data), checksum) + data
        self.write(b"\xc0" + packet.replace(b"\xdb", b"\xdb\xdd").replace(b"\xc0", b"\xdb\xdc") + b"\xc0")
        end = time.time() + timeout
        while time.time() < end:
            self.pending += self.read(.05)
            while b"\xc0" in self.pending:
                frame, self.pending = self.pending.split(b"\xc0", 1)
                frame = frame.replace(b"\xdb\xdc", b"\xc0").replace(b"\xdb\xdd", b"\xdb")
                if len(frame) < 10 or frame[0] != 1 or frame[1] != op:
                    continue
                # SYNC, MEM_*: status, error, two reserved bytes.
                if op != SECURITY_INFO and frame[8]:
                    raise Failure(f"command 0x{op:02x}: ROM error 0x{frame[9]:02x}")
                return frame[8:]
        return None

    def require(self, op, data, checksum=0):
        reply = self.command(op, data, checksum)
        if reply is None:
            raise Failure(f"command 0x{op:02x}: no reply")
        return reply


def run(board, entry, segments, seconds):
    board.enter_loader()
    if not any(board.command(SYNC, b"\x07\x07\x12\x20" + b"\x55" * 32, timeout=.5) for _ in range(8)):
        raise Failure("no answer to SYNC")
    time.sleep(.2)  # the ROM answers one SYNC several times
    while board.read(.1):
        pass
    board.pending = b""
    info = board.require(SECURITY_INFO, b"")
    chip = struct.unpack_from("<I", info, 12)[0] if len(info) >= 16 else None
    if chip != CHIP_ID:
        raise Failure(f"chip id {chip}, expected {CHIP_ID} (ESP32-C6)")

    for address, data in segments:
        blocks = (len(data) + BLOCK - 1) // BLOCK
        board.require(MEM_BEGIN, struct.pack("<4I", len(data), blocks, BLOCK, address))
        for i in range(blocks):
            part = data[i * BLOCK:(i + 1) * BLOCK]
            checksum = 0xEF
            for byte in part:
                checksum ^= byte
            board.require(MEM_DATA, struct.pack("<4I", len(part), i, 0, 0) + part, checksum)
        print(f"loaded {len(data)} bytes at 0x{address:08x}")
    print(f"starting at 0x{entry:08x}", flush=True)
    # The ROM may jump before its reply leaves the chip.
    board.command(MEM_END, struct.pack("<II", 0, entry), timeout=.3)

    text, end = board.pending, time.time() + seconds
    while time.time() < end:
        text += board.read(.1)
        begin = text.find(b"FB-BEGIN")
        stop = text.find(b"FB-END", max(begin, 0))
        if stop >= 0 and b"\n" in text[stop:]:
            report = text[max(begin, 0):text.index(b"\n", stop)].decode("ascii", "replace").replace("\r", "")
            print(report)
            return report.endswith("FB-END PASS") and begin >= 0 and within_budget(report)
    raise Failure(f"no complete report in {seconds} s: {text!r}")


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    image = sys.argv[2] if len(sys.argv) == 3 else "artifacts/esp32c6/probe-esp32c6/probe.elf"
    try:
        entry, segments = load_segments(image)
        board = Board(sys.argv[1])
        try:
            passed = run(board, entry, segments, 30)
        finally:
            board.close()
    except (Failure, OSError) as error:
        sys.exit(f"esp32c6: FAIL ({error})")
    print("esp32c6: PASS (real board)" if passed else "esp32c6: FAIL")
    sys.exit(0 if passed else 1)


main()
