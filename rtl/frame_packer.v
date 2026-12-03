`timescale 1ns/1ps

// Frame packer: builds one packet and hands it out one byte at a time.
//
//   packet = A5 5A | flags | block 0 (hi, lo) | block 1 (hi, lo) | ... | crc8
//   flags  = {size_code[1:0], frame_ctr[5:0]}
//   crc8   = CRC-8 (poly 0x07) over the flags byte and every block byte
//
// Blocks per frame: size_code 0 -> 1200 (8x8), 1 -> 300 (16x16), 2 -> 70 (32x32).
// size_code 3 is reserved: a start request with it is ignored.
//
// Block memory: the packer puts the block number on buf_addr. buf_data must
// show that block's 16-bit RGB565 word one clock later (a registered read,
// like an FPGA block RAM) and keep showing it while buf_addr stays the same.
//
// Output: valid/ready handshake. A byte is handed over on every clock edge
// where out_valid and out_ready are both high. While out_valid is high and
// out_ready is low, out_data does not change.
module frame_packer (
    input  wire        clk,
    input  wire        start,       // pulse for one clock to begin a packet; ignored while busy
    input  wire [1:0]  size_code,
    input  wire [5:0]  frame_ctr,
    output wire [10:0] buf_addr,
    input  wire [15:0] buf_data,
    output reg  [7:0]  out_data,
    output reg         out_valid,
    input  wire        out_ready,
    output wire        busy,
    output wire        done         // one-clock pulse when the last byte has been handed over
);

    localparam [2:0] S_IDLE  = 3'd0,   // waiting for start
                     S_SYNC1 = 3'd1,   // sending A5
                     S_SYNC2 = 3'd2,   // sending 5A
                     S_FLAGS = 3'd3,   // sending the flags byte
                     S_WAIT  = 3'd4,   // one clock for the block memory to answer
                     S_HI    = 3'd5,   // sending the high byte of a block's color
                     S_LO    = 3'd6,   // sending the low byte of a block's color
                     S_CRC   = 3'd7;   // sending the check byte

    reg [2:0]  state    = S_IDLE;
    reg [7:0]  flags_r  = 8'h00;
    reg [10:0] last_blk = 11'd0;       // number of the final block in this packet
    reg [10:0] blk      = 11'd0;       // block being sent
    reg        done_r   = 1'b0;
    wire [7:0] crc;

    assign buf_addr = blk;
    assign busy     = (state != S_IDLE);
    assign done     = done_r;

    // What is being offered right now.
    always @* begin
        case (state)
            S_SYNC1: begin out_valid = 1'b1; out_data = 8'hA5;         end
            S_SYNC2: begin out_valid = 1'b1; out_data = 8'h5A;         end
            S_FLAGS: begin out_valid = 1'b1; out_data = flags_r;       end
            S_HI:    begin out_valid = 1'b1; out_data = buf_data[15:8]; end
            S_LO:    begin out_valid = 1'b1; out_data = buf_data[7:0];  end
            S_CRC:   begin out_valid = 1'b1; out_data = crc;           end
            default: begin out_valid = 1'b0; out_data = 8'h00;         end
        endcase
    end

    wire take = out_valid & out_ready;   // the receiver accepted this byte

    // The check number covers the flags byte and the block bytes, not the sync bytes.
    // It is wiped to 0 for as long as we are idle.
    wire crc_en = take & ((state == S_FLAGS) | (state == S_HI) | (state == S_LO));

    crc8 u_crc (
        .clk(clk),
        .clear(state == S_IDLE),
        .valid(crc_en),
        .data(out_data),
        .crc(crc)
    );

    always @(posedge clk) begin
        done_r <= 1'b0;
        case (state)
            S_IDLE: begin
                if (start && size_code != 2'd3) begin
                    flags_r  <= {size_code, frame_ctr};
                    last_blk <= (size_code == 2'd0) ? 11'd1199 :
                                (size_code == 2'd1) ? 11'd299  : 11'd69;
                    blk      <= 11'd0;
                    state    <= S_SYNC1;
                end
            end
            S_SYNC1: if (take) state <= S_SYNC2;
            S_SYNC2: if (take) state <= S_FLAGS;
            S_FLAGS: if (take) state <= S_WAIT;
            S_WAIT:  state <= S_HI;
            S_HI:    if (take) state <= S_LO;
            S_LO: begin
                if (take) begin
                    if (blk == last_blk) begin
                        state <= S_CRC;
                    end else begin
                        blk   <= blk + 11'd1;
                        state <= S_WAIT;
                    end
                end
            end
            S_CRC: begin
                if (take) begin
                    state  <= S_IDLE;
                    done_r <= 1'b1;
                end
            end
            default: state <= S_IDLE;
        endcase
    end

endmodule
