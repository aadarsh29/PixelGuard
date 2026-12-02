"""Checks for the current (no-palette) packet format. Run:  python model/test_mean.py"""
import numpy as np

from golden import W, H, block_means, build_packet_mean, parse_packet_mean, render_mean
from test_golden import solid, random_planes


def test_packet_lengths():
    for block, total in ((8, 2404), (16, 604), (32, 144)):
        pkt = build_packet_mean(*solid(0, 0, 0), block)
        assert len(pkt) == total, (block, len(pkt))
        assert pkt[:2] == bytes([0xA5, 0x5A])


def test_solid_white_and_black():
    _, _, white = parse_packet_mean(build_packet_mean(*solid(31, 63, 31), 16))
    _, _, black = parse_packet_mean(build_packet_mean(*solid(0, 0, 0), 16))
    assert (white == 0xFFFF).all()
    assert (black == 0x0000).all()


def test_known_color_word():
    _, _, words = parse_packet_mean(build_packet_mean(*solid(10, 20, 5), 16))
    assert (words == ((10 << 11) | (20 << 5) | 5)).all()


def test_left_white_right_black_orientation():
    r5, g6, b5 = solid(31, 63, 31)
    r5[:, W // 2:] = 0
    g6[:, W // 2:] = 0
    b5[:, W // 2:] = 0
    _, _, words = parse_packet_mean(build_packet_mean(r5, g6, b5, 16))
    assert words.shape == (15, 20)
    assert (words[:, :10] == 0xFFFF).all() and (words[:, 10:] == 0).all()


def test_words_match_block_means():
    planes = random_planes(4)
    for block in (8, 16, 32):
        _, _, words = parse_packet_mean(build_packet_mean(*planes, block))
        mr, mg, mb = block_means(*planes, block)
        assert np.array_equal(words, (mr << 11) | (mg << 5) | mb), block


def test_roundtrip_and_counter_wrap():
    block, counter, words = parse_packet_mean(
        build_packet_mean(*random_planes(5), 32, frame_counter=70))
    assert (block, counter) == (32, 70 & 0x3F)
    assert words.shape == (7, 10)


def test_crc_catches_corruption():
    pkt = bytearray(build_packet_mean(*random_planes(6), 16))
    pkt[100] ^= 0x01
    try:
        parse_packet_mean(bytes(pkt))
    except ValueError:
        return
    raise AssertionError("corrupted packet was accepted")


def test_render_expands_to_8_bits():
    img = render_mean(np.array([[0xFFFF, 0x0000]]))
    assert img.shape == (1, 2, 3)
    assert (img[0, 0] == 255).all() and (img[0, 1] == 0).all()


if __name__ == "__main__":
    tests = [(n, f) for n, f in sorted(globals().items()) if n.startswith("test_")]
    for name, fn in tests:
        fn()
        print("ok  ", name)
    print(f"{len(tests)} tests passed")
