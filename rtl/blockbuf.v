`timescale 1ns/1ps

// Block memory: holds one RGB565 color per block (up to 1200 for 8x8 blocks).
// The averager writes it, the packer reads it. Written like this, the FPGA
// tools turn it into block RAM.
//
// Reads are registered: rdata shows mem[raddr] one clock after raddr is set,
// and keeps showing it for as long as raddr stays the same.
module blockbuf (
    input  wire        clk,
    input  wire        we,
    input  wire [10:0] waddr,
    input  wire [15:0] wdata,
    input  wire [10:0] raddr,
    output reg  [15:0] rdata
);

    reg [15:0] mem [0:1199];

    always @(posedge clk) begin
        if (we) mem[waddr] <= wdata;
        rdata <= mem[raddr];
    end

endmodule
