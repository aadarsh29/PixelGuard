# Pixel Guard

A hardware-enforced privacy webcam built on an FPGA and a microcontroller.

Raw camera pixels go straight into an FPGA, which averages the image into a coarse grid of blocks, snaps each block to one of 16 wool colors, and sends only that grid to the laptop over a narrow serial link. The host renders the blocks as textured tiles and presents the result to Zoom, Meet, or Teams as an ordinary webcam. An ESP32 can optionally carry the data wirelessly.

The host never sees raw frames, so nothing running on the laptop can recover detail that was never transmitted.

**Platform:** Alchitry Cu (iCE40 HX8K) + OV7670 + ESP32 | **Status:** design v0.1, nothing built yet

## How much data leaves the trust boundary

| | Raw camera stream | Host receives (default 16x16 blocks) |
|---|---|---|
| Frame content | 320x240 RGB565 | 20x15 blocks, 4-bit palette index each |
| Bytes per frame | 153,600 | 154 (150 payload + 4 framing) |
| Rate at ~15 fps | ~2.3 MB/s | ~2.3 KB/s |

Leakage is bounded and measured, not zero. See the privacy evaluation plan in `docs/`.

## Architecture

```
OV7670 --raw RGB565--> [ FPGA: pixelate + quantize ] --UART 154 B/frame--> Host (USB serial)
                                                                      \--> ESP32 --Wi-Fi--> Host
Host: parse + CRC check + render tiles --> virtual camera --> Zoom / Meet / Teams
```

FPGA modules: `cam_capture`, `block_accum`, `block_flush`, `blockbuf`, `palette_quant`, `frame_packer`, `uart_tx`, `sccb_master`, `xclk_gen`, `ctrl`. Single 100 MHz clock domain; PCLK is sampled as data.

## Packet format

| Offset | Field | Value |
|---|---|---|
| 0 | Sync 1 | `0xA5` |
| 1 | Sync 2 | `0x5A` |
| 2 | Flags | bits 7:6 block-size code, bits 5:0 frame counter |
| 3..152 | Payload | 300 palette indices, 4 bits each, row-major, high nibble first |
| 153 | CRC-8 | poly `0x07` over bytes 2..152 |

## Repo layout

| Path | Contents |
|---|---|
| `rtl/` | Verilog for the FPGA design |
| `tb/` | Self-checking testbenches (Icarus Verilog / GTKWave) |
| `model/` | Python golden model, bit-exact against the RTL |
| `host/` | Python renderer, CRC check, virtual camera output |
| `fw/esp32/` | ESP32 transport firmware |
| `eval/` | Privacy evaluation (ArcFace / InsightFace, baselines) |
| `constraints/` | Pin constraints for the Alchitry Cu |
| `docs/` | Design document and notes |

## Toolchain

Yosys, nextpnr-ice40, icepack, Icarus Verilog, GTKWave, Alchitry Loader, ESP-IDF or Arduino-ESP32. Host: Python 3 with pyserial, numpy, opencv-python, pyvirtualcam, onnxruntime.

## Build plan

1. Module testbenches matching the Python golden model
2. Synthesis and place-and-route (target under 25% of logic cells, 100 MHz)
3. Test-pattern mode to the host renderer over serial
4. Real camera: SCCB init, capture, serial dump
5. Virtual camera into Zoom / Meet (15 fps or better)
6. Privacy experiment and attack demo; choose default block size from data
7. DIP switches, LEDs, ESP32 link
8. Stretch: 30 fps, FPGA-side hysteresis, UVC on ESP32-S3

## Non-goals

Audio protection, defeating an adversary who already knows the subject, and replacing consent or policy controls.
