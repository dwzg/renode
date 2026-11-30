#!/usr/bin/env bash
#
# Copyright (c) 2026 Antmicro
#
# This file is licensed under the MIT License.
# Full license text is available in 'licenses/MIT.txt'.
#
# Runs a named set of benchmark configurations for the given builds.
#
#   tools/perf/suite.sh <suite> <json-out> NAME=DIR [NAME=DIR ...]
#
# Suites: w1 (multi-machine), w1-quick (W1a at 20 us only), w2, w3, w4.
# Environment: REPS (default 6), EXTRA (extra arguments for renode_bench.py).

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SUITE="$1"; JSON="$2"; shift 2
BUILDS=()
for b in "$@"; do BUILDS+=(--build "$b"); done
# per-build monitor commands, e.g. POST_BUILD='new:emulation SetGlobalSerialExecutionOnTimeSourceThread true'
IFS=';' read -r -a PB <<< "${POST_BUILD:-}"
for c in "${PB[@]:-}"; do [[ -n "$c" ]] && BUILDS+=(--post-build "$c"); done
REPS="${REPS:-6}"
W="$HERE/workloads"

bench() {
    local label="$1"; shift
    echo "== $label"
    python3 "$HERE/renode_bench.py" "${BUILDS[@]}" --reps "$REPS" --label "$label" --json "$JSON" ${EXTRA:-} "$@" | grep "±"
}

case "$SUITE" in
w1-quick)
    bench "W1a pair serial 20us" --workload "$W/w1_ble_pair.resc" --warmup 0.5 --measure 8 \
        --post "emulation SetGlobalSerialExecution true" --post 'emulation SetGlobalQuantum "0.00002"'
    ;;
w1)
    for q in 0.00002 0.0001; do
        us=$(python3 -c "print(round($q*1e6))")
        bench "W1a pair serial ${us}us" --workload "$W/w1_ble_pair.resc" --warmup 0.5 --measure 8 \
            --post "emulation SetGlobalSerialExecution true" --post "emulation SetGlobalQuantum \"$q\""
    done
    for m in central peripheral; do
        bench "W1s $m alone 20us" --workload "$W/w1_single_$m.resc" --warmup 0.5 --measure 8 \
            --post "emulation SetGlobalSerialExecution true" --post 'emulation SetGlobalQuantum "0.00002"'
    done
    bench "W1b nrf+stm32 hub serial 20us" --workload "$W/w1_nrf_stm32_hub.resc" --warmup 0.5 --measure 2 \
        --post "emulation SetGlobalSerialExecution true" --post 'emulation SetGlobalQuantum "0.00002"'
    ;;
w2)
    for m in 0 1; do
        bench "W2 MPU context switch mode $m" --workload "$W/w2_mpu_ctxswitch_mode$m.resc" --warmup 0.5 --measure "${W2_MEASURE:-5}"
    done
    ;;
w3)
    bench "W3 Cortex-A53 Linux boot" --workload "$W/w3_cortex_a53_linux.resc" --warmup 0 --measure "${W3_MEASURE:-10}"
    ;;
w4)
    for w in "$W"/w4_*.resc; do
        bench "W4 $(basename "$w" .resc)" --workload "$w" --warmup 0.2 --measure "${W4_MEASURE:-3}"
    done
    ;;
*)
    echo "unknown suite: $SUITE" >&2; exit 1
    ;;
esac
