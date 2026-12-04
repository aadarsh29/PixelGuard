#!/usr/bin/env bash
# Runs tb_block_avg on 9 cases. `make test-avg` calls this.
# Each case uses a different block size, pixel spacing and pair of frames.
cd "$(dirname "$0")/.." || exit 1
mkdir -p build
failed=0
total=0

# run_case <size code> <block size> <blocks> <spacing> <frame A> <frame B>
run_case() {
    local code=$1 block=$2 nblocks=$3 spacing=$4 fa=$5 fb=$6
    local label="${block}x${block}_${fa}-${fb}_every${spacing}clk"
    total=$((total + 1))

    if ! iverilog -g2005 -Wall -o build/avg_tb \
        -DFRAME_A_FILE="\"tb/vectors/frame_${fa}.hex\"" \
        -DFRAME_B_FILE="\"tb/vectors/frame_${fb}.hex\"" \
        -DMEANS_A_FILE="\"tb/vectors/means_${fa}_${block}.hex\"" \
        -DMEANS_B_FILE="\"tb/vectors/means_${fb}_${block}.hex\"" \
        -DCASE_NAME="\"${label}\"" \
        -DSIZE_CODE="${code}" -DNBLOCKS="${nblocks}" -DSPACING="${spacing}" \
        rtl/block_avg.v tb/tb_block_avg.v; then
        echo "FAIL: ${label} did not compile"
        failed=$((failed + 1))
        return
    fi

    local out
    out=$(vvp build/avg_tb)
    echo "$out" | grep -E "^(PASS|FAIL|ERROR)"
    if ! echo "$out" | grep -q "^PASS"; then
        failed=$((failed + 1))
    fi
}

for spec in "0 8 1200" "1 16 300" "2 32 70"; do
    set -- $spec
    run_case "$1" "$2" "$3" 1  random   white
    run_case "$1" "$2" "$3" 3  gradient checker
    run_case "$1" "$2" "$3" 16 checker  random
done

echo "----"
if [ "$failed" -eq 0 ]; then
    echo "ALL PASS: $total averager cases"
else
    echo "$failed of $total averager cases FAILED"
    exit 1
fi
