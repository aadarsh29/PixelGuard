"""Self-checks for the golden model. Run with:  python model/test_golden.py"""
import numpy as np

from golden import W, H, crc8, block_means, build_packet, parse_packet


def solid(r5, g6, b5):
    return (np.full((H, W), r5, np.int64),
            np.full((H, W), g6, np.int64),
            np.full((H, W), b5, np.int64))


def random_planes(seed):
    rng = np.random.default_rng(seed)
    return (rng.integers(0, 32, (H, W)),
            rng.integers(0, 64, (H, W)),
            rng.integers(0, 32, (H, W)))


def streaming_means(r5, g6, b5, block):
    """Pixel-by-pixel version in raster order, mirroring how the RTL accumulates.

    One running sum per block column. The first pixel of each block (first line
    of the block row AND first column of the block) overwrites the sum; every
    other pixel adds. At the end of the last line of a block row, the sums are
    shifted down by log2(area).
    """
    cols, rows = W // block, H // block
    shift = 2 * (block.bit_length() - 1)
    out = np.zeros((3, rows, cols), dtype=np.int64)
    acc = np.zeros((3, cols), dtype=np.int64)
    planes = (r5, g6, b5)
    for y in range(rows * block):
        for x in range(cols * block):
            c = x // block
            first = (y % block == 0) and (x % block == 0)
            for ch in range(3):
                p = int(planes[ch][y, x])
                acc[ch, c] = p if first else acc[ch, c] + p
        if y % block == block - 1:
            out[:, y // block, :] = acc >> shift
    return out[0], out[1], out[2]


def test_crc8_check_value():
    assert crc8(b"123456789") == 0xF4


def test_packet_lengths():
    planes = solid(0, 0, 0)
    for block, total in ((8, 604), (16, 154), (32, 39)):
        pkt = build_packet(*planes, block)
        assert len(pkt) == total, (block, len(pkt))
        assert pkt[:2] == bytes([0xA5, 0x5A])


def test_solid_white_and_black():
    for planes, expect in ((solid(31, 63, 31), 0), (solid(0, 0, 0), 15)):
        _, _, grid = parse_packet(build_packet(*planes, 16))
        assert (grid == expect).all()


def test_left_white_right_black_orientation():
    r5, g6, b5 = solid(31, 63, 31)
    r5[:, W // 2:] = 0
    g6[:, W // 2:] = 0
    b5[:, W // 2:] = 0
    _, _, grid = parse_packet(build_packet(r5, g6, b5, 16))
    assert grid.shape == (15, 20)
    assert (grid[:, :10] == 0).all() and (grid[:, 10:] == 15).all()


def test_streaming_matches_vectorized():
    planes = random_planes(1)
    for block in (8, 16, 32):
        fast = block_means(*planes, block)
        slow = streaming_means(*planes, block)
        for a, b in zip(fast, slow):
            assert np.array_equal(a, b), block


def test_roundtrip_and_counter_wrap():
    block, counter, grid = parse_packet(build_packet(*random_planes(2), 16, frame_counter=70))
    assert (block, counter) == (16, 70 & 0x3F)
    assert grid.shape == (15, 20)


def test_crc_catches_corruption():
    pkt = bytearray(build_packet(*random_planes(3), 16))
    pkt[10] ^= 0x01
    try:
        parse_packet(bytes(pkt))
    except ValueError:
        return
    raise AssertionError("corrupted packet was accepted")


if __name__ == "__main__":
    tests = [(n, f) for n, f in sorted(globals().items()) if n.startswith("test_")]
    for name, fn in tests:
        fn()
        print("ok  ", name)
    print(f"{len(tests)} tests passed")
