`timescale 1ns/1ps

// Block averager: turns a stream of pixels into one average color per block.
//
// Pixels arrive one at a time with their position, in the order the camera
// sends them (left to right, top to bottom). For every block the module adds up
// the red, green and blue values of all its pixels and divides by the number of
// pixels (a right shift, because the block area is a power of two). The result
// is one RGB565 word per block, written to a block memory in row-major order.
//
// How the adding is organised (BS = block size, 8, 16 or 32):
//   * A running total for the BS pixels of one row inside one block (a "segment").
//   * When a segment ends, it is added to a per-column total kept in a small
//     memory (sum_*_mem), one slot per block column.
//   * On the last row of a block, the column total is divided and written out
//     as the block's average instead of being stored.
// This gives exactly the same sums as the Python golden model (streaming_means).
//
// To keep each clock tick short, the work is split into stations (a pipeline):
//   stage 1: work out where the pixel sits in its block, and register the answer
//   stage 2: add the pixel to the running total of its segment
//   then, when a segment ends: read the column total (S_RD), add (S_ADD),
//   and on the last row of a block divide and write it out (S_OUT).
//
// Requirements on the pixel stream:
//   * Pixels of a frame arrive in raster order, once each, starting at x=0, y=0.
//   * At least 6 clock cycles between the last pixel of one frame and the first
//     pixel of the next (a real camera has far more).
//   * Any pixel rate up to one pixel per clock is fine.
//
// Per-frame settings are sampled on the first pixel of a frame (x=0, y=0):
//   size_code : 0 -> 8x8, 1 -> 16x16, 2 -> 32x32 (3 is reserved: frame skipped)
//   buf_free  : if low, the whole frame is skipped, so the block memory is never
//               overwritten while a packet is still being sent from it
// Changing the inputs in the middle of a frame has no effect on that frame.
module block_avg (
    input  wire        clk,
    input  wire        pix_valid,
    input  wire [8:0]  pix_x,        // 0..319
    input  wire [7:0]  pix_y,        // 0..239
    input  wire [15:0] pix_data,     // RGB565
    input  wire [1:0]  size_code,
    input  wire        buf_free,
    output wire [1:0]  frame_size,   // size code of the frame being stored
    output wire        buf_we,       // block memory write port
    output wire [10:0] buf_waddr,
    output wire [15:0] buf_wdata,
    output wire        frame_done    // one-clock pulse after the last block of a frame is stored
);

    localparam [1:0] S_IDLE = 2'd0,   // nothing pending
                     S_RD   = 2'd1,   // waiting for the sum memory to answer
                     S_ADD  = 2'd2,   // add the segment to the column total
                     S_OUT  = 2'd3;   // divide and write out the finished block

    // ---- settings latched at the start of each frame ----
    reg [1:0]  size_q  = 2'd1;
    reg        enabled = 1'b0;
    reg [10:0] wr_addr = 11'd0;       // next block memory address (blocks finish in row-major order)

    // ---- geometry for the current block size ----
    wire [4:0]  mask     = (size_q == 2'd0) ? 5'd7  : (size_q == 2'd1) ? 5'd15 : 5'd31;
    wire [2:0]  lg       = (size_q == 2'd0) ? 3'd3  : (size_q == 2'd1) ? 3'd4  : 3'd5;
    wire [3:0]  shift    = {lg, 1'b0};                       // log2 of the block area: 6, 8 or 10
    wire [10:0] last_idx = (size_q == 2'd0) ? 11'd1199 :
                           (size_q == 2'd1) ? 11'd299  : 11'd69;

    // ---- stage 1: where does this pixel sit inside its block? ----
    wire [4:0] x_in_blk = pix_x[4:0] & mask;
    wire [4:0] y_in_blk = pix_y[4:0] & mask;
    wire       x_first  = (x_in_blk == 5'd0);
    wire       x_last   = (x_in_blk == mask);
    wire [8:0] col_w    = pix_x >> lg;
    wire [5:0] col      = col_w[5:0];

    // ---- is this pixel used? ----
    wire frame_first = pix_valid && (pix_x == 9'd0) && (pix_y == 8'd0);
    wire en_now      = frame_first ? (buf_free && (size_code != 2'd3)) : enabled;
    wire y_ok        = (size_q == 2'd2) ? (pix_y < 8'd224) : 1'b1;   // 240 rows hold only 7 blocks of 32
    wire take_px     = pix_valid && en_now && y_ok;

    // The answers are registered here, so the adder in stage 2 starts from flip-flops.
    reg        p_valid     = 1'b0;
    reg [15:0] p_data      = 16'd0;
    reg        p_first     = 1'b0;    // first pixel of a segment
    reg        p_last      = 1'b0;    // last pixel of a segment
    reg [5:0]  p_col       = 6'd0;
    reg        p_row_first = 1'b0;    // first row of the block
    reg        p_row_last  = 1'b0;    // last row of the block

    always @(posedge clk) begin
        p_valid     <= take_px;
        p_data      <= pix_data;
        p_first     <= x_first;
        p_last      <= x_last;
        p_col       <= col;
        p_row_first <= (y_in_blk == 5'd0);
        p_row_last  <= (y_in_blk == mask);
    end

    // ---- stage 2: running total for the current row of the current block ----
    reg [15:0] seg_r = 16'd0, seg_g = 16'd0, seg_b = 16'd0;
    wire [15:0] n_r = (p_first ? 16'd0 : seg_r) + {11'd0, p_data[15:11]};
    wire [15:0] n_g = (p_first ? 16'd0 : seg_g) + {10'd0, p_data[10:5]};
    wire [15:0] n_b = (p_first ? 16'd0 : seg_b) + {11'd0, p_data[4:0]};

    // ---- a finished segment waiting to be added to its column total ----
    reg [1:0]  state = S_IDLE;
    reg [15:0] tot_r = 16'd0, tot_g = 16'd0, tot_b = 16'd0;
    reg [5:0]  c_r         = 6'd0;
    reg        first_row_r = 1'b0;
    reg        last_row_r  = 1'b0;
    reg        done_r      = 1'b0;

    // ---- per-column totals from the rows above ----
    reg [15:0] sum_r_mem [0:63];
    reg [15:0] sum_g_mem [0:63];
    reg [15:0] sum_b_mem [0:63];
    reg [15:0] rd_r, rd_g, rd_b;

    wire [15:0] tr = (first_row_r ? 16'd0 : rd_r) + tot_r;
    wire [15:0] tg = (first_row_r ? 16'd0 : rd_g) + tot_g;
    wire [15:0] tb = (first_row_r ? 16'd0 : rd_b) + tot_b;

    // The finished column totals of a block's last row, held for the divide.
    reg [15:0] fin_r = 16'd0, fin_g = 16'd0, fin_b = 16'd0;
    wire [15:0] mr = fin_r >> shift;
    wire [15:0] mg = fin_g >> shift;
    wire [15:0] mb = fin_b >> shift;

    wire sum_we = (state == S_ADD) && !last_row_r;

    always @(posedge clk) begin
        rd_r <= sum_r_mem[c_r];
        rd_g <= sum_g_mem[c_r];
        rd_b <= sum_b_mem[c_r];
        if (sum_we) begin
            sum_r_mem[c_r] <= tr;
            sum_g_mem[c_r] <= tg;
            sum_b_mem[c_r] <= tb;
        end
    end

    // ---- outputs ----
    assign buf_we     = (state == S_OUT);
    assign buf_waddr  = wr_addr;
    assign buf_wdata  = {mr[4:0], mg[5:0], mb[4:0]};
    assign frame_size = size_q;
    assign frame_done = done_r;

    always @(posedge clk) begin
        done_r <= 1'b0;

        if (p_valid) begin
            seg_r <= n_r;
            seg_g <= n_g;
            seg_b <= n_b;
            if (p_last) begin
                tot_r       <= n_r;
                tot_g       <= n_g;
                tot_b       <= n_b;
                c_r         <= p_col;
                first_row_r <= p_row_first;
                last_row_r  <= p_row_last;
                state       <= S_RD;
            end
        end

        case (state)
            S_RD: state <= S_ADD;
            S_ADD: begin
                fin_r <= tr;
                fin_g <= tg;
                fin_b <= tb;
                state <= last_row_r ? S_OUT : S_IDLE;
            end
            S_OUT: begin
                state   <= S_IDLE;
                wr_addr <= wr_addr + 11'd1;
                if (wr_addr == last_idx) done_r <= 1'b1;
            end
            default: ;
        endcase

        // Start of a new frame: this comes last so it wins over the lines above.
        if (frame_first) begin
            size_q  <= size_code;
            enabled <= buf_free && (size_code != 2'd3);
            wr_addr <= 11'd0;
        end
    end

endmodule
