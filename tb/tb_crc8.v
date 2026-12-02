`timescale 1ns/1ps

// Feeds every message in tb/vectors/crc8_vectors.hex through the crc8 module
// and compares the result with the CRC computed by the Python golden model.
//
// File format (one byte per line, hex): [length, byte0 .. byteN-1, expected_crc]
// repeated, ending with a length of 00.
//
// Run from the repo root:  make test-crc8
module tb_crc8;

    reg        clk   = 1'b0;
    reg        clear = 1'b0;
    reg        valid = 1'b0;
    reg  [7:0] data  = 8'h00;
    wire [7:0] crc;

    crc8 dut (.clk(clk), .clear(clear), .valid(valid), .data(data), .crc(crc));

    always #5 clk = ~clk;   // 100 MHz

    reg [7:0] mem [0:16383];
    integer idx, n, i, vectors, errors;

    initial begin
        $dumpfile("build/crc8.vcd");
        $dumpvars(0, tb_crc8);

        $readmemh("tb/vectors/crc8_vectors.hex", mem);
        if (^mem[0] === 1'bx) begin
            $display("FAIL: could not read tb/vectors/crc8_vectors.hex (run from the repo root, after 'make vectors')");
            $finish;
        end

        idx = 0; vectors = 0; errors = 0;
        while (mem[idx] !== 8'h00 && idx < 16000) begin
            n = mem[idx];

            // Inputs change on the falling edge; the module samples on the rising edge.
            @(negedge clk); clear = 1'b1; valid = 1'b0;
            @(negedge clk); clear = 1'b0;
            for (i = 0; i < n; i = i + 1) begin
                valid = 1'b1;
                data  = mem[idx + 1 + i];
                @(negedge clk);
            end
            valid = 1'b0;

            if (crc !== mem[idx + 1 + n]) begin
                errors = errors + 1;
                $display("MISMATCH vector %0d (length %0d): got %02x, expected %02x",
                         vectors, n, crc, mem[idx + 1 + n]);
            end
            vectors = vectors + 1;
            idx = idx + n + 2;
        end

        if (errors == 0)
            $display("PASS: %0d CRC-8 vectors match the golden model", vectors);
        else
            $display("FAIL: %0d of %0d vectors mismatched", errors, vectors);
        $finish;
    end

endmodule
