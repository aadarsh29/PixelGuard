# Pixel Guard build helpers. Run from the repo root with the venv active.
# (RECIPEPREFIX lets the command lines start with ">" instead of a tab.)
.RECIPEPREFIX = >
PY ?= python

.PHONY: vectors test test-crc8 test-uart test-packer synth-crc8 synth-uart synth-packer clean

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
> yosys -q -p "read_verilog rtl/crc8.v; synth_ice40 -top crc8; stat"

# ---- UART transmitter ----
build/uart_tx_tb: rtl/uart_tx.v tb/tb_uart_tx.v
> mkdir -p build
> iverilog -g2005 -Wall -o $@ rtl/uart_tx.v tb/tb_uart_tx.v

# Send a real 16x16 packet through uart_tx and decode the wire.
test-uart: build/uart_tx_tb vectors
> vvp build/uart_tx_tb

synth-uart:
> yosys -q -p "read_verilog rtl/uart_tx.v; synth_ice40 -top uart_tx; stat"

# ---- Frame packer ----
# Runs the packer testbench on 18 cases (5 frames x 3 block sizes, plus 3 with frame counter 45).
test-packer: vectors
> bash scripts/test_packer.sh

synth-packer:
> yosys -q -p "read_verilog rtl/crc8.v rtl/frame_packer.v; synth_ice40 -top frame_packer; stat"

# Run every module test.
test: test-crc8 test-uart test-packer

clean:
> rm -rf build tb/vectors
