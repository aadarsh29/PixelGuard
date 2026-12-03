#!/usr/bin/env bash
# Runs tb_frame_packer on every exported case. `make test-packer` calls this.
cd "$(dirname "$0")/.." || exit 1
mkdir -p build
failed=0
total=0

# run_case <frame name> <block size> <size code> <blocks> <packet bytes> <frame counter> <file suffix>
run_case() {
    local name=$1 block=$2 code=$3 nblocks=$4 pktlen=$5 ctr=$6 suffix=$7
    local label="${name}_${block}${suffix}"
    total=$((total + 1))

    if ! iverilog -g2005 -Wall -o build/packer_tb \
        -DMEANS_FILE="\"tb/vectors/means_${name}_${block}.hex\"" \
        -DPACKET_FILE="\"tb/vectors/packet_${name}_${block}${suffix}.hex\"" \
        -DCASE_NAME="\"${label}\"" \
        -DSIZE_CODE="${code}" -DNBLOCKS="${nblocks}" -DPKT_LEN="${pktlen}" -DFRAME_CTR="${ctr}" \
        rtl/crc8.v rtl/frame_packer.v tb/tb_frame_packer.v; then
        echo "FAIL: ${label} did not compile"
        failed=$((failed + 1))
        return
    fi

    local out
    out=$(vvp build/packer_tb)
    echo "$out" | grep -E "^(PASS|FAIL|ERROR)"
    if ! echo "$out" | grep -q "^PASS"; then
        failed=$((failed + 1))
    fi
}

for name in white black gradient checker random; do
    run_case "$name" 8  0 1200 2404 0 ""
    run_case "$name" 16 1 300  604  0 ""
    run_case "$name" 32 2 70   144  0 ""
done
run_case random 8  0 1200 2404 45 "_ctr45"
run_case random 16 1 300  604  45 "_ctr45"
run_case random 32 2 70   144  45 "_ctr45"

echo "----"
if [ "$failed" -eq 0 ]; then
    echo "ALL PASS: $total packer cases"
else
    echo "$failed of $total packer cases FAILED"
    exit 1
fi
