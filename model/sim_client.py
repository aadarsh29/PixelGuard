"""Drive the Verilated Pixel Guard core from Python.

  python model/sim_client.py selftest          # random frames, all 3 block sizes, vs golden model
  python model/sim_client.py image photo.jpg [block]   # pixelate a photo through the real Verilog
  python model/sim_client.py bench [block]     # how many frames per second does the simulation manage?

Needs the simulator built first:  make sim
"""
import os
import struct
import subprocess
import sys
import time

import numpy as np

from golden import (W, H, BLOCK_SIZE, rgb888_to_planes, build_packet_mean,
                    parse_packet_mean, render_mean)

SIM = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build", "vsim", "pg_sim")
CODE = {b: c for c, b in BLOCK_SIZE.items()}


class SimCore:
    """The Verilog core running as a child process."""

    def __init__(self):
        if not os.path.exists(SIM):
            sys.exit("simulator not built: run  make sim")
        self.p = subprocess.Popen([SIM], stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def frame(self, r5, g6, b5, block):
        """One frame in (5/6/5-bit planes), one packet (bytes) out."""
        words = ((r5 << 11) | (g6 << 5) | b5).astype("<u2")
        self.p.stdin.write(bytes([CODE[block]]) + words.tobytes())
        self.p.stdin.flush()
        n = struct.unpack("<I", self._read(4))[0]
        return self._read(n)

    def _read(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.p.stdout.read(n - len(buf))
            if not chunk:
                sys.exit("simulator exited early")
            buf += chunk
        return buf

    def close(self):
        self.p.stdin.close()
        self.p.wait()


def selftest():
    rng = np.random.default_rng(99)
    core = SimCore()
    count = 0
    bad = 0
    for block in (8, 16, 32, 16, 8, 32):
        r5 = rng.integers(0, 32, (H, W)); g6 = rng.integers(0, 64, (H, W)); b5 = rng.integers(0, 32, (H, W))
        want = build_packet_mean(r5, g6, b5, block=block, frame_counter=count % 64)
        got = core.frame(r5, g6, b5, block)
        ok = got == want
        bad += not ok
        print(f"{'PASS' if ok else 'FAIL'}: {block}x{block} frame {count}: {len(got)} bytes "
              f"(expected {len(want)})")
        count += 1
    core.close()
    print("----")
    print("ALL PASS: simulator matches the golden model" if not bad else f"{bad} FAILED")


def load_rgb(path):
    import cv2
    bgr = cv2.imread(path)
    if bgr is None:
        sys.exit(f"could not read {path}")
    return np.ascontiguousarray(cv2.resize(bgr, (W, H), interpolation=cv2.INTER_AREA)[..., ::-1])


def image(path, block):
    import cv2
    rgb = load_rgb(path)
    core = SimCore()
    t = time.time()
    pkt = core.frame(*rgb888_to_planes(rgb), block)
    dt = time.time() - t
    core.close()
    _, _, words = parse_packet_mean(pkt)
    small = render_mean(words)
    big = np.repeat(np.repeat(small, block, axis=0), block, axis=1)
    orig = rgb[: big.shape[0], : big.shape[1]]
    out = np.ascontiguousarray(np.hstack([orig, big])[..., ::-1])
    name = f"verilog_{block}.png"
    cv2.imwrite(name, out)
    print(f"block={block}: {len(pkt)} byte packet from the Verilog in {dt:.2f}s, saved {name}")


def bench(block):
    rng = np.random.default_rng(5)
    r5 = rng.integers(0, 32, (H, W)); g6 = rng.integers(0, 64, (H, W)); b5 = rng.integers(0, 32, (H, W))
    core = SimCore()
    core.frame(r5, g6, b5, block)  # warm up
    n = 30
    t = time.time()
    for _ in range(n):
        core.frame(r5, g6, b5, block)
    dt = time.time() - t
    core.close()
    print(f"{block}x{block}: {n} frames in {dt:.2f}s = {n / dt:.1f} frames per second")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "selftest":
        selftest()
    elif cmd == "image" and len(sys.argv) > 2:
        image(sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 16)
    elif cmd == "bench":
        bench(int(sys.argv[2]) if len(sys.argv) > 2 else 16)
    else:
        sys.exit(__doc__)
