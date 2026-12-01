#!/usr/bin/env bash
#
# Copyright (c) 2026 Antmicro
#
# This file is licensed under the MIT License.
# Full license text is available in 'licenses/MIT.txt'.
#
# Tests the instruction emitters of tlib's aarch64 TCG backend by running what they emit (arm64 hosts only).
#
#   tools/perf/aarch64_backend_test/run.sh <path to tlib>
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TLIB="$(cd "$1" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

FUNCTIONS=(tcg_out_movi tcg_out_movi32 tcg_out_movi_bits tcg_out_bitfield_move tcg_out_lsr_imm tcg_out_lsl_imm
    tcg_out_asr_imm tcg_out_sign_extend tcg_out_ld_reg_offset tcg_out_ldst_imm_offset tcg_out_ld_offset
    tcg_out_st_reg_offset tcg_out_st_offset tcg_out_subs_shift_reg tcg_out_cmp_shift_reg tcg_out_cmp
    tcg_out_addsub_imm12 tcg_out_cmpi tcg_out_add_shift_reg tcg_out_add_reg tcg_out_add_imm tcg_out_sub_shift_reg
    tcg_out_sub_reg tcg_out_sub_imm tcg_encode_logical_imm tcg_out_logical_imm tcg_out_and_reg tcg_out_and_imm
    tcg_out_or_reg tcg_out_or_imm tcg_out_xor_shift_reg tcg_out_xor_reg tcg_out_xor_imm)

cd "$WORK"
python3 "$HERE/extract.py" "$TLIB/tcg/aarch64/tcg-target.c" "${FUNCTIONS[@]}" > emitters.inc
cc -O1 -Wall -Wno-unused-function -I. -o gen "$HERE/gen.c"
./gen
sed -n 's/^{ \(case[0-9]*\),.*/DECLARE(\1)/p' cases.inc > cases.decl
cc -O1 -Wall -I. -o run "$HERE/run.c" cases.s
./run

TLB_FUNCTIONS=(tcg_out_mov tcg_out_bitfield_move tcg_out_add_shift_reg tcg_out_add_reg tcg_out_addsub_imm12 tcg_out_add_imm
    tcg_out_movi tcg_out_movi32 tcg_out_movi_bits tcg_out_sign_extend tcg_out_ld_reg_offset tcg_out_ldst_imm_offset
    tcg_out_ld_offset tcg_out_st_reg_offset tcg_encode_logical_imm tcg_out_logical_imm tcg_out_and_reg tcg_out_and_imm
    tcg_out_subs_shift_reg tcg_out_cmp_shift_reg tcg_out_cmp tcg_out_b tcg_out_b_cond tcg_out_blr tcg_out_bswap
    width_to_tcg_type tcg_out_mb reloc_condbr_19 reloc_jump26 tcg_out_tlb_lookup tcg_qemu_st_uses_tlb tcg_out_qemu_st
    tcg_out_qemu_ld)
python3 "$HERE/extract.py" "$TLIB/tcg/aarch64/tcg-target.c" "${TLB_FUNCTIONS[@]}" > emitters.inc
for config in "-DTARGET_LONG_BITS=32" "-DTARGET_LONG_BITS=64" "-DTARGET_LONG_BITS=32 -DTARGET_WORDS_BIGENDIAN" \
    "-DTARGET_LONG_BITS=64 -DTARGET_WORDS_BIGENDIAN"; do
    cc -O1 -Wall -Wno-unused-function -Wno-unused-const-variable -Wno-unused-variable -I. -I"$HERE" $config -o gen_tlb "$HERE/gen_tlb.c"
    ./gen_tlb
    cc -O1 -Wall -I. -I"$HERE" $config -o run_tlb "$HERE/run_tlb.c" tlb_cases.s
    ./run_tlb
done
