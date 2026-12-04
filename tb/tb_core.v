`timescale 1ns/1ps

// End-to-end check of pg_core: whole frames of pixels in, whole packets out,
// compared byte for byte with the packets built by the Python golden model.
//
// scripts/test_core.sh compiles this file once per case and passes in:
//   FRAME_A_FILE, FRAME_B_FILE, PACKET_A0_FILE, PACKET_B1_FILE, PACKET_A2_FILE,
//   CASE_NAME                                   (strings)
//   SIZE_CODE, PKT_LEN, SPACING                 (numbers)
// SPACING is the number of clock cycles between pixels (1 = one pixel per clock).
//
// Phases:
//   1  frame A, receiver randomly refusing half the bytes -> packet A, frame counter 0
//   2  receiver refuses everything. Frame B is sent (its packet starts and waits),
//      then frame A is sent while the packet is still waiting: frame A must be
//      skipped and must not disturb the waiting packet. The size input is also
//      changed in the middle of frame B, which must have no effect.
//      Then the receiver is released -> packet B, frame counter 1, and no extra packet
//   3  frame A again -> packet A, frame counter 2 (the skipped frame used no number)
//
// Run from the repo root:  make test-core
module tb_core;

    localparam integer SP      = `SPACING;
    localparam integer PKT_LEN = `PKT_LEN;
    localparam [1:0]   SIZE    = `SIZE_CODE;
    localparam [1:0]   OTHER   = (SIZE == 2'd1) ? 2'd0 : 2'd1;   // a different size, to jiggle the input

    reg         clk       = 1'b0;
    reg         pix_valid = 1'b0;
    reg  [8:0]  pix_x     = 9'd0;
    reg  [7:0]  pix_y     = 8'd0;
    reg  [15:0] pix_data  = 16'h0000;
    reg  [1:0]  size_in   = SIZE;
    reg         out_ready = 1'b0;

    wire [7:0]  out_data;
    wire        out_valid;
    wire        pkt_busy;
    wire        pkt_done;

    pg_core dut (
        .clk(clk), .pix_valid(pix_valid), .pix_x(pix_x), .pix_y(pix_y), .pix_data(pix_data),
        .size_code(size_in),
        .out_data(out_data), .out_valid(out_valid), .out_ready(out_ready),
        .pkt_busy(pkt_busy), .pkt_done(pkt_done)
    );

    always #5 clk = ~clk;   // 100 MHz

    reg [15:0] fa  [0:76799];
    reg [15:0] fb  [0:76799];
    reg [7:0]  pa0 [0:PKT_LEN-1];
    reg [7:0]  pb1 [0:PKT_LEN-1];
    reg [7:0]  pa2 [0:PKT_LEN-1];
    reg [7:0]  got [0:4095];

    // The receiver: 0 = always ready, 1 = randomly ready, 2 = never ready.
    integer mode = 0;
    integer seed = 32'h2468ace;
    always @(negedge clk) begin
        case (mode)
            0:       out_ready <= 1'b1;
            1:       out_ready <= $random(seed);
            default: out_ready <= 1'b0;
        endcase
    end

    integer count  = 0;   // bytes received since the last reset of the counter
    integer pkts   = 0;   // packets completed
    integer errors = 0;

    always @(posedge clk) begin
        if (out_valid && out_ready) begin
            if (count < 4096) got[count] = out_data;
            count = count + 1;
        end
        if (pkt_done) pkts = pkts + 1;
    end

    integer x, y, k, idx;

    // Send `lines` lines of frame A (sel = 0) or frame B (sel = 1), one pixel every SP clocks.
    // When pixel number `flip_at` is sent, the size input is changed to a different value.
    task feed;
        input        sel;
        input [31:0] lines;
        input [31:0] flip_at;
        begin
            for (y = 0; y < lines; y = y + 1) begin
                for (x = 0; x < 320; x = x + 1) begin
                    idx = y * 320 + x;
                    @(negedge clk);
                    pix_valid = 1'b1;
                    pix_x     = x;
                    pix_y     = y;
                    pix_data  = sel ? fb[idx] : fa[idx];
                    if (idx == flip_at) size_in = OTHER;
                    for (k = 1; k < SP; k = k + 1) begin
                        @(negedge clk);
                        pix_valid = 1'b0;
                    end
                end
            end
            @(negedge clk);
            pix_valid = 1'b0;
            repeat (8) @(negedge clk);
        end
    endtask

    // Wait until `target` packets have been completed, then a little longer
    // so that any extra, unwanted bytes would show up.
    task wait_packets;
        input [31:0] target;
        begin
            while (pkts < target) @(negedge clk);
            repeat (200) @(negedge clk);
        end
    endtask

    task check_packet;
        input [1:0]  which;    // 0: A with counter 0, 1: B with counter 1, 2: A with counter 2
        input [31:0] phase;
        integer i, shown;
        reg [7:0] want;
        begin
            shown = 0;
            if (count != PKT_LEN) begin
                errors = errors + 1;
                $display("ERROR %0s phase %0d: received %0d bytes, expected %0d", `CASE_NAME, phase, count, PKT_LEN);
            end
            for (i = 0; i < PKT_LEN; i = i + 1) begin
                want = (which == 2'd0) ? pa0[i] : (which == 2'd1) ? pb1[i] : pa2[i];
                if (got[i] !== want) begin
                    errors = errors + 1;
                    if (shown < 5) begin
                        $display("ERROR %0s phase %0d byte %0d: got %02x, expected %02x", `CASE_NAME, phase, i, got[i], want);
                        shown = shown + 1;
                    end
                end
            end
        end
    endtask

    initial begin
`ifdef DUMP
        $dumpfile("build/core.vcd");
        $dumpvars(0, tb_core);
`endif
        $readmemh(`FRAME_A_FILE, fa);
        $readmemh(`FRAME_B_FILE, fb);
        $readmemh(`PACKET_A0_FILE, pa0);
        $readmemh(`PACKET_B1_FILE, pb1);
        $readmemh(`PACKET_A2_FILE, pa2);

        if ((^fa[0] === 1'bx) || (^fa[76799] === 1'bx) || (^fb[0] === 1'bx) || (^fb[76799] === 1'bx) ||
            (^pa0[0] === 1'bx) || (^pa0[PKT_LEN - 1] === 1'bx) ||
            (^pb1[0] === 1'bx) || (^pb1[PKT_LEN - 1] === 1'bx) ||
            (^pa2[0] === 1'bx) || (^pa2[PKT_LEN - 1] === 1'bx)) begin
            $display("FAIL: %0s: could not read the vector files (run from the repo root, after 'make vectors')", `CASE_NAME);
            $finish;
        end else begin
            repeat (5) @(negedge clk);

            // Phase 1
            count = 0; mode = 1; size_in = SIZE;
            feed(1'b0, 240, 32'hFFFFFFFF);
            wait_packets(1);
            check_packet(2'd0, 1);
            if (pkts != 1) begin
                errors = errors + 1;
                $display("ERROR %0s phase 1: %0d packets completed, expected 1", `CASE_NAME, pkts);
            end

            // Phase 2
            count = 0; mode = 2; size_in = SIZE;
            feed(1'b1, 240, 38400);
            repeat (50) @(negedge clk);
            if (!pkt_busy) begin
                errors = errors + 1;
                $display("ERROR %0s phase 2: the packet for frame B did not start", `CASE_NAME);
            end
            size_in = SIZE;
            feed(1'b0, 240, 32'hFFFFFFFF);      // must be skipped
            repeat (50) @(negedge clk);
            if (count != 0 || pkts != 1) begin
                errors = errors + 1;
                $display("ERROR %0s phase 2: %0d bytes and %0d packets appeared while the receiver was refusing everything", `CASE_NAME, count, pkts);
            end
            mode = 0;
            wait_packets(2);
            check_packet(2'd1, 2);
            if (pkts != 2) begin
                errors = errors + 1;
                $display("ERROR %0s phase 2: %0d packets completed, expected 2 (a skipped frame must not produce one)", `CASE_NAME, pkts);
            end

            // Phase 3
            count = 0; mode = 1; size_in = SIZE;
            feed(1'b0, 240, 32'hFFFFFFFF);
            wait_packets(3);
            check_packet(2'd2, 3);
            if (pkts != 3) begin
                errors = errors + 1;
                $display("ERROR %0s phase 3: %0d packets completed, expected 3", `CASE_NAME, pkts);
            end

            if (errors == 0)
                $display("PASS: %0s: 3 packets match the golden model byte for byte (frame counters 0, 1, 2; one frame skipped)", `CASE_NAME);
            else
                $display("FAIL: %0s: %0d problems", `CASE_NAME, errors);
            $finish;
        end
    end

    // Safety net in case something hangs.
    initial begin
        #2000000000;
        $display("FAIL: %0s: timed out", `CASE_NAME);
        $finish;
    end

endmodule
