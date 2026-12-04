# Pixel Guard build helpers. Run from the repo root with the venv active.
# (RECIPEPREFIX lets the command lines start with ">" instead of a tab.)
.RECIPEPREFIX = >
PY ?= python

.PHONY: vectors test test-crc8 test-uart test-packer test-avg test-core synth-crc8 synth-uart synth-packer synth-avg synth-core clean

# Generate test vectors from the Python golden model.
vectors:
> $(PY) model/export_vectors.py

# ---- CRC-8 ----
build/crc8_tb: rtl/crc8.v tb/tb_crc8.v
> mkdir -p build
> iverilog -g2005 -Wall -o $@ rtl/crc8.v tb/tb_crc8.v

# Simulate crc8.v against the golden model. Waveform: build/crc8.vcd
test-crc8: build/crc8_tb vectors
> vvp build/crc8_tb

synth-crc8:
> yosys -p "read_verilog rtl/crc8.v; synth_ice40 -top crc8; stat" | tail -45

# ---- UART transmitter ----
build/uart_tx_tb: rtl/uart_tx.v tb/tb_uart_tx.v
> mkdir -p build
> iverilog -g2005 -Wall -o $@ rtl/uart_tx.v tb/tb_uart_tx.v

# Send a real 16x16 packet through uart_tx and decode the wire.
test-uart: build/uart_tx_tb vectors
> vvp build/uart_tx_tb

synth-uart:
> yosys -p "read_verilog rtl/uart_tx.v; synth_ice40 -top uart_tx; stat" | tail -45

# ---- Frame packer ----
# Runs the packer testbench on 18 cases (5 frames x 3 block sizes, plus 3 with frame counter 45).
test-packer: vectors
> bash scripts/test_packer.sh

synth-packer:
> yosys -p "read_verilog rtl/crc8.v rtl/frame_packer.v; synth_ice40 -top frame_packer; stat" | tail -45

# ---- Block averager ----
# Runs the averager testbench on 9 cases (3 block sizes x 3 pixel rates). Takes a minute or two.
test-avg: vectors
> bash scripts/test_avg.sh

synth-avg:
> yosys -p "read_verilog rtl/block_avg.v; synth_ice40 -top block_avg; stat" | tail -45

# ---- Whole core: averager + block memory + packer ----
# Runs whole frames through to whole packets on 7 cases. Takes a minute or two.
test-core: vectors
> bash scripts/test_core.sh

synth-core:
> yosys -p "read_verilog rtl/crc8.v rtl/frame_packer.v rtl/block_avg.v rtl/blockbuf.v rtl/pg_core.v; synth_ice40 -top pg_core; stat" | tail -45

# Run every module test.
test: test-crc8 test-uart test-packer test-avg test-core

clean:
> rm -rf build tb/vectors

# ---- Place and route for the Alchitry Cu's chip (iCE40 HX8K, CB132 package) ----
# Pins are left unconstrained for now, so nextpnr picks them. This gives the real
# size and the real timing of the logic inside, but it is not a bitstream yet.
.PHONY: pnr-core

build/pg_core.json: rtl/crc8.v rtl/frame_packer.v rtl/block_avg.v rtl/blockbuf.v rtl/pg_core.v
> mkdir -p build
> yosys -q -l build/yosys_core.log -p "read_verilog rtl/crc8.v rtl/frame_packer.v rtl/block_avg.v rtl/blockbuf.v rtl/pg_core.v; synth_ice40 -top pg_core -json $@"

pnr-core: build/pg_core.json
> nextpnr-ice40 --hx8k --package cb132 --json $< --freq 100 --seed 1 --pcf-allow-unconstrained > build/nextpnr_core.log 2>&1 || { tail -30 build/nextpnr_core.log; exit 1; }
> grep -E "ICESTORM_LC|ICESTORM_RAM|Max frequency" build/nextpnr_core.log | tail -8

# ---- Verilator: the real Verilog as a fast program (for the live demo) ----
.PHONY: sim sim-test sim-bench
build/vsim/pg_sim: rtl/crc8.v rtl/frame_packer.v rtl/block_avg.v rtl/blockbuf.v rtl/pg_core.v sim/pg_sim.cpp
> verilator --cc --exe --build -O3 -j 0 -Wno-fatal --top-module pg_core --Mdir build/vsim -o pg_sim rtl/crc8.v rtl/frame_packer.v rtl/block_avg.v rtl/blockbuf.v rtl/pg_core.v sim/pg_sim.cpp

sim: build/vsim/pg_sim

sim-test: sim
> $(PY) model/sim_client.py selftest

sim-bench: sim
> $(PY) model/sim_client.py bench 16
