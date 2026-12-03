`timescale 1ns/1ps

// Sends a real 16x16 packet (604 bytes, tb/vectors/packet_random_16.hex) through
// uart_tx, while a separate decoder watches the `tx` wire the way a receiver
// would: it waits for the start bit, samples every bit in the middle, and
// rebuilds the bytes. The test passes if the rebuilt bytes equal the bytes
// that were sent, and the frames are spaced as 8N1 at 1 Mbaud requires.
//
// Run from the repo root:  make test-uart
module tb_uart_tx;

    localparam CLKS_PER_BIT = 100;
    localparam BIT_NS       = CLKS_PER_BIT * 10;   // 10 ns clock -> 1000 ns per bit
    localparam N            = 604;                 // bytes in a 16x16 packet

    reg        clk   = 1'b0;
    reg  [7:0] data  = 8'h00;
    reg        valid = 1'b0;
    wire       ready;
    wire       tx;

    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) dut (
        .clk(clk), .data(data), .valid(valid), .ready(ready), .tx(tx)
    );

    always #5 clk = ~clk;   // 100 MHz

    reg [7:0] sent [0:1023];
    reg [7:0] got  [0:1023];
    integer i;
    integer errors   = 0;
    integer rx_count = 0;

    // ---------------------------------------------------------------
    // Receiver: decodes the wire without looking at the transmitter's
    // internals, so it checks the actual waveform.
    // ---------------------------------------------------------------
    integer b;
    integer t_start, t_prev;
    integer gap_min = 1000000;
    integer gap_max = 0;
    reg [7:0] shreg;

    initial begin
        t_prev = 0;
        forever begin
            @(negedge tx);                       // falling edge = start bit begins
            t_start = $time;
            if (rx_count > 0) begin
                if (t_start - t_prev < gap_min) gap_min = t_start - t_prev;
                if (t_start - t_prev > gap_max) gap_max = t_start - t_prev;
            end
            t_prev = t_start;

            #(BIT_NS / 2);                       // middle of the start bit
            if (tx !== 1'b0) begin
                errors = errors + 1;
                $display("start bit not low (byte %0d)", rx_count);
            end
            for (b = 0; b < 8; b = b + 1) begin
                #(BIT_NS);                       // middle of data bit b
                shreg[b] = tx;                   // least significant bit comes first
            end
            #(BIT_NS);                           // middle of the stop bit
            if (tx !== 1'b1) begin
                errors = errors + 1;
                $display("stop bit not high (byte %0d)", rx_count);
            end
            got[rx_count] = shreg;
            rx_count = rx_count + 1;
        end
    end

    // ---------------------------------------------------------------
    // Sender: offers each byte as soon as the transmitter is ready.
    // ---------------------------------------------------------------
    initial begin
        $dumpfile("build/uart_tx.vcd");
        $dumpvars(0, tb_uart_tx);

        $readmemh("tb/vectors/packet_random_16.hex", sent);
        if (^sent[0] === 1'bx || ^sent[N-1] === 1'bx) begin
            $display("FAIL: could not read tb/vectors/packet_random_16.hex (run from the repo root, after 'make vectors')");
            $finish;
        end

        for (i = 0; i < N; i = i + 1) begin
            @(negedge clk);
            while (!ready) @(negedge clk);   // wait until idle
            data  = sent[i];
            valid = 1'b1;
            @(negedge clk);                  // the byte was taken on the rising edge in between
            valid = 1'b0;
        end

        wait (rx_count == N);

        for (i = 0; i < N; i = i + 1) begin
            if (got[i] !== sent[i]) begin
                errors = errors + 1;
                if (errors <= 5)
                    $display("MISMATCH byte %0d: got %02x, expected %02x", i, got[i], sent[i]);
            end
        end

        // One 8N1 frame is 10 bits. Back to back, the start of one frame
        // should come 10 bit-times (plus one idle clock) after the previous.
        if (gap_min < 10 * BIT_NS || gap_max > 10 * BIT_NS + 50) begin
            errors = errors + 1;
            $display("bad frame spacing: %0d to %0d ns (expected about %0d)", gap_min, gap_max, 10 * BIT_NS);
        end

        if (errors == 0)
            $display("PASS: %0d bytes sent at 1 Mbaud 8N1 were decoded correctly (frame spacing %0d ns)", N, gap_min);
        else
            $display("FAIL: %0d problems", errors);
        $finish;
    end

    // Safety net in case something hangs.
    initial begin
        #(N * 14 * BIT_NS);
        $display("FAIL: timed out");
        $finish;
    end

endmodule
