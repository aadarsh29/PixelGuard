`timescale 1ns/1ps

// Pixel Guard core: pixels in, packet bytes out.
//
//   pixels --> block_avg --> blockbuf --> frame_packer --> bytes (valid/ready)
//
// Everything between the camera front end and the UART. The bytes can go to
// uart_tx on the FPGA, or be read directly in a simulation.
//
// Pixel stream rules are those of block_avg (raster order, starting at x=0, y=0),
// plus: leave at least 6 clock cycles between the last pixel of a frame and the
// first pixel of the next one.
//
// If the previous packet is still being sent when a new frame starts, the new
// frame is skipped. That way the block memory is never changed while a packet is
// being read from it, and the frame counter in the packets counts only frames
// that were actually sent.
module pg_core (
    input  wire        clk,
    input  wire        pix_valid,
    input  wire [8:0]  pix_x,        // 0..319
    input  wire [7:0]  pix_y,        // 0..239
    input  wire [15:0] pix_data,     // RGB565
    input  wire [1:0]  size_code,    // 0: 8x8, 1: 16x16, 2: 32x32; read at the start of each frame
    output wire [7:0]  out_data,     // packet bytes
    output wire        out_valid,
    input  wire        out_ready,
    output wire        pkt_busy,     // a packet is being sent
    output wire        pkt_done      // one-clock pulse when the last byte of a packet has been taken
);

    wire [1:0]  frame_size;
    wire        buf_we;
    wire [10:0] buf_waddr;
    wire [15:0] buf_wdata;
    wire        frame_done;

    wire [10:0] pk_addr;
    wire [15:0] pk_data;

    reg  [5:0]  frame_ctr = 6'd0;    // counts packets sent, wraps at 64

    block_avg u_avg (
        .clk(clk),
        .pix_valid(pix_valid), .pix_x(pix_x), .pix_y(pix_y), .pix_data(pix_data),
        .size_code(size_code),
        .buf_free(~pkt_busy),
        .frame_size(frame_size),
        .buf_we(buf_we), .buf_waddr(buf_waddr), .buf_wdata(buf_wdata),
        .frame_done(frame_done)
    );

    blockbuf u_buf (
        .clk(clk),
        .we(buf_we), .waddr(buf_waddr), .wdata(buf_wdata),
        .raddr(pk_addr), .rdata(pk_data)
    );

    frame_packer u_pk (
        .clk(clk),
        .start(frame_done),
        .size_code(frame_size),
        .frame_ctr(frame_ctr),
        .buf_addr(pk_addr), .buf_data(pk_data),
        .out_data(out_data), .out_valid(out_valid), .out_ready(out_ready),
        .busy(pkt_busy), .done(pkt_done)
    );

    // The packer reads frame_ctr on the same edge it starts, so the increment
    // takes effect for the next packet.
    always @(posedge clk) begin
        if (frame_done) frame_ctr <= frame_ctr + 6'd1;
    end

endmodule
