`timescale 1ns/1ps

// Checks frame_packer against the Python golden model.
//
// The block colors come from tb/vectors/means_<case>.hex and the expected packet
// from tb/vectors/packet_<case>.hex. Both are written by model/export_vectors.py.
// scripts/test_packer.sh compiles this file once per case and passes in:
//   MEANS_FILE, PACKET_FILE, CASE_NAME   (strings)
//   SIZE_CODE, NBLOCKS, PKT_LEN, FRAME_CTR   (numbers)
//
// The packet is collected three times, with a receiver that is always ready,
// one that randomly refuses half the bytes, and one that refuses most of them.
// All three must give the identical, correct packet. A stray start pulse in
// the middle of the third run must be ignored.
//
// Run from the repo root:  make test-packer
module tb_frame_packer;

    localparam integer N_BLOCKS  = `NBLOCKS;
    localparam integer PKT_LEN   = `PKT_LEN;
    localparam [1:0]   SIZE_CODE = `SIZE_CODE;
    localparam [5:0]   FRAME_CTR = `FRAME_CTR;

    reg         clk       = 1'b0;
    reg         start     = 1'b0;
    reg         out_ready = 1'b0;
    wire [10:0] buf_addr;
    reg  [15:0] buf_data  = 16'h0000;
    wire [7:0]  out_data;
    wire        out_valid;
    wire        busy;
    wire        done;

    frame_packer dut (
        .clk(clk), .start(start), .size_code(SIZE_CODE), .frame_ctr(FRAME_CTR),
        .buf_addr(buf_addr), .buf_data(buf_data),
        .out_data(out_data), .out_valid(out_valid), .out_ready(out_ready),
        .busy(busy), .done(done)
    );

    always #5 clk = ~clk;   // 100 MHz

    // Block memory with a registered read, like an FPGA block RAM.
    reg [15:0] bufmem [0:2047];
    always @(posedge clk) buf_data <= bufmem[buf_addr];

    reg [7:0] expected [0:PKT_LEN-1];
    reg [7:0] got      [0:4095];

    integer mode = 0;
    integer seed = 32'h1234567;
    integer count = 0;
    integer done_count = 0;
    integer errors = 0;
    integer pass, i, shown;

    // The receiver decides on the falling edge whether it will accept a byte.
    always @(negedge clk) begin
        case (mode)
            0:       out_ready <= 1'b1;
            1:       out_ready <= $random(seed);
            default: out_ready <= (($random(seed) & 7) == 0);
        endcase
    end

    // Collect every byte that is handed over, and count the done pulses.
    always @(posedge clk) begin
        if (out_valid && out_ready) begin
            if (count < 4096) got[count] = out_data;
            count = count + 1;
        end
        if (done) done_count = done_count + 1;
    end

    // Once a byte is offered and not accepted, it must stay offered, unchanged.
    reg       stalled    = 1'b0;
    reg [7:0] stall_data = 8'h00;
    always @(posedge clk) begin
        if (stalled && !(out_valid && out_data === stall_data)) begin
            errors = errors + 1;
            $display("ERROR %0s: byte changed or was withdrawn while out_ready was low", `CASE_NAME);
        end
        stalled    = out_valid && !out_ready;
        stall_data = out_data;
    end

    initial begin
        $dumpfile("build/frame_packer.vcd");
        $dumpvars(0, tb_frame_packer);

        $readmemh(`MEANS_FILE, bufmem, 0, N_BLOCKS - 1);
        $readmemh(`PACKET_FILE, expected);

        if ((^bufmem[0] === 1'bx) || (^bufmem[N_BLOCKS - 1] === 1'bx) ||
            (^expected[0] === 1'bx) || (^expected[PKT_LEN - 1] === 1'bx)) begin
            $display("FAIL: %0s: could not read the vector files (run from the repo root, after 'make vectors')", `CASE_NAME);
            $finish;
        end else begin
            for (pass = 0; pass < 3; pass = pass + 1) begin
                mode       = pass;
                count      = 0;
                done_count = 0;
                repeat (3) @(negedge clk);

                start = 1'b1;
                @(negedge clk);
                start = 1'b0;

                if (pass == 2) begin
                    repeat (40) @(negedge clk);
                    start = 1'b1;              // stray start while busy: must be ignored
                    @(negedge clk);
                    start = 1'b0;
                end

                while (done_count == 0) @(negedge clk);
                repeat (60) @(negedge clk);    // nothing more may come out

                if (count != PKT_LEN) begin
                    errors = errors + 1;
                    $display("ERROR %0s pass %0d: received %0d bytes, expected %0d", `CASE_NAME, pass, count, PKT_LEN);
                end
                if (done_count != 1) begin
                    errors = errors + 1;
                    $display("ERROR %0s pass %0d: %0d done pulses, expected 1", `CASE_NAME, pass, done_count);
                end
                if (busy !== 1'b0 || out_valid !== 1'b0) begin
                    errors = errors + 1;
                    $display("ERROR %0s pass %0d: still busy or offering a byte after the packet", `CASE_NAME, pass);
                end

                shown = 0;
                for (i = 0; i < PKT_LEN; i = i + 1) begin
                    if (got[i] !== expected[i]) begin
                        errors = errors + 1;
                        if (shown < 5) begin
                            $display("ERROR %0s pass %0d byte %0d: got %02x, expected %02x", `CASE_NAME, pass, i, got[i], expected[i]);
                            shown = shown + 1;
                        end
                    end
                end
            end

            if (errors == 0)
                $display("PASS: %0s (%0d bytes) correct with always-ready, random and heavy stalls", `CASE_NAME, PKT_LEN);
            else
                $display("FAIL: %0s: %0d problems", `CASE_NAME, errors);
            $finish;
        end
    end

    // Safety net in case something hangs.
    initial begin
        #50000000;
        $display("FAIL: %0s: timed out", `CASE_NAME);
        $finish;
    end

endmodule
