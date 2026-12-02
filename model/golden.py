"""Pixel Guard golden model.

Bit-exact reference for the FPGA pipeline: an RGB565 frame goes in, packet
bytes come out. Every RTL testbench is checked against this file.
"""
import numpy as np

W, H = 320, 240
SYNC = bytes([0xA5, 0x5A])

# DIP bits 1:0 -> block edge in pixels (code 3 is reserved)
BLOCK_SIZE = {0: 8, 1: 16, 2: 32}
CODE_FOR_BLOCK = {v: k for k, v in BLOCK_SIZE.items()}

# 16 palette entries, 8-bit RGB. The index is the position in this table.
# The Verilog palette ROM must use exactly these values in this order.
WOOL = np.array([
    (233, 236, 236),  # 0  white
    (240, 118, 19),   # 1  orange
    (189, 68, 179),   # 2  magenta
    (58, 175, 217),   # 3  light blue
    (248, 198, 39),   # 4  yellow
    (112, 185, 25),   # 5  lime
    (237, 141, 172),  # 6  pink
    (62, 68, 71),     # 7  gray
    (142, 142, 134),  # 8  light gray
    (21, 137, 145),   # 9  cyan
    (121, 42, 172),   # 10 purple
    (53, 57, 157),    # 11 blue
    (114, 71, 40),    # 12 brown
    (84, 109, 27),    # 13 green
    (161, 39, 34),    # 14 red
    (20, 21, 25),     # 15 black
], dtype=np.int64)


def rgb888_to_planes(img):
    """uint8 image (H, W, 3) -> (r5, g6, b5) integer planes, as RGB565 would hold."""
    img = img.astype(np.int64)
    return img[..., 0] >> 3, img[..., 1] >> 2, img[..., 2] >> 3


def rgb565_to_planes(words):
    """uint16 array (H, W) of RGB565 words -> (r5, g6, b5) planes."""
    words = words.astype(np.int64)
    return (words >> 11) & 0x1F, (words >> 5) & 0x3F, words & 0x1F


def crc8(data, poly=0x07, init=0x00):
    """CRC-8, polynomial 0x07, no reflection, no final xor."""
    crc = init
    for byte in data:
        crc ^= byte
        for _ in range(8):
            if crc & 0x80:
                crc = ((crc << 1) ^ poly) & 0xFF
            else:
                crc = (crc << 1) & 0xFF
    return crc


def block_means(r5, g6, b5, block):
    """Per-channel block means: sum the block, then shift right by log2(area).

    Returns three (rows, cols) arrays. Rows that do not fill a whole block
    (the bottom 16 rows at block=32) are ignored.
    """
    cols, rows = W // block, H // block
    shift = 2 * (block.bit_length() - 1)  # log2(block * block)
    out = []
    for plane in (r5, g6, b5):
        p = plane[: rows * block, : cols * block].astype(np.int64)
        sums = p.reshape(rows, block, cols, block).sum(axis=(1, 3))
        out.append(sums >> shift)
    return out


def expand8(r5, g6, b5):
    """Widen 5/6/5-bit channels to 8 bits by bit replication."""
    r = (r5 << 3) | (r5 >> 2)
    g = (g6 << 2) | (g6 >> 4)
    b = (b5 << 3) | (b5 >> 2)
    return np.stack([r, g, b], axis=-1)


def quantize(rgb8):
    """Nearest wool color by L1 distance. Ties go to the lower index."""
    flat = rgb8.reshape(-1, 1, 3)
    dist = np.abs(flat - WOOL[None, :, :]).sum(axis=2)  # (N, 16)
    return dist.argmin(axis=1).astype(np.uint8)  # argmin returns the first minimum


def pack_nibbles(idx):
    """Two 4-bit indices per byte, high nibble first, row-major order."""
    idx = idx.astype(np.uint16)
    assert idx.size % 2 == 0
    return ((idx[0::2] << 4) | idx[1::2]).astype(np.uint8).tobytes()


def build_packet(r5, g6, b5, block=16, frame_counter=0):
    """sync(2) + flags(1) + payload + crc8(1). CRC covers flags and payload."""
    code = CODE_FOR_BLOCK[block]
    means = block_means(r5, g6, b5, block)
    idx = quantize(expand8(*means))
    flags = (code << 6) | (frame_counter & 0x3F)
    body = bytes([flags]) + pack_nibbles(idx)
    return SYNC + body + bytes([crc8(body)])


def parse_packet(pkt):
    """Validate a packet. Returns (block, frame_counter, grid of palette indices)."""
    if pkt[:2] != SYNC:
        raise ValueError("bad sync")
    body, crc = pkt[2:-1], pkt[-1]
    if crc8(body) != crc:
        raise ValueError("bad crc")
    flags = body[0]
    block = BLOCK_SIZE.get(flags >> 6)
    if block is None:
        raise ValueError("reserved block-size code")
    payload = np.frombuffer(body[1:], dtype=np.uint8)
    nib = np.empty(payload.size * 2, dtype=np.uint8)
    nib[0::2] = payload >> 4
    nib[1::2] = payload & 0x0F
    rows, cols = H // block, W // block
    if nib.size != rows * cols:
        raise ValueError("bad payload length")
    return block, flags & 0x3F, nib.reshape(rows, cols)


# ---------------------------------------------------------------------------
# CURRENT packet format: each block's mean color, no palette.
# Payload = one 16-bit RGB565 word per block (high byte first), row-major.
# The wool-palette functions above are kept for the stretch goal.
# ---------------------------------------------------------------------------

def build_packet_mean(r5, g6, b5, block=16, frame_counter=0):
    """sync(2) + flags(1) + payload (2 bytes per block) + crc8(1)."""
    code = CODE_FOR_BLOCK[block]
    mr, mg, mb = block_means(r5, g6, b5, block)
    words = ((mr << 11) | (mg << 5) | mb).astype(np.uint16)
    payload = words.astype(">u2").tobytes()  # big-endian: high byte first
    flags = (code << 6) | (frame_counter & 0x3F)
    body = bytes([flags]) + payload
    return SYNC + body + bytes([crc8(body)])


def parse_packet_mean(pkt):
    """Validate a mean-color packet. Returns (block, frame_counter, RGB565 words)."""
    if pkt[:2] != SYNC:
        raise ValueError("bad sync")
    body, crc = pkt[2:-1], pkt[-1]
    if crc8(body) != crc:
        raise ValueError("bad crc")
    flags = body[0]
    block = BLOCK_SIZE.get(flags >> 6)
    if block is None:
        raise ValueError("reserved block-size code")
    rows, cols = H // block, W // block
    payload = body[1:]
    if len(payload) != rows * cols * 2:
        raise ValueError("bad payload length")
    words = np.frombuffer(payload, dtype=">u2").astype(np.int64).reshape(rows, cols)
    return block, flags & 0x3F, words


def render_mean(words):
    """(rows, cols) RGB565 words -> (rows, cols, 3) uint8 image, one pixel per block."""
    r5, g6, b5 = (words >> 11) & 0x1F, (words >> 5) & 0x3F, words & 0x1F
    return expand8(r5, g6, b5).astype(np.uint8)
