// Verilator harness: runs the real Verilog (pg_core) as a program.
//
// Talks over stdin/stdout, so any program can drive it:
//   in : 1 byte block-size code (0, 1 or 2), then 320*240 pixels as RGB565,
//        2 bytes each, little-endian, row by row
//   out: 4-byte little-endian length N, then N packet bytes
//        (N = 0 means the core skipped the frame, which should never happen here)
// Repeats until stdin closes.
#include <cstdint>
#include <cstdio>
#include <vector>

#include "Vpg_core.h"
#include "verilated.h"

static const int W = 320, H = 240;
static Vpg_core* top;
static std::vector<uint8_t> got;   // packet bytes collected from the core
static uint64_t ticks = 0;

// One full clock cycle. The core's byte output is read just before the rising
// edge, because that is the moment a byte is handed over (valid and ready high).
static void tick() {
    top->clk = 0;
    top->eval();
    if (top->out_valid && top->out_ready) got.push_back(top->out_data);
    top->clk = 1;
    top->eval();
    ticks++;
}

static bool read_exact(void* p, size_t n) { return fread(p, 1, n, stdin) == n; }

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vpg_core;
    top->pix_valid = 0;
    top->pix_x = 0;
    top->pix_y = 0;
    top->pix_data = 0;
    top->size_code = 1;
    top->out_ready = 1;          // the receiver is always ready (a UART would be slower)
    for (int i = 0; i < 10; i++) tick();

    static const int PKT_LEN[3] = {2404, 604, 144};
    std::vector<uint8_t> raw(W * H * 2);
    uint8_t code;

    while (read_exact(&code, 1)) {
        if (code > 2 || !read_exact(raw.data(), raw.size())) break;
        got.clear();
        top->size_code = code;
        for (int y = 0; y < H; y++) {
            for (int x = 0; x < W; x++) {
                int i = (y * W + x) * 2;
                top->pix_valid = 1;
                top->pix_x = x;
                top->pix_y = y;
                top->pix_data = raw[i] | (raw[i + 1] << 8);
                tick();
            }
        }
        top->pix_valid = 0;
        // Gap after the frame, then let the packer send the whole packet.
        int limit = 200000;
        while ((int)got.size() < PKT_LEN[code] && limit-- > 0) tick();
        for (int i = 0; i < 20; i++) tick();   // let busy settle before the next frame

        uint32_t n = (uint32_t)got.size();
        uint8_t hdr[4] = {(uint8_t)n, (uint8_t)(n >> 8), (uint8_t)(n >> 16), (uint8_t)(n >> 24)};
        fwrite(hdr, 1, 4, stdout);
        fwrite(got.data(), 1, got.size(), stdout);
        fflush(stdout);
    }
    top->final();
    delete top;
    return 0;
}
