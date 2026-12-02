# Pixel Guard build helpers. Run from the repo root with the venv active.
# (RECIPEPREFIX lets the command lines start with ">" instead of a tab.)
.RECIPEPREFIX = >
PY ?= python

.PHONY: vectors test-crc8 synth-crc8 clean

# Generate test vectors from the Python golden model.
vectors:
> $(PY) model/export_vectors.py

build/crc8_tb: rtl/crc8.v tb/tb_crc8.v
> mkdir -p build
> iverilog -g2005 -Wall -o $@ rtl/crc8.v tb/tb_crc8.v

# Simulate crc8.v against the golden model. Waveform: build/crc8.vcd
test-crc8: build/crc8_tb vectors
> vvp build/crc8_tb

# Optional: see how big crc8 is on an iCE40.
synth-crc8:
> yosys -q -p "read_verilog rtl/crc8.v; synth_ice40 -top crc8; stat"

clean:
> rm -rf build tb/vectors
