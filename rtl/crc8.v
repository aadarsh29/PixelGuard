`timescale 1ns/1ps

// Byte-serial CRC-8: polynomial 0x07, initial value 0x00, MSB first,
// no reflection, no final xor. Matches crc8() in model/golden.py.
//
// Usage: pulse `clear` before each message, then pulse `valid` with one
// byte on `data` per clock. `crc` holds the running value after each byte.
module crc8 (
    input  wire       clk,
    input  wire       clear,   // synchronous: crc <= 0
    input  wire       valid,   // fold `data` into the crc on this clock edge
    input  wire [7:0] data,
    output reg  [7:0] crc
);

    // Shift the value through 8 bit-steps, xoring in the polynomial
    // whenever a 1 falls off the top.
    function [7:0] fold;
        input [7:0] c;
        integer i;
        reg [7:0] r;
        begin
            r = c;
            for (i = 0; i < 8; i = i + 1)
                r = r[7] ? ((r << 1) ^ 8'h07) : (r << 1);
            fold = r;
        end
    endfunction

    always @(posedge clk) begin
        if (clear)      crc <= 8'h00;
        else if (valid) crc <= fold(crc ^ data);
    end

endmodule
