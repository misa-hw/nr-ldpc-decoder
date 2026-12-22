"""Register access to the decoder over the USB serial port, and the software twin."""
import ctypes
import glob
import time
from pathlib import Path

import serial

ROOT = Path(__file__).resolve().parent.parent.parent
K, Z = 8448, 384
N_MOTHER, N_SENT = 27 * Z, 25 * Z


class Board:
    def __init__(self, port=None):
        ports = [port] if port else sorted(glob.glob("/dev/serial/by-id/*1a86*")) or ["/dev/ttyUSB0"]
        self.s = serial.Serial(ports[0], 1_000_000, timeout=1.0)
        self.s.reset_input_buffer()
        if self.rd(0) != 0x4E524C44:
            raise RuntimeError("decoder not found, load the bitstream with 'make prog'")
        v = self.rd(1)
        self.lanes, self.frames_in_flight = v & 255, v >> 8 & 255
        v = self.rd(7)
        self.build = f"{v & 0xFFFFFFF:07x}{' with local changes' if v >> 31 else ''}"

    def rd(self, a):
        self.s.write(bytes([ord("R"), a]))
        b = self.s.read(4)
        if len(b) != 4:
            raise TimeoutError(f"no answer reading register {a:#x}")
        return int.from_bytes(b, "big")

    def wr(self, a, v):
        self.s.write(bytes([ord("W"), a]) + int(v & 0xFFFFFFFF).to_bytes(4, "big"))
        if self.s.read(1) != b"K":
            raise TimeoutError(f"no answer writing register {a:#x}")

    def rd64(self, a):
        return self.rd(a) | self.rd(a + 1) << 32

    @property
    def clock_hz(self):
        return self.rd(0x1A) * 10

    def sensors(self):
        t = self.rd(0x80) / 65536 * 503.975 - 273.15
        return t, self.rd(0x81) / 65536 * 3.0

    def voltage_range(self, clear=False):
        """Lowest and highest core voltage since the last clear."""
        v = self.rd(0x83)
        if clear:
            self.wr(0x83, 0)
        return (v & 0xFFFF) / 65536 * 3.0, (v >> 16) / 65536 * 3.0

    def set_limit(self, celsius):
        """Above this temperature the chip stops its decoder clock (85 C at most)."""
        self.wr(0x82, round((celsius + 273.15) / 503.975 * 65536))

    def cool_down(self, celsius, timeout=300):
        """Wait, clock gated, until the die is below the given temperature."""
        t0 = time.time()
        while self.sensors()[0] > celsius and time.time() - t0 < timeout:
            time.sleep(0.5)
        return self.sensors()[0]

    def start(self, table, iters=10, seed=1, frames=0, early=False):
        self.stop()
        for i, v in enumerate(table):
            self.wr(0x40 + i, v)
        self.wr(3, iters | early << 8)
        self.wr(4, seed)
        self.wr(5, frames)
        self.wr(2, 1)

    def stop(self):
        self.wr(2, 2)
        while self.busy():
            time.sleep(0.001)

    def busy(self):
        return bool(self.rd(2) & 1)

    def stats(self):
        self.wr(6, 0)
        return dict(frames=self.rd(0x10), frame_err=self.rd(0x11), bit_err=self.rd64(0x12),
                    raw_err=self.rd64(0x14), cycles=self.rd64(0x16), paused=self.rd64(0x1B), iters=self.rd64(0x1D), sig=self.rd64(0x18))

    def measure(self, table, iters, seconds, seed=1, early=False):
        """Counters between two snapshots at full speed, after the clock has ramped up."""
        self.start(table, iters, seed, 0, early)
        time.sleep(0.02)
        self.voltage_range(clear=True)
        volts = []
        a = self.stats()
        t0 = time.time()
        while time.time() - t0 < seconds:
            volts.append(self.sensors()[1])
        b = self.stats()
        steady = self.voltage_range()
        self.stop()
        d = {k: b[k] - a[k] for k in b if k != "sig"}
        d["volts"] = (sum(volts) / len(volts), *steady)
        return d

    def run(self, table, iters, seed, frames, early=False, timeout=3600):
        self.start(table, iters, seed, frames, early)
        t = time.time()
        while self.busy():
            if time.time() - t > timeout:
                raise TimeoutError("run did not finish")
            time.sleep(0.01)
        return self.stats()


class Model:
    def __init__(self):
        lib = self.lib = ctypes.CDLL(str(ROOT / "build/libnr.so"))
        lib.nr_cpu_speed.restype = ctypes.c_double
        lib.nr_cpu_speed.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_double]
        lib.nr_table.argtypes = [ctypes.c_double, ctypes.c_void_p]
        lib.nr_run.argtypes = [ctypes.c_int, ctypes.c_uint32, ctypes.c_int, ctypes.c_int, ctypes.c_void_p,
                               ctypes.c_uint64, ctypes.c_void_p]
        if lib.nr_init(str(ROOT / "model/bg1_z384.txt").encode()):
            raise RuntimeError("cannot read the base graph")

    def table(self, ebn0):
        t = (ctypes.c_uint32 * 16)()
        self.lib.nr_table(ebn0, t)
        return list(t)

    def run(self, lanes, seed, iters, table, frames, early=False):
        o = (ctypes.c_uint64 * 6)()
        self.lib.nr_run(lanes, seed, iters, early, (ctypes.c_uint32 * 16)(*table), frames, o)
        return dict(frames=o[0], frame_err=o[1], bit_err=o[2], raw_err=o[3], sig=o[4], iters=o[5])

    def cpu_speed(self, iters, threads, seconds, early=False):
        return self.lib.nr_cpu_speed(iters, early, threads, seconds)
