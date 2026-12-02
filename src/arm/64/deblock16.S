/*
 * Copyright © 2026, Arm Limited
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are met:
 *
 * 1. Redistributions of source code must retain the above copyright notice,
 *    this list of conditions and the following disclaimer.
 *
 * 2. Redistributions in binary form must reproduce the above copyright notice,
 *    this list of conditions and the following disclaimer in the documentation
 *    and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE
 * LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#include "src/arm/asm.S"
#include "util.S"

#include "deblock_tmpl.S"

// void setup_thr_rows_sb64_seg_16bpc_neon(
//     pixel (*thr_dst)[16 * 16], const uint8_t *const segmap,
//     const ptrdiff_t seg_stride, const uint16_t (*const mask)[5][4],
//     const pixel thr_lut[2][16],
//     /*const*/ pixel above_thr_lut[2][16], const int h4, const int w4);
function setup_thr_rows_sb64_seg_16bpc_neon, export=1
        // above_q_thr
        movi            v0.4s,   #0
        movi            v1.4s,   #0
        // above_side_thr
        movi            v2.4s,   #0
        movi            v3.4s,   #0

        // Skip if above_thr_lut is null.
        cbz             x5,  2f

        // q_lut (v4/v5) and side_lut (v6/v7)
        ld1             {v4.8h, v5.8h, v6.8h, v7.8h}, [x5]
        sub             x9,  x1,  x2
        movi            v19.16b, #1
        cmp             w7,  #8
        b.gt            1f

        ldr             d16, [x9]                       // seg_ids
        shl             v17.8b,  v16.8b,  #1
        add             v18.8b,  v17.8b,  v19.8b
        zip1            v16.16b, v17.16b, v18.16b
        tbl             v0.16b, {v4.16b, v5.16b}, v16.16b
        tbl             v2.16b, {v6.16b, v7.16b}, v16.16b
        b               2f
1:
        ldr             q16, [x9]                       // seg_ids
        shl             v17.16b, v16.16b, #1
        add             v18.16b, v17.16b, v19.16b
        zip1            v16.16b, v17.16b, v18.16b
        zip2            v17.16b, v17.16b, v18.16b
        tbl             v0.16b, {v4.16b, v5.16b}, v16.16b
        tbl             v1.16b, {v4.16b, v5.16b}, v17.16b
        tbl             v2.16b, {v6.16b, v7.16b}, v16.16b
        tbl             v3.16b, {v6.16b, v7.16b}, v17.16b
2:
        // q_lut (v4/v5) and side_lut (v6/v7)
        ld1             {v4.16b, v5.16b, v6.16b, v7.16b}, [x4]

        b               setup_thr_sb64_seg_16bpc_neon_common
endfunc

