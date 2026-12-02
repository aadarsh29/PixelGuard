"""Pixelate a photo with the golden model and save a before/after PNG.

Usage:  python model/demo.py photo.jpg [block]     (block = 8, 16 or 32; default 16)
"""
import sys

import cv2
import numpy as np

from golden import W, H, rgb888_to_planes, build_packet_mean, parse_packet_mean, render_mean

if len(sys.argv) < 2:
    sys.exit("usage: python model/demo.py photo.jpg [block]")
path = sys.argv[1]
block = int(sys.argv[2]) if len(sys.argv) > 2 else 16

bgr = cv2.imread(path)
if bgr is None:
    sys.exit(f"could not read {path}")
rgb = np.ascontiguousarray(cv2.resize(bgr, (W, H), interpolation=cv2.INTER_AREA)[..., ::-1])

pkt = build_packet_mean(*rgb888_to_planes(rgb), block=block)
_, _, words = parse_packet_mean(pkt)
small = render_mean(words)  # one pixel per block
big = np.repeat(np.repeat(small, block, axis=0), block, axis=1)

orig = rgb[: big.shape[0], : big.shape[1]]
out = np.ascontiguousarray(big[..., ::-1])  # back to BGR for OpenCV
cv2.imwrite(f"pixelated_{block}.png", out)
print(f"block={block}: packet {len(pkt)} bytes, grid {small.shape[1]}x{small.shape[0]}, saved pixelated_{block}.png")
