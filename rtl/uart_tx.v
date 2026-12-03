`timescale 1ns/1ps

// UART transmitter, 8N1: one start bit (0), 8 data bits (least significant
// first), one stop bit (1). The line idles high.
//
// With a 100 MHz clock and CLKS_PER_BIT = 100, that is 1 Mbaud.
//
// Handshake: put a byte on `data` and raise `valid`. The byte is taken on the
// clock edge where both `valid` and `ready` are high. `ready` is high only
// when the transmitter is idle, so hold `valid` until you have seen it taken.
module uart_tx #(
    parameter CLKS_PER_BIT = 100
) (
    input  wire       clk,
    input  wire [7:0] data,
    input  wire       valid,
    output wire       ready,
    output wire       tx
);

    localparam [15:0] LAST = CLKS_PER_BIT - 1;

    reg        tx_r      = 1'b1;     // the line, idle high
    reg [8:0]  shifter   = 9'h1FF;   // bits still to send after the current one
    reg [3:0]  bits_left = 4'd0;     // bits not yet finished, including the current one; 0 = idle
    reg [15:0] tick      = 16'd0;    // clock cycles spent on the current bit

    assign tx    = tx_r;
    assign ready = (bits_left == 4'd0);

    always @(posedge clk) begin
        if (bits_left == 4'd0) begin
            // Idle: take a byte if one is offered. The start bit begins now.
            if (valid) begin
                tx_r      <= 1'b0;
                shifter   <= {1'b1, data};   // data bits, then the stop bit
                bits_left <= 4'd10;          // start + 8 data + stop
                tick      <= 16'd0;
            end
        end else if (tick == LAST) begin
            // The current bit is done. Move on to the next one.
            tick      <= 16'd0;
            bits_left <= bits_left - 4'd1;
            if (bits_left != 4'd1) begin
                tx_r    <= shifter[0];
                shifter <= {1'b1, shifter[8:1]};
            end
            // If bits_left was 1, the stop bit just finished: the line stays
            // high and the transmitter goes idle.
        end else begin
            tick <= tick + 16'd1;
        end
    end

endmodule
