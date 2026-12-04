#!/usr/bin/env bash
# Runs tb_core (averager + block memory + packer) on 7 cases. `make test-core` calls this.
cd "$(dirname "$0")/.." || exit 1
mkdir -p build
failed=0
total=0

# run_case <size code> <block size> <packet bytes> <spacing> <frame A> <frame B>
run_case() {
    local code=$1 block=$2 pktlen=$3 spacing=$4 fa=$5 fb=$6
    local label="${block}x${block}_${fa}-${fb}_every${spacing}clk"
    total=$((total + 1))

    if ! iverilog -g2005 -Wall -o build/core_tb \
        -DFRAME_A_FILE="\"tb/vectors/frame_${fa}.hex\"" \
        -DFRAME_B_FILE="\"tb/vectors/frame_${fb}.hex\"" \
        -DPACKET_A0_FILE="\"tb/vectors/packet_${fa}_${block}.hex\"" \
        -DPACKET_B1_FILE="\"tb/vectors/packet_${fb}_${block}_ctr1.hex\"" \
        -DPACKET_A2_FILE="\"tb/vectors/packet_${fa}_${block}_ctr2.hex\"" \
        -DCASE_NAME="\"${label}\"" \
        -DSIZE_CODE="${code}" -DPKT_LEN="${pktlen}" -DSPACING="${spacing}" \
        rtl/crc8.v rtl/frame_packer.v rtl/block_avg.v rtl/blockbuf.v rtl/pg_core.v tb/tb_core.v; then
        echo "FAIL: ${label} did not compile"
        failed=$((failed + 1))
        return
    fi

    local out
    out=$(vvp build/core_tb)
    echo "$out" | grep -E "^(PASS|FAIL|ERROR)"
    if ! echo "$out" | grep -q "^PASS"; then
        failed=$((failed + 1))
    fi
}

run_case 0 8  2404 1  random   gradient
run_case 0 8  2404 4  checker  white
run_case 1 16 604  1  random   gradient
run_case 1 16 604  4  checker  white
run_case 1 16 604  16 gradient random
run_case 2 32 144  1  random   gradient
run_case 2 32 144  4  checker  white

echo "----"
if [ "$failed" -eq 0 ]; then
    echo "ALL PASS: $total core cases"
else
    echo "$failed of $total core cases FAILED"
    exit 1
fi
