"""Export test vectors from the golden model for the Verilog testbenches.

Writes generated files into tb/vectors/ (these are not committed to git).
Run:  python model/export_vectors.py     (or:  make vectors)
"""
import os

import numpy as np

from golden import W, H, BLOCK_SIZE, crc8, block_means, build_packet_mean

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tb", "vectors")


def write_hex(name, values, width):
    """One hex value per line, `width` digits each (readable with $readmemh)."""
    path = os.path.join(OUT, name)
    with open(path, "w") as f:
        for v in values:
            f.write(f"{int(v):0{width}x}\n")
    print(f"wrote tb/vectors/{name}  ({len(values)} lines)")


def export_crc_vectors():
    """Each vector: length byte, data bytes, expected crc. A 00 length ends the file."""
    rng = np.random.default_rng(1234)
    messages = [b"123456789"]  # the standard CRC-8 check string, expected 0xF4
    for _ in range(200):
        n = int(rng.integers(1, 65))
        messages.append(bytes(rng.integers(0, 256, n, dtype=np.uint8)))
    values = []
    for m in messages:
        values += [len(m)] + list(m) + [crc8(m)]
    values.append(0)  # terminator
    write_hex("crc8_vectors.hex", values, 2)


def test_frames():
    """Named 320x240 test frames as (r5, g6, b5) planes."""
    x = np.tile(np.arange(W), (H, 1))
    y = np.tile(np.arange(H)[:, None], (1, W))
    check = ((x // 8 + y // 8) % 2).astype(bool)
    rng = np.random.default_rng(7)
    return {
        "white": (np.full((H, W), 31), np.full((H, W), 63), np.full((H, W), 31)),
        "black": tuple(np.zeros((H, W), dtype=np.int64) for _ in range(3)),
        "gradient": (x * 31 // (W - 1), y * 63 // (H - 1), (x + y) * 31 // (W + H - 2)),
        "checker": (np.where(check, 31, 0), np.where(check, 63, 0), np.where(check, 31, 0)),
        "random": (rng.integers(0, 32, (H, W)),
                   rng.integers(0, 64, (H, W)),
                   rng.integers(0, 32, (H, W))),
    }


def export_frames():
    """frame_<name>.hex: one RGB565 word per line, row-major (76,800 lines).
    packet_<name>_<block>.hex: the expected packet bytes, one per line.
    means_<name>_<block>.hex: each block's average color (RGB565), row-major.
    packet_random_<block>_ctr45.hex: same as the random packet, frame counter 45."""
    for name, (r5, g6, b5) in test_frames().items():
        words = (r5 << 11) | (g6 << 5) | b5
        write_hex(f"frame_{name}.hex", words.flatten(), 4)
        for block in BLOCK_SIZE.values():
            pkt = build_packet_mean(r5, g6, b5, block=block, frame_counter=0)
            write_hex(f"packet_{name}_{block}.hex", list(pkt), 2)

            mr, mg, mb = block_means(r5, g6, b5, block)
            mwords = (mr << 11) | (mg << 5) | mb
            write_hex(f"means_{name}_{block}.hex", mwords.flatten(), 4)

            for ctr in (1, 2):
                pkt = build_packet_mean(r5, g6, b5, block=block, frame_counter=ctr)
                write_hex(f"packet_{name}_{block}_ctr{ctr}.hex", list(pkt), 2)

            if name == "random":
                pkt = build_packet_mean(r5, g6, b5, block=block, frame_counter=45)
                write_hex(f"packet_{name}_{block}_ctr45.hex", list(pkt), 2)


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    export_crc_vectors()
    export_frames()
