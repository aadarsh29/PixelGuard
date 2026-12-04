`timescale 1ns/1ps

// Checks block_avg against the Python golden model.
//
// Pixels come from tb/vectors/frame_<name>.hex and the expected block colors from
// tb/vectors/means_<name>_<size>.hex (both written by model/export_vectors.py).
// scripts/test_avg.sh compiles this file once per case and passes in:
//   FRAME_A_FILE, FRAME_B_FILE, MEANS_A_FILE, MEANS_B_FILE, CASE_NAME   (strings)
//   SIZE_CODE, NBLOCKS, SPACING                                         (numbers)
// SPACING is the number of clock cycles between pixels (1 = one pixel per clock).
//
// Phases:
//   1  frame A, check every block color
//   2  frame B (different data, so leftovers from A would show up), with the
//      size input changed halfway through the frame: must have no effect
//   3  buf_free low at the start of a frame: nothing may be written
//   4  frame A again: the module must recover and give the right colors
//
// Run from the repo root:  make test-avg
module tb_block_avg;

    localparam integer N_BLOCKS = `NBLOCKS;
    localparam integer SP       = `SPACING;
    localparam [1:0]   SIZE     = `SIZE_CODE;
    localparam [1:0]   OTHER    = (SIZE == 2'd1) ? 2'd0 : 2'd1;   // a different size, to jiggle the input

    reg         clk       = 1'b0;
    reg         pix_valid = 1'b0;
    reg  [8:0]  pix_x     = 9'd0;
    reg  [7:0]  pix_y     = 8'd0;
    reg  [15:0] pix_data  = 16'h0000;
    reg  [1:0]  size_in   = SIZE;
    reg         buf_free  = 1'b1;

    wire [1:0]  frame_size;
    wire        buf_we;
    wire [10:0] buf_waddr;
    wire [15:0] buf_wdata;
    wire        frame_done;

    block_avg dut (
        .clk(clk), .pix_valid(pix_valid), .pix_x(pix_x), .pix_y(pix_y), .pix_data(pix_data),
        .size_code(size_in), .buf_free(buf_free),
        .frame_size(frame_size), .buf_we(buf_we), .buf_waddr(buf_waddr), .buf_wdata(buf_wdata),
        .frame_done(frame_done)
    );

    always #5 clk = ~clk;   // 100 MHz

    reg [15:0] fa [0:76799];
    reg [15:0] fb [0:76799];
    reg [15:0] ma [0:N_BLOCKS-1];
    reg [15:0] mb_exp [0:N_BLOCKS-1];
    reg [15:0] capmem [0:2047];

    integer wr_count   = 0;
    integer done_count = 0;
    integer errors     = 0;
    integer addr_shown = 0;

    // Record everything the averager writes to the block memory.
    always @(posedge clk) begin
        if (buf_we) begin
            if (buf_waddr != wr_count && addr_shown < 3) begin
                errors = errors + 1;
                addr_shown = addr_shown + 1;
                $display("ERROR %0s: write number %0d went to address %0d", `CASE_NAME, wr_count, buf_waddr);
            end
            capmem[buf_waddr] = buf_wdata;
            wr_count = wr_count + 1;
        end
        if (frame_done) done_count = done_count + 1;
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
            repeat (20) @(negedge clk);   // let the last block finish
        end
    endtask

    task reset_capture;
        integer i;
        begin
            for (i = 0; i < 2048; i = i + 1) capmem[i] = 16'hxxxx;
            wr_count   = 0;
            done_count = 0;
            addr_shown = 0;
        end
    endtask

    // Compare what was written with the expected block colors.
    task check;
        input        sel;
        input [31:0] phase;
        integer i, shown;
        reg [15:0] want;
        begin
            shown = 0;
            if (wr_count != N_BLOCKS) begin
                errors = errors + 1;
                $display("ERROR %0s phase %0d: %0d blocks written, expected %0d", `CASE_NAME, phase, wr_count, N_BLOCKS);
            end
            if (done_count != 1) begin
                errors = errors + 1;
                $display("ERROR %0s phase %0d: %0d done pulses, expected 1", `CASE_NAME, phase, done_count);
            end
            if (frame_size !== SIZE) begin
                errors = errors + 1;
                $display("ERROR %0s phase %0d: frame_size is %0d, expected %0d", `CASE_NAME, phase, frame_size, SIZE);
            end
            for (i = 0; i < N_BLOCKS; i = i + 1) begin
                want = sel ? mb_exp[i] : ma[i];
                if (capmem[i] !== want) begin
                    errors = errors + 1;
                    if (shown < 5) begin
                        $display("ERROR %0s phase %0d block %0d: got %04x, expected %04x", `CASE_NAME, phase, i, capmem[i], want);
                        shown = shown + 1;
                    end
                end
            end
        end
    endtask

    initial begin
`ifdef DUMP
        $dumpfile("build/block_avg.vcd");
        $dumpvars(0, tb_block_avg);
`endif
        $readmemh(`FRAME_A_FILE, fa);
        $readmemh(`FRAME_B_FILE, fb);
        $readmemh(`MEANS_A_FILE, ma);
        $readmemh(`MEANS_B_FILE, mb_exp);

        if ((^fa[0] === 1'bx) || (^fa[76799] === 1'bx) || (^fb[0] === 1'bx) || (^fb[76799] === 1'bx) ||
            (^ma[0] === 1'bx) || (^ma[N_BLOCKS - 1] === 1'bx) ||
            (^mb_exp[0] === 1'bx) || (^mb_exp[N_BLOCKS - 1] === 1'bx)) begin
            $display("FAIL: %0s: could not read the vector files (run from the repo root, after 'make vectors')", `CASE_NAME);
            $finish;
        end else begin
            repeat (5) @(negedge clk);

            // Phase 1: frame A
            reset_capture;
            size_in = SIZE; buf_free = 1'b1;
            feed(1'b0, 240, 32'hFFFFFFFF);
            check(1'b0, 1);

            // Phase 2: frame B, with the size input changed in the middle of the frame
            reset_capture;
            size_in = SIZE;
            feed(1'b1, 240, 38400);
            check(1'b1, 2);

            // Phase 3: buffer not free at the start of the frame: nothing may be written
            reset_capture;
            size_in = SIZE; buf_free = 1'b0;
            feed(1'b0, 40, 32'hFFFFFFFF);
            if (wr_count != 0 || done_count != 0) begin
                errors = errors + 1;
                $display("ERROR %0s phase 3: %0d writes and %0d done pulses while buf_free was low", `CASE_NAME, wr_count, done_count);
            end
            buf_free = 1'b1;

            // Phase 4: frame A again, to show it recovers
            reset_capture;
            size_in = SIZE;
            feed(1'b0, 240, 32'hFFFFFFFF);
            check(1'b0, 4);

            if (errors == 0)
                $display("PASS: %0s: every block color matches the golden model (4 phases)", `CASE_NAME);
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