// v0: previous / above q_lut (low)
// v1: previous / above q_lut (high)
// v2: previous / above side_lut (low)
// v3: previous / above side_lut (high)
// v4: q_lut (low)
// v5: q_lut (high)
// v6: side_lut (low)
// v7: side_lut (high)
function setup_thr_sb64_seg_16bpc_neon_common
        stp             d8,  d9,  [sp, #-48]!
        stp             d10, d11, [sp, #16]
        stp             d12, d13, [sp, #32]

        cmp             w7,  #8

        movrel          x9,  X(deblock_comparisons)
        // Byte offset for 16-bit seg_ids tbl.
        movi            v12.16b, #1
        add             x3,  x3,  #32
        ldp             q30, q31, [x9]

        // -3: the conditional shift to apply using ushl.
        movi            v13.16b, #253

        b.le            4f
        cmp             w6,  #2
        b.lt            2f
1:
        // Two rows' instructions are interleaved.
        // Each row has its invariants computed at the start:
        // - Segment IDs: v23/27, v8/11
        // - Bitmasks: v28/29, v9/10
        // Rows are then processed one half at a time, to account for register
        // pressure from the function-scoped and row-scoped invariants.
        sub             w6,  w6,  #2
        ldr             q23, [x1]
        ldr             q8,  [x1, x2]
        add             x1,  x1,  x2, lsl #1

        add             v26.16b, v23.16b, v23.16b
        ldr             h24, [x3], #40                  // Load mask.
        shl             v9.16b,  v8.16b,  #1
        add             v27.16b, v26.16b, v12.16b
        // Bitmask governing whether to shift the results or not computed from
        // this tbl and the following cmtst.
        tbl             v24.16b, {v24.16b}, v31.16b
        add             v10.16b, v9.16b,  v12.16b
        zip1            v23.16b, v26.16b, v27.16b
        zip2            v27.16b, v26.16b, v27.16b

        cmtst           v24.16b, v24.16b, v30.16b
        zip1            v8.16b,  v9.16b,  v10.16b
        zip2            v11.16b, v9.16b,  v10.16b
        and             v24.16b, v24.16b, v13.16b

        tbl             v16.16b, {v4.16b, v5.16b}, v23.16b
        tbl             v18.16b, {v6.16b, v7.16b}, v23.16b

        sxtl2           v29.8h,  v24.16b
        sxtl            v28.8h,  v24.8b

        ldr             h9,  [x3], #40

        // umin performs `cur_[q|side]_thr && prev_[q|side]_thr`: if either is
        // zero, the result will be zero, else the arbitrary non-zero lowest
        // value. cmeq will then convert the results into a lanewise bitmask.
        umin            v20.8h,  v16.8h,  v0.8h
        umin            v24.8h,  v18.8h,  v2.8h
        // Results if the `&&` condition is false.
        orr             v21.16b, v16.16b, v0.16b
        orr             v25.16b, v18.16b, v2.16b
        // Results if the `&&` condition is true.
        urhadd          v22.8h,  v16.8h,  v0.8h
        urhadd          v26.8h,  v18.8h,  v2.8h
        cmeq            v20.8h,  v20.8h,  #0
        cmeq            v24.8h,  v24.8h,  #0

        // Bitmask governing whether to shift the results or not computed from
        // this tbl and the following cmtst.
        tbl             v9.16b, {v9.16b}, v31.16b

        bsl             v20.16b, v21.16b, v22.16b       // edge_q_thr
        bsl             v24.16b, v25.16b, v26.16b       // edge_side_thr

        cmtst           v9.16b,  v9.16b,  v30.16b

        ushl            v20.8h,  v20.8h,  v28.8h        // edge_q_thr
        ushl            v24.8h,  v24.8h,  v28.8h        // edge_side_thr

        and             v9.16b,  v9.16b,  v13.16b

        cmgt            v26.8h,  v24.8h,  #0

        sxtl2           v10.8h,  v9.16b
        sxtl            v9.8h,   v9.8b

        and             v20.16b, v20.16b, v26.16b

        tbl             v17.16b, {v4.16b, v5.16b}, v27.16b
        tbl             v19.16b, {v6.16b, v7.16b}, v27.16b

        str             q20,  [x0]                      // thr_dst[0]
        str             q24,  [x0, #512]                // thr_dst[1]

        tbl             v0.16b, {v4.16b, v5.16b}, v8.16b
        tbl             v2.16b, {v6.16b, v7.16b}, v8.16b

        umin            v20.8h,  v17.8h,  v1.8h
        umin            v24.8h,  v19.8h,  v3.8h
        orr             v21.16b, v17.16b, v1.16b
        orr             v25.16b, v19.16b, v3.16b
        urhadd          v22.8h,  v17.8h,  v1.8h
        urhadd          v26.8h,  v19.8h,  v3.8h
        cmeq            v20.8h,  v20.8h,  #0
        cmeq            v24.8h,  v24.8h,  #0

        tbl             v1.16b, {v4.16b, v5.16b}, v11.16b
        tbl             v3.16b, {v6.16b, v7.16b}, v11.16b

        bsl             v20.16b, v21.16b, v22.16b       // edge_q_thr
        bsl             v24.16b, v25.16b, v26.16b       // edge_side_thr

        umin            v27.8h,  v16.8h,  v0.8h
        umin            v28.8h,  v18.8h,  v2.8h
        orr             v21.16b, v16.16b, v0.16b
        orr             v25.16b, v18.16b, v2.16b
        urhadd          v8.8h,   v16.8h,  v0.8h
        urhadd          v26.8h,  v18.8h,  v2.8h
        cmeq            v27.8h,  v27.8h,  #0
        cmeq            v28.8h,  v28.8h,  #0

        ushl            v20.8h,  v20.8h,  v29.8h        // edge_q_thr
        ushl            v24.8h,  v24.8h,  v29.8h        // edge_side_thr

        bsl             v27.16b, v21.16b, v8.16b        // edge_q_thr
        bsl             v28.16b, v25.16b, v26.16b       // edge_side_thr

        cmgt            v26.8h,  v24.8h,  #0

        ushl            v28.8h,  v28.8h,  v9.8h         // edge_side_thr
        ushl            v27.8h,  v27.8h,  v9.8h         // edge_q_thr

        and             v20.16b, v20.16b, v26.16b

        cmgt            v26.8h,  v28.8h,  #0

        str             q24, [x0, #528]                 // thr_dst[1]
        str             q20, [x0, #16]                  // thr_dst[0]

        and             v27.16b, v27.16b, v26.16b

        umin            v20.8h,  v1.8h,   v17.8h
        umin            v24.8h,  v3.8h,   v19.8h
        orr             v21.16b, v1.16b,  v17.16b
        orr             v25.16b, v3.16b,  v19.16b
        urhadd          v22.8h,  v1.8h,   v17.8h
        urhadd          v26.8h,  v3.8h,   v19.8h
        cmeq            v20.8h,  v20.8h,  #0
        cmeq            v24.8h,  v24.8h,  #0

        str             q27, [x0, #(2 * DST_STRIDE)]
        str             q28, [x0, #(2 * DST_STRIDE + 512)]

        bsl             v20.16b, v21.16b, v22.16b       // edge_q_thr
        bsl             v24.16b, v25.16b, v26.16b       // edge_side_thr

        ushl            v20.8h,  v20.8h,  v10.8h        // edge_q_thr
        ushl            v24.8h,  v24.8h,  v10.8h        // edge_side_thr

        cmp             w6,  #1

        cmgt            v26.8h,  v24.8h,  #0
        and             v20.16b, v20.16b, v26.16b

        str             q20, [x0, #(2 * DST_STRIDE + 16)]
        str             q24, [x0, #(2 * DST_STRIDE + 528)]
        add             x0,  x0,  #(4 * DST_STRIDE)

        b.gt            1b
        b.lt            3f
        // Fallthrough for single row.
2:
        ldr             q23, [x1]
        ldr             h24, [x3]                       // Load mask.
        shl             v26.16b, v23.16b, #1
        // Bitmask governing whether to shift the results or not computed from
        // this tbl and the following cmtst.
        tbl             v24.16b, {v24.16b}, v31.16b
        add             v27.16b, v26.16b, v12.16b
        cmtst           v24.16b, v24.16b, v30.16b
        zip1            v23.16b, v26.16b, v27.16b
        zip2            v27.16b, v26.16b, v27.16b

        and             v24.16b, v24.16b, v13.16b

        tbl             v16.16b, {v4.16b, v5.16b}, v23.16b
        tbl             v18.16b, {v6.16b, v7.16b}, v23.16b

        sxtl2           v29.8h,  v24.16b
        sxtl            v28.8h,  v24.8b

        tbl             v17.16b, {v4.16b, v5.16b}, v27.16b
        tbl             v19.16b, {v6.16b, v7.16b}, v27.16b

        // umin performs `cur_[q|side]_thr && prev_[q|side]_thr`: if either is
        // zero, the result will be zero, else the arbitrary non-zero lowest
        // value. cmeq will then convert the results into a lanewise bitmask.
        umin            v20.8h,  v16.8h,  v0.8h
        umin            v24.8h,  v18.8h,  v2.8h
        // Results if the `&&` condition is false.
        orr             v21.16b, v16.16b, v0.16b
        orr             v25.16b, v18.16b, v2.16b
        // Results if the `&&` condition is true.
        urhadd          v22.8h,  v16.8h,  v0.8h
        urhadd          v26.8h,  v18.8h,  v2.8h
        cmeq            v20.8h,  v20.8h,  #0
        cmeq            v24.8h,  v24.8h,  #0

        umin            v30.8h,  v17.8h,  v1.8h
        umin            v31.8h,  v19.8h,  v3.8h
        orr             v8.16b,  v17.16b, v1.16b
        orr             v9.16b,  v19.16b, v3.16b
        urhadd          v10.8h,  v17.8h,  v1.8h
        urhadd          v11.8h,  v19.8h,  v3.8h
        cmeq            v30.8h,  v30.8h,  #0
        cmeq            v31.8h,  v31.8h,  #0

        bsl             v20.16b, v21.16b, v22.16b       // edge_q_thr
        bsl             v24.16b, v25.16b, v26.16b       // edge_side_thr

        bsl             v30.16b, v8.16b,  v10.16b       // edge_q_thr
        bsl             v31.16b, v9.16b,  v11.16b       // edge_side_thr

        ushl            v24.8h,  v24.8h,  v28.8h        // edge_side_thr
        ushl            v20.8h,  v20.8h,  v28.8h        // edge_q_thr

        cmgt            v26.8h,  v24.8h,  #0

        ushl            v31.8h,  v31.8h,  v29.8h        // edge_side_thr
        ushl            v30.8h,  v30.8h,  v29.8h        // edge_q_thr

        and             v20.16b, v20.16b, v26.16b

        cmgt            v26.8h,  v31.8h,  #0
        and             v30.16b, v30.16b, v26.16b

        stp             q20, q30, [x0]
        stp             q24, q31, [x0, #512]
        b               3f
4:
        cmp             w6,  #2
        b.lt            2f
1:
        // Two rows' instructions are interleaved.
        // Each row has its invariants computed at the start:
        // - Segment IDs: v23, v8
        // - Bitmasks: v28, v9
        // Only the low half of the row is processed, as w4 <= 8.
        sub             w6,  w6,  #2
        ldr             d23, [x1]
        ldr             d8,  [x1, x2]
        add             x1,  x1,  x2, lsl #1

        add             v26.16b, v23.16b, v23.16b
        ldr             h24, [x3], #40                  // Load mask.
        shl             v9.16b,  v8.16b,  #1
        add             v27.16b, v26.16b, v12.16b
        tbl             v24.16b, {v24.16b}, v31.16b
        add             v10.16b, v9.16b,  v12.16b
        zip1            v23.16b, v26.16b, v27.16b

        // For this block, each instruction is alternating between processing
        // row 1 and row 2.
        // Bitmask governing whether to shift the results or not.
        cmtst           v24.8b,  v24.8b,  v30.8b
        zip1            v8.16b,  v9.16b,  v10.16b
        tbl             v16.16b, {v4.16b, v5.16b}, v23.16b
        and             v24.8b,  v24.8b,  v13.8b
        tbl             v18.16b, {v6.16b, v7.16b}, v23.16b
        ldr             h9, [x3], #40                   // Load mask.
        sxtl            v28.8h,  v24.8b

        // umin performs `cur_[q|side]_thr && prev_[q|side]_thr`: if either is
        // zero, the result will be zero, else the arbitrary non-zero lowest
        // value. cmeq will then convert the results into a lanewise bitmask.
        umin            v20.8h,  v16.8h,  v0.8h
        umin            v24.8h,  v18.8h,  v2.8h
        // Results if the `&&` condition is false.
        orr             v21.16b, v16.16b, v0.16b
        orr             v25.16b, v18.16b, v2.16b
        // Results if the `&&` condition is true.
        urhadd          v22.8h,  v16.8h,  v0.8h
        urhadd          v26.8h,  v18.8h,  v2.8h
        cmeq            v20.8h,  v20.8h,  #0
        cmeq            v24.8h,  v24.8h,  #0

        tbl             v0.16b,  {v4.16b, v5.16b}, v8.16b
        tbl             v2.16b,  {v6.16b, v7.16b}, v8.16b

        tbl             v9.16b, {v9.16b}, v31.16b

        bsl             v20.16b, v21.16b, v22.16b       // edge_q_thr
        bsl             v24.16b, v25.16b, v26.16b       // edge_side_thr

        cmtst           v9.8b,   v9.8b,   v30.8b

        umin            v10.8h,  v16.8h,  v0.8h
        umin            v11.8h,  v18.8h,  v2.8h
        orr             v21.16b, v16.16b, v0.16b
        orr             v25.16b, v18.16b, v2.16b
        urhadd          v8.8h,   v16.8h,  v0.8h
        urhadd          v26.8h,  v18.8h,  v2.8h
        cmeq            v10.8h,  v10.8h,  #0
        cmeq            v11.8h,  v11.8h,  #0

        and             v9.8b,   v9.8b,   v13.8b

        ushl            v20.8h,  v20.8h,  v28.8h        // edge_q_thr
        ushl            v24.8h,  v24.8h,  v28.8h        // edge_side_thr

        sxtl            v9.8h,   v9.8b
        bsl             v10.16b, v21.16b, v8.16b        // edge_q_thr
        bsl             v11.16b, v25.16b, v26.16b       // edge_side_thr

        cmgt            v26.8h,  v24.8h,  #0

        ushl            v10.8h,  v10.8h,  v9.8h         // edge_q_thr
        ushl            v11.8h,  v11.8h,  v9.8h         // edge_side_thr

        and             v20.16b, v20.16b, v26.16b
        cmgt            v26.8h,  v11.8h,  #0

        str             q24, [x0, #512]
        str             q20, [x0]

        and             v10.16b, v10.16b, v26.16b
        cmp             w6,  #1

        str             q11, [x0, #(2 * DST_STRIDE + 512)]
        str             q10, [x0, #(2 * DST_STRIDE)]

        add             x0,  x0,  #(4 * DST_STRIDE)

        b.gt            1b
        b.lt            3f
        // Fallthrough for single row.
2:
        ldr             d23, [x1]
        ldr             h24, [x3]                       // Load mask.
        add             v26.16b, v23.16b, v23.16b
        add             v27.16b, v26.16b, v12.16b
        // Bitmask governing whether to shift the results or not computed from
        // this tbl and the following cmtst/and.
        tbl             v24.16b, {v24.16b}, v31.16b
        zip1            v23.16b, v26.16b, v27.16b

        tbl             v16.16b, {v4.16b, v5.16b}, v23.16b
        tbl             v18.16b, {v6.16b, v7.16b}, v23.16b

        cmtst           v28.8b,  v24.8b,  v30.8b

        // umin performs `cur_[q|side]_thr && prev_[q|side]_thr`: if either is
        // zero, the result will be zero, else the arbitrary non-zero lowest
        // value. cmeq will then convert the results into a lanewise bitmask.
        umin            v20.8h,  v16.8h,  v0.8h
        umin            v24.8h,  v18.8h,  v2.8h
        // Results if the `&&` condition is false.
        orr             v21.16b, v16.16b, v0.16b
        orr             v25.16b, v18.16b, v2.16b
        // Results if the `&&` condition is true.
        urhadd          v22.8h,  v16.8h,  v0.8h
        urhadd          v26.8h,  v18.8h,  v2.8h
        cmeq            v20.8h,  v20.8h,  #0
        cmeq            v24.8h,  v24.8h,  #0

        and             v28.8b,  v28.8b,  v13.8b

        bsl             v20.16b, v21.16b, v22.16b       // edge_q_thr
        bsl             v24.16b, v25.16b, v26.16b       // edge_side_thr

        sxtl            v28.8h,  v28.8b

        ushl            v20.8h,  v20.8h,  v28.8h        // edge_q_thr
        ushl            v24.8h,  v24.8h,  v28.8h        // edge_side_thr

        cmgt            v26.8h,  v24.8h,  #0
        and             v20.16b, v20.16b, v26.16b

        str             q24, [x0, #512]
        str             q20, [x0]
3:
        ldp             d12, d13, [sp, #32]
        ldp             d10, d11, [sp, #16]
        ldp             d8,  d9,  [sp], #48
        ret
endfunc

// void setup_thr_cols_sb64_seg_16bpc_neon(pixel (*thr_dst)[16 * 16],
//                                         const uint8_t *const segmap,
//                                         const ptrdiff_t seg_stride,
//                                         const uint16_t (*const mask)[5][4],
//                                         const pixel thr_lut[2][16],
//                                         pixel (*left_thr)[16],
//                                         const int w4, const int h4)
function setup_thr_cols_sb64_seg_16bpc_neon, export=1
        add             x9,  x1,  x2
        lsl             x12, x2,  #2
        lsl             x2,  x2,  #1
        sub             sp,  sp,  #256

        transpose_segmap

        // prev_q_thr (v0/v1) and prev_side_thr (v2/v3)
        ld1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x5]
        // q_lut (v4/v5) and side_lut (v6/v7)
        ld1             {v4.8h, v5.8h, v6.8h, v7.8h}, [x4]

        mov             x1,  sp
        mov             x15, x30
        bl              setup_thr_sb64_seg_16bpc_neon_common
        // Save cur_q_thr and cur_side_thr of the last row, for the next
        // call.
        add             sp,  sp,  #256
        cbz             w6,  1f
        // There are an odd number of transposed rows, so the last iteration
        // is in v16..v19, not v0..v3
        st1             {v16.8h, v17.8h, v18.8h, v19.8h}, [x5]
        ret             x15
1:
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x5]
        ret             x15
endfunc

// void dav2d_setup_thr_rows_sb64_dq_16bpc_neon(
//     pixel (*thr_dst)[16 * 16], const uint16_t (*const mask)[5][4],
//     const pixel thr_lut[2][16], const int h4, const int w4,
//     /*const*/ pixel above_thr_lut[2][16])
function setup_thr_rows_sb64_dq_16bpc_neon, export=1
        ldrh            w9,  [x2]                           // cur_q_thr
        ldrh            w10, [x2, #32]                      // cur_side_thr

        ldrel           d4,  x7,  X(deblock_comparisons)
        add             x1,  x1,  #32
        // -3: the conditional shift to apply using ushl.
        movi            v2.8h,   #253
        // Post-increment register for the mask load `ld1r`s.
        mov             x13, #40

        ldrh            w11, [x5]                           // prev_q_thr
        ldrh            w12, [x5, #32]                      // prev_side_thr

        uxtl            v4.8h,   v4.8b

        ld1r            {v24.8h}, [x1], x13                 // Load mask.
        // a_edge_q_thr and a_edge_side_thr
        // Unconditionally compute `prev | cur`, and reuse the result when both
        // q and side thresholds are non-zero to compute the average (orr + eor
        // + sub implements `(cur + prev + 1) / 2`).
        orr             w6,  w11, w9
        orr             w7,  w12, w10
        cbz             w9,  1f
        cbz             w11, 1f

        // Average prev_q_thr and cur_q_thr.
        eor             w11, w11, w9
        sub             w6,  w6,  w11, lsr #1
1:
        cbz             w10, 1f
        cbz             w12, 1f

        // Average prev_side_thr and cur_side_thr.
        eor             w12, w12, w10
        sub             w7,  w7,  w12, lsr #1
1:
        shl             v5.8h,   v4.8h,   #8

        dup             v16.8h,  w6
        dup             v20.8h,  w7

        cmtst           v28.8h,  v24.8h,  v5.8h
        cmtst           v24.8h,  v24.8h,  v4.8h

        // Compute the shifted thresholds into a different register
        // unconditionally, to reuse these calculations in the loop by selecting
        // which vector to take values from based on the mask.
        lsr             w6,  w9,  #3                        // cur_q_thr_shft
        lsr             w7,  w10, #3                        // cur_side_thr_shft

        // For the first row, it's better to conditionally shift the values
        // instead using `ushl` (saving four `bit` instructions).
        and             v24.16b, v2.16b,  v24.16b
        and             v28.16b, v2.16b,  v28.16b

        sub             w3,  w3,  #1
        // If the side threshold is zero, zero out the q threshold.
        cmp             w7,  #0
        csel            w6,  wzr, w6,  eq
        cmp             w10, #0
        // Keep w9 unchanged so we can store it later in the cols variant.
        csel            w14, wzr, w9,  eq

        cmp             w4,  #8
        b.le            3f

        ushl            v26.8h,  v20.8h,  v28.8h
        ushl            v20.8h,  v20.8h,  v24.8h           // a_edge_side_thr
        ushl            v25.8h,  v16.8h,  v28.8h
        ushl            v16.8h,  v16.8h,  v24.8h           // a_edge_q_thr

        // Zero out corresponding q thresholds when the side thresholds are
        // zero, using cmgt + and.
        cmgt            v3.8h,   v20.8h,  #0
        cmgt            v27.8h,  v26.8h,  #0

        cmp             w3,  #1

        and             v16.16b, v16.16b, v3.16b
        and             v25.16b, v25.16b, v27.16b

        dup             v6.8h,   w14
        dup             v7.8h,   w10
        dup             v21.8h,  w6
        dup             v22.8h,  w7

        stp             q20, q26, [x0, #512]
        stp             q16, q25, [x0], #(2 * DST_STRIDE)
        b.lt            4f
        b.eq            2f
        // Fallthrough when more than two rows are left.
1:
        // Two rows interleaved.
        // Load masks.
        ld1r            {v1.8h}, [x1], x13
        sub             w3,  w3,  #2
        ld1r            {v3.8h}, [x1], x13

        // Select whether the shifted or unshifted thresholds should be used.
        cmtst           v0.8h,   v1.8h,   v4.8h
        cmtst           v1.8h,   v1.8h,   v5.8h
        cmtst           v2.8h,   v3.8h,   v4.8h
        cmtst           v3.8h,   v3.8h,   v5.8h

        mov             v24.16b, v0.16b
        mov             v25.16b, v1.16b
        mov             v26.16b, v2.16b
        mov             v27.16b, v3.16b

        bsl             v2.16b,  v21.16b, v6.16b
        bsl             v3.16b,  v21.16b, v6.16b
        bsl             v26.16b, v22.16b, v7.16b
        bsl             v27.16b, v22.16b, v7.16b

        bsl             v0.16b,  v21.16b, v6.16b
        bsl             v1.16b,  v21.16b, v6.16b
        bsl             v24.16b, v22.16b, v7.16b
        bsl             v25.16b, v22.16b, v7.16b

        stp             q26, q27, [x0, #(2 * DST_STRIDE + 512)]
        stp             q2,  q3,  [x0, #(2 * DST_STRIDE)]
        stp             q24, q25, [x0, #512]
        stp             q0,  q1,  [x0], #(4 * DST_STRIDE)
        cmp             w3,  #1
        b.gt            1b
        b.lt            4f
        // Fallthrough for single row.
2:
        ld1r            {v24.8h}, [x1]
        cmtst           v27.8h,  v24.8h,  v5.8h
        cmtst           v26.8h,  v24.8h,  v4.8h
        mov             v25.16b, v27.16b
        mov             v24.16b, v26.16b

        bsl             v27.16b, v22.16b, v7.16b
        bsl             v26.16b, v22.16b, v7.16b
        bsl             v25.16b, v21.16b, v6.16b
        bsl             v24.16b, v21.16b, v6.16b

        stp             q26, q27, [x0, #512]
        stp             q24, q25, [x0]
        ret
3:
        // For widths up to 8, we can skip all high-half processing per
        // iteration.
        ushl            v20.8h,  v20.8h,  v24.8h           // a_edge_side_thr
        ushl            v16.8h,  v16.8h,  v24.8h           // a_edge_q_thr

        // Zero out corresponding q thresholds when the side thresholds are
        // zero, using cmgt + and.
        cmgt            v3.8h,   v20.8h,  #0

        cmp             w3,  #1

        and             v16.16b, v16.16b, v3.16b

        dup             v6.8h,   w14
        dup             v7.8h,   w10
        dup             v21.8h,  w6
        dup             v22.8h,  w7

        str             q20, [x0, #512]
        str             q16, [x0], #(2 * DST_STRIDE)
        b.lt            4f
        b.eq            2f
        // Fallthrough when more than two rows are left.
1:
        // Two rows interleaved.
        // Load masks.
        ld1r            {v0.8h}, [x1], x13
        sub             w3,  w3,  #2
        ld1r            {v2.8h}, [x1], x13

        // Select whether the shifted or unshifted thresholds should be used.
        cmtst           v0.8h,   v0.8h,   v4.8h
        cmtst           v2.8h,   v2.8h,   v4.8h

        mov             v24.16b, v0.16b
        mov             v26.16b, v2.16b

        bsl             v0.16b,  v21.16b, v6.16b
        bsl             v2.16b,  v21.16b, v6.16b

        bsl             v26.16b, v22.16b, v7.16b
        bsl             v24.16b, v22.16b, v7.16b

        str             q26, [x0, #(2 * DST_STRIDE + 512)]
        str             q2,  [x0, #(2 * DST_STRIDE)]
        str             q24, [x0, #512]
        str             q0,  [x0], #(4 * DST_STRIDE)
        cmp             w3,  #1
        b.gt            1b
        b.lt            4f
        // Fallthrough for single row.
2:
        ld1r            {v24.8h}, [x1]
        cmtst           v24.8h,  v24.8h,  v4.8h
        mov             v26.16b, v24.16b

        bsl             v26.16b, v22.16b, v7.16b
        bsl             v24.16b, v21.16b, v6.16b

        str             q26, [x0, #512]
        str             q24, [x0]
4:
        ret
endfunc

// void dav2d_setup_thr_cols_sb64_dq_16bpc_neon(pixel (*thr_dst)[16 * 16],
//                                              const uint16_t (*const mask)[5][4],
//                                              const pixel thr_lut[2][16],
//                                              const int w4, const int h4,
//                                              pixel (*left_thr)[16])
function setup_thr_cols_sb64_dq_16bpc_neon, export=1
        mov             x15, x30
        bl              setup_thr_rows_sb64_dq_16bpc_neon
        strh            w9,  [x5]
        strh            w10, [x5, #32]
        ret             x15
endfunc
