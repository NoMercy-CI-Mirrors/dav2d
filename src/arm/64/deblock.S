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

#define DST_STRIDE (16)

// void setup_thr_rows_sb64_seg_8bpc_neon(
//     pixel (*thr_dst)[16 * 16], const uint8_t *const segmap,
//     const ptrdiff_t seg_stride, const uint16_t (*const mask)[5][4],
//     const pixel thr_lut[2][16],
//     /*const*/ pixel above_thr_lut[2][16], const int h4, const int w4);
function setup_thr_rows_sb64_seg_8bpc_neon, export=1
        movi            v0.4s,   #0
        movi            v1.4s,   #0
        cbz             x5,  1f                             // Skip if above_thr_lut is null.
        sub             x9,  x1,  x2
        ldp             q2,  q3,  [x5]                      // q_lut and side_lut
        ldr             q4,  [x9]                           // seg_ids
        tbl             v0.16b, {v2.16b}, v4.16b
        tbl             v1.16b, {v3.16b}, v4.16b
1:
        b               setup_thr_sb64_seg_8bpc_neon_common
endfunc

.macro setup_thr_sb64_seg_8bpc_neon_common_loop w, t
        cmp             w6,  #2
        b.lt            2f
1:
    .if \w > 8
        ldr             q7,  [x1]
        ldr             q23, [x1, x2]
    .else
        ldr             d7,  [x1]
        ldr             d23, [x1, x2]
    .endif
        sub             w6,  w6,  #2
        add             x1,  x1,  x2, lsl #1
        tbl             v6\t, {v2.16b}, v7\t
        tbl             v7\t, {v3.16b}, v7\t

        ldr             h24, [x3], #40                      // Load mask.

        // umin performs `cur_[q|side]_thr && prev_[q|side]_thr`: if either is zero,
        // the result will be zero, else the arbitrary non-zero lowest value.
        // cmeq will then convert the results into a lanewise bitmask.
        umin            v16\t, v6\t,  v0\t
        umin            v20\t, v7\t,  v1\t
        // Results if the `&&` condition is false.
        orr             v17\t, v6\t,  v0\t
        orr             v21\t, v7\t,  v1\t
        // Bitmask governing whether to shift the results or not computed from
        // this tbl and the following cmtst/and.
        tbl             v24\t, {v24.16b}, v5\t
        // Results if the `&&` condition is true.
        urhadd          v18\t, v6\t,  v0\t
        urhadd          v22\t, v7\t,  v1\t
        cmeq            v16\t, v16\t, #0
        cmeq            v20\t, v20\t, #0

        cmtst           v24\t, v24\t, v4\t

        // Start of the second iteration.
        tbl             v0\t, {v2.16b}, v23\t
        tbl             v1\t, {v3.16b}, v23\t

        // -subpu: -3 or 0, to be used in ushl.
        and             v24\t, v24\t, v25\t

        bsl             v16\t, v17\t, v18\t                 // edge_q_thr
        bsl             v20\t, v21\t, v22\t                 // edge_side_thr

        ldr             h23, [x3], #40                      // Load mask.

        ushl            v16\t, v16\t, v24\t
        ushl            v20\t, v20\t, v24\t

        tbl             v23\t, {v23.16b}, v5\t
        cmgt            v26\t, v20\t, #0

        cmtst           v23\t, v23\t, v4\t

        and             v16\t, v16\t, v26\t

    .if \w > 8
        str             q20, [x0, #256]
        str             q16, [x0]
    .else
        str             d20, [x0, #256]
        str             d16, [x0]
    .endif

        umin            v16\t, v0\t,  v6\t
        umin            v20\t, v1\t,  v7\t
        orr             v17\t, v0\t,  v6\t
        orr             v21\t, v1\t,  v7\t
        and             v23\t, v23\t, v25\t
        urhadd          v18\t, v0\t,  v6\t
        urhadd          v22\t, v1\t,  v7\t
        cmeq            v16\t, v16\t, #0
        cmeq            v20\t, v20\t, #0

        cmp             w6,  #1

        bsl             v16\t, v17\t, v18\t                 // edge_q_thr
        bsl             v20\t, v21\t, v22\t                 // edge_side_thr

        ushl            v16\t, v16\t, v23\t
        ushl            v20\t, v20\t, v23\t

        cmgt            v26\t, v20\t, #0
        and             v16\t, v16\t, v26\t

    .if \w > 8
        str             q20, [x0, #(DST_STRIDE + 256)]
        str             q16, [x0, #DST_STRIDE]
    .else
        str             d20, [x0, #(DST_STRIDE + 256)]
        str             d16, [x0, #DST_STRIDE]
    .endif
        add             x0,  x0,  #(2 * DST_STRIDE)
        b.gt            1b
        b.lt            3f
        // Fallthrough for single row.
2:
    .if \w > 8
        ldr             q7,  [x1]
    .else
        ldr             d7,  [x1]
    .endif
        tbl             v6\t, {v2.16b}, v7\t
        tbl             v7\t, {v3.16b}, v7\t

        ldr             h24, [x3], #40                      // Load mask.

        // umin performs `cur_[q|side]_thr && prev_[q|side]_thr`: if either is zero,
        // the result will be zero, else the arbitrary non-zero lowest value.
        // cmeq will then convert the results into a lanewise bitmask.
        umin            v16\t, v6\t,  v0\t
        umin            v20\t, v7\t,  v1\t
        // Results if the `&&` condition is false.
        orr             v17\t, v6\t,  v0\t
        orr             v21\t, v7\t,  v1\t
        // Bitmask governing whether to shift the results or not computed from
        // this tbl and the following cmtst/and.
        tbl             v24\t, {v24.16b}, v5\t
        // Results if the `&&` condition is true.
        urhadd          v18\t, v6\t,  v0\t
        urhadd          v22\t, v7\t,  v1\t
        cmeq            v16\t, v16\t, #0
        cmeq            v20\t, v20\t, #0

        cmtst           v24\t, v24\t, v4\t

        bsl             v16\t, v17\t, v18\t                 // edge_q_thr
        bsl             v20\t, v21\t, v22\t                 // edge_side_thr

        and             v24\t, v24\t, v25\t

        mov             v0\t,  v6\t
        mov             v1\t,  v7\t

        ushl            v16\t, v16\t, v24\t
        ushl            v20\t, v20\t, v24\t

        cmgt            v26\t, v20\t, #0
        and             v16\t, v16\t, v26\t

    .if \w > 8
        str             q20, [x0, #256]
        str             q16, [x0]
    .else
        str             d20, [x0, #256]
        str             d16, [x0]
    .endif
.endm

function setup_thr_sb64_seg_8bpc_neon_common
        movrel          x9,  X(deblock_comparisons)
        ldp             q2,  q3,  [x4]                      // q_lut and side_lut
        add             x3,  x3,  #32
        ldp             q4,  q5,  [x9]

        // -3: the conditional shift to apply using ushl.
        movi            v25.16b, #253
        cmp             w7,  #8
        b.gt            4f

        setup_thr_sb64_seg_8bpc_neon_common_loop 8,   .8b
        b               3f
4:
        setup_thr_sb64_seg_8bpc_neon_common_loop 16,  .16b
3:
        ret
endfunc

// void setup_thr_cols_sb64_seg_8bpc_neon(pixel (*thr_dst)[16 * 16],
//                                        const uint8_t *const segmap,
//                                        const ptrdiff_t seg_stride,
//                                        const uint16_t (*const mask)[5][4],
//                                        const pixel thr_lut[2][16],
//                                        pixel (*left_thr)[16],
//                                        const int w4, const int h4)
function setup_thr_cols_sb64_seg_8bpc_neon, export=1
        add             x9,  x1,  x2
        lsl             x12, x2,  #2
        lsl             x2,  x2,  #1
        sub             sp,  sp,  #256
        // Subsampling layouts:
        // 4:2:0: up to 8x8
        // 4:2:2: up to 8x16
        // 4:4:4: up to 16x16
        // Callers provide (at least) the maximum layout's (for the respective subsampling scheme)
        // amount of (strided) memory in the segmap pointer, and therefore safe loads require:
        // - Width <= 8 must be respected regardless.
        // - Height <= 8 must be respected iff width <= 8 also, as 4:2:0 chroma subsampling
        //   may supply only 8x8 pixels' worth of accessible memory from the segmap pointer.
        cmp             w6,  #8
        cset            w13, ls                             // w13 = width <= 8
        // If width > 8, immediately branch to the w16 loads, without changing the
        // NZCV flags. This ensures that we only branch on height <= 8 iff the width
        // is also <= 8.
        b.gt            L(transpose_w16)
        cmp             w7,  #8
L(transpose_w8):
        // Load all of segmap into registers v16-v31.
        ldr             d18, [x1, x2]
        ld1             {v16.8b}, [x1], x12
        ldr             d19, [x9, x2]
        ld1             {v17.8b}, [x9], x12
        ldr             d22, [x1, x2]
        ld1             {v20.8b}, [x1], x12
        ldr             d23, [x9, x2]
        ld1             {v21.8b}, [x9], x12
        b.le            L(transpose_8)                      // height <= 8

        ldr             d26, [x1, x2]
        ld1             {v24.8b}, [x1], x12
        ldr             d27, [x9, x2]
        ld1             {v25.8b}, [x9], x12
        ldr             d30, [x1, x2]
        ld1             {v28.8b}, [x1]
        ldr             d31, [x9, x2]
        ld1             {v29.8b}, [x9]
        b               L(transpose_8)

L(transpose_w16):
        // Load all of segmap into registers v16-v31.
        ldr             q18, [x1, x2]
        ld1             {v16.16b}, [x1], x12
        ldr             q19, [x9, x2]
        ld1             {v17.16b}, [x9], x12
        ldr             q22, [x1, x2]
        ld1             {v20.16b}, [x1], x12
        ldr             q23, [x9, x2]
        ld1             {v21.16b}, [x9], x12
        ldr             q26, [x1, x2]
        ld1             {v24.16b}, [x1], x12
        ldr             q27, [x9, x2]
        ld1             {v25.16b}, [x9], x12
        ldr             q30, [x1, x2]
        ld1             {v28.16b}, [x1]
        ldr             q31, [x9, x2]
        ld1             {v29.16b}, [x9]

        // Transpose segmap
        // [[ a0 a1 a2 ... a15 ],
        //             ...
        //  [ p0 p1 p2 ... p15]]

        // 8-bit
        // [[ ab0 ab1 ... ab6  ab7  ],
        //  [ ab8 ab9 ... ab14 ab15 ],
        //            ...
        //  [ op0 op1 ... op6  op7  ],
        //  [ op8 op9 ... op14 op15 ]]
L(transpose_8):
        zip1            v0.16b,  v16.16b, v17.16b
        zip1            v2.16b,  v18.16b, v19.16b
        zip1            v4.16b,  v20.16b, v21.16b
        zip1            v6.16b,  v22.16b, v23.16b
        // Skip to the next stage if height <= 8 (and width <= 8), as we've already
        // zipped the eight rows together into the four full-width vector registers.
        b.le            L(transpose_16)
        // Skip zip2 instructions if width <= 8.
        tbnz            w13, #0,  L(transpose_8_w8)

        zip2            v1.16b,  v16.16b, v17.16b
        zip2            v3.16b,  v18.16b, v19.16b
        zip2            v5.16b,  v20.16b, v21.16b
        zip2            v7.16b,  v22.16b, v23.16b
        zip2            v17.16b, v24.16b, v25.16b
        zip2            v19.16b, v26.16b, v27.16b
        zip2            v21.16b, v28.16b, v29.16b
        zip2            v23.16b, v30.16b, v31.16b
L(transpose_8_w8):
        zip1            v16.16b, v24.16b, v25.16b
        zip1            v18.16b, v26.16b, v27.16b
        zip1            v20.16b, v28.16b, v29.16b
        zip1            v22.16b, v30.16b, v31.16b

        // 16-bit
        // [[ abcd0  abcd1  abcd2  abcd3  ],
        //  [ abcd4  abcd5  abcd6  abcd7  ],
        //  [ abcd8  abcd9  abcd10 abcd11 ],
        //  [ abcd12 abcd13 abcd14 abcd15 ],
        //  [ efgh0 ... ],
        //      ...
        //  [ mnop12 mnop13 mnop14 mnop15 ]]
L(transpose_16):
        zip1            v24.8h,  v0.8h,   v2.8h
        zip2            v25.8h,  v0.8h,   v2.8h
        zip1            v28.8h,  v4.8h,   v6.8h
        zip2            v29.8h,  v4.8h,   v6.8h
        // Skip to the next stage if height <= 8.
        b.le            L(transpose_32)
        // Skip top-half handling if width <= 8.
        tbnz            w13, #0,  L(transpose_16_w8)

        zip1            v26.8h,  v1.8h,   v3.8h
        zip2            v27.8h,  v1.8h,   v3.8h
        zip1            v30.8h,  v5.8h,   v7.8h
        zip2            v31.8h,  v5.8h,   v7.8h
        zip1            v2.8h,   v17.8h,  v19.8h
        zip2            v3.8h,   v17.8h,  v19.8h
        zip1            v6.8h,   v21.8h,  v23.8h
        zip2            v7.8h,   v21.8h,  v23.8h
L(transpose_16_w8):
        zip2            v1.8h,   v16.8h,  v18.8h
        zip1            v0.8h,   v16.8h,  v18.8h
        zip2            v5.8h,   v20.8h,  v22.8h
        zip1            v4.8h,   v20.8h,  v22.8h

        // 32-bit
        // [[ abcdefgh0  abcdefgh1  ],
        //  [ abcdefgh2  abcdefgh3  ],
        //  [ abcdefgh4  abcdefgh5  ],
        //  [ abcdefgh6  abcdefgh7  ],
        //  [ abcdefgh8  abcdefgh9  ],
        //  [ abcdefgh10 abcdefgh11 ],
        //  [ abcdefgh12 abcdefgh13 ],
        //  [ abcdefgh14 abcdefgh15 ],
        //   ... and likewise for ijklmnop ...]
L(transpose_32):
        // Skip to unconditional top rows if height <= 8.
        b.le            L(transpose_32_top)
        // Skip top-half handling if width <= 8.
        tbnz            w13, #0,  L(transpose_32_w8)

        zip1            v16.4s,  v26.4s,  v30.4s
        zip2            v18.4s,  v26.4s,  v30.4s
        zip1            v20.4s,  v27.4s,  v31.4s
        zip2            v22.4s,  v27.4s,  v31.4s
        zip1            v17.4s,  v2.4s,   v6.4s
        zip2            v19.4s,  v2.4s,   v6.4s
        zip1            v21.4s,  v3.4s,   v7.4s
        zip2            v23.4s,  v3.4s,   v7.4s
L(transpose_32_w8):
        zip2            v7.4s,   v1.4s,   v5.4s
        zip1            v5.4s,   v1.4s,   v5.4s
        zip2            v3.4s,   v0.4s,   v4.4s
        zip1            v1.4s,   v0.4s,   v4.4s
L(transpose_32_top):
        zip2            v2.4s,   v24.4s,  v28.4s
        zip1            v0.4s,   v24.4s,  v28.4s
        zip2            v6.4s,   v25.4s,  v29.4s
        zip1            v4.4s,   v25.4s,  v29.4s
        // Store the 8 rows directly if height <= 8 and width <= 8.
        b.le            L(transpose_64_h8)
        // Width <= 8, so only perform half of the stores.
        tbnz            w13, #0,  L(transpose_64)

        // 64-bit interleave top and bottom halves whilst storing.
        mov             x1,  sp
        add             x8,  sp,  #128
        st2             {v0.2d,  v1.2d},  [x1], #32
        st2             {v16.2d, v17.2d}, [x8], #32
        st2             {v2.2d,  v3.2d},  [x1], #32
        st2             {v18.2d, v19.2d}, [x8], #32
        st2             {v4.2d,  v5.2d},  [x1], #32
        st2             {v20.2d, v21.2d}, [x8], #32
        st2             {v6.2d,  v7.2d},  [x1]
        st2             {v22.2d, v23.2d}, [x8]
        mov             x2,  #16
        b               L(main)

L(transpose_64):
        // 64-bit interleave top and bottom halves whilst storing.
        mov             x1,  sp
        add             x8,  sp,  #64
        st2             {v0.2d,  v1.2d},  [x1], #32
        st2             {v4.2d,  v5.2d},  [x8], #32
        st2             {v2.2d,  v3.2d},  [x1]
        st2             {v6.2d,  v7.2d},  [x8]
        mov             x2,  #16
        b               L(main)

L(transpose_64_h8):
        stp             q0,  q2, [sp]
        stp             q4,  q6, [sp, #32]
        mov             x2,  #8
L(main):
        ldp             q0,  q1,  [x5]                      // prev_q_thr and prev_side_thr

        mov             x1,  sp
        mov             x15, x30
        bl              setup_thr_sb64_seg_8bpc_neon_common
        // Save cur_q_thr and cur_side_thr of the last row, for the next
        // call.
        stp             q0,  q1,  [x5]
        add             sp,  sp,  #256
        ret             x15
endfunc

// void dav2d_setup_thr_rows_sb64_dq_8bpc_neon(
//     pixel (*thr_dst)[16 * 16], const uint16_t (*const mask)[5][4],
//     const pixel thr_lut[2][16], const int h4, const int w4,
//     /*const*/ pixel above_thr_lut[2][16])
function setup_thr_rows_sb64_dq_8bpc_neon, export=1
        ldrb            w9,  [x2]                           // cur_q_thr
        ldrb            w10, [x2, #16]                      // cur_side_thr

        movrel          x7,  X(deblock_comparisons)
        add             x1,  x1,  #32
        // -3: the conditional shift to apply using ushl.
        movi            v2.16b,  #253
        ldp             q4,  q5,  [x7]

        ldrb            w11, [x5]                           // prev_q_thr
        ldrb            w12, [x5, #16]                      // prev_side_thr

        ldr             h24, [x1], #40                      // Load mask.
        // a_edge_q_thr and a_edge_side_thr
        // Unconditionally compute `prev | cur`, and reuse the result when
        // both q and side thresholds are non-zero to compute the average
        // (orr + eor + sub implements `(cur + prev + 1) / 2`).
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
        tbl             v24.16b, {v24.16b}, v5.16b          // shift_cmp

        dup             v16.16b, w6
        dup             v20.16b, w7

        cmtst           v24.16b, v24.16b, v4.16b

        // Compute the shifted thresholds into a different register unconditionally,
        // to reuse these calculations in the loop by selecting which vector to
        // take values from based on the mask.
        lsr             w6,  w9,  #3                        // cur_q_thr_shft
        lsr             w7,  w10, #3                        // cur_side_thr_shft

        // However, for the first row, it's better to conditionally shift the values
        // instead using `ushl` (saving two `bit` instructions).
        and             v24.16b, v2.16b,  v24.16b

        sub             w3,  w3,  #1
        // If the side threshold is zero, zero out the q threshold.
        cmp             w7,  #0
        csel            w6,  wzr, w6,  eq
        cmp             w10, #0
        // Keep w9 unchanged so we can store it later in the cols variant.
        csel            w14, wzr, w9,  eq

        ushl            v20.16b, v20.16b, v24.16b           // a_edge_side_thr
        ushl            v16.16b, v16.16b, v24.16b           // a_edge_q_thr

        // Zero out corresponding q thresholds when the side thresholds are
        // zero, using cmgt + and.
        cmgt            v3.16b,  v20.16b, #0

        cmp             w3,  #1

        and             v16.16b, v16.16b, v3.16b

        dup             v6.16b,  w14
        dup             v7.16b,  w10
        dup             v21.16b, w6
        dup             v22.16b, w7

        str             q20, [x0, #256]
        str             q16, [x0], #DST_STRIDE
        b.lt            3f
        b.eq            2f
        // Fallthrough when more than two rows are left.
1:
        // Two rows interleaved.
        // Load masks.
        ldr             h26, [x1, #40]
        ldr             h24, [x1], #80

        sub             w3,  w3,  #2

        // Select whether the shifted or unshifted thresholds should be used
        // based on tbl + cmtst.
        tbl             v26.16b, {v26.16b}, v5.16b
        tbl             v24.16b, {v24.16b}, v5.16b

        cmp             w3,  #1

        cmtst           v26.16b, v26.16b, v4.16b
        cmtst           v24.16b, v24.16b, v4.16b

        mov             v27.16b, v26.16b
        mov             v25.16b, v24.16b

        bsl             v26.16b, v21.16b, v6.16b
        bsl             v24.16b, v21.16b, v6.16b
        bsl             v27.16b, v22.16b, v7.16b
        bsl             v25.16b, v22.16b, v7.16b

        str             q27, [x0, #(DST_STRIDE + 256)]
        str             q26, [x0, #DST_STRIDE]
        str             q25, [x0, #256]
        str             q24, [x0], #(2 * DST_STRIDE)
        b.gt            1b
        b.lt            3f
        // Fallthrough for single row.
2:
        ldr             h24, [x1]
        tbl             v24.16b, {v24.16b}, v5.16b
        cmtst           v24.16b, v24.16b, v4.16b
        mov             v25.16b, v24.16b

        bsl             v24.16b, v21.16b, v6.16b
        bsl             v25.16b, v22.16b, v7.16b

        str             q25, [x0, #256]
        str             q24, [x0]
3:
        ret
endfunc

// void dav2d_setup_thr_cols_sb64_dq_8bpc_neon(pixel (*thr_dst)[16 * 16],
//                                             const uint16_t (*const mask)[5][4],
//                                             const pixel thr_lut[2][16],
//                                             const int w4, const int h4,
//                                             pixel (*left_thr)[16])
function setup_thr_cols_sb64_dq_8bpc_neon, export=1
        mov             x15, x30
        bl              setup_thr_rows_sb64_dq_8bpc_neon
        strb            w9,  [x5]
        strb            w10, [x5, #16]
        ret             x15
endfunc

// void dav2d_setup_thr_sb64_simple_8bpc_neon(
//     pixel (*thr_dst)[16 * 16], const uint16_t (*const mask)[5][4],
//     const pixel thr_lut[2][16], const int w4, const int h4);
//
// Expands each column's mask bits to select full or right-shifted-by-3
// q and side thresholds. Heights of 8 and 16 process four and two columns
// per iteration respectively; other heights process one column at a time
// with partial stores to write only the requested rows.
function setup_thr_sb64_simple_8bpc_neon, export=1
        movrel          x9,  X(deblock_comparisons)     // table address
        add             x6,  x2,  #16
        ldp             q29, q30, [x9]                  // bit masks; mask shuffle
        ld1r            {v17.16b}, [x2]                 // thr_lut; q threshold
        ld1r            {v16.16b}, [x6]                 // side threshold
        add             x1,  x1,  #32                   // mask
        ushr            v18.16b, v17.16b, #3            // shifted q threshold
        add             x5,  x0,  #256                  // q/side destination
        ushr            v19.16b, v16.16b, #3            // shifted side threshold

        cmp             w4,  #8                         // h4
        b.eq            L(setup_thr_simple_h4_8)
        b.lt            L(setup_thr_simple_h4_lt8)
        cmp             w4,  #16
        b.ne            L(setup_thr_simple_h4_gt8)

L(setup_thr_simple_h4_16):
        cmp             w3,  #2                         // width
        b.lt            L(setup_thr_simple_h4_16_tail)
L(setup_thr_simple_h4_16_2x):
        ldr             h5,  [x1]                       // column 0 mask; mask pointer
        sub             w3,  w3,  #2                    // width
        ldr             h6,  [x1, #40]                  // column 1 mask
        tbl             v5.16b,  {v5.16b},  v30.16b     // mask shuffle
        tbl             v6.16b,  {v6.16b},  v30.16b
        cmtst           v5.16b,  v5.16b,  v29.16b       // bit masks
        cmtst           v6.16b,  v6.16b,  v29.16b
        mov             v20.16b, v5.16b                 // side column 0 mask
        mov             v21.16b, v6.16b                 // side column 1 mask
        add             x1,  x1,  #80
        cmp             w3,  #2
        bsl             v5.16b,  v18.16b, v17.16b       // shifted/full q thresholds
        bsl             v6.16b,  v18.16b, v17.16b
        bsl             v20.16b, v19.16b, v16.16b       // shifted/full side thresholds
        bsl             v21.16b, v19.16b, v16.16b
        stp             q5,  q6,  [x0],  #32            // q destination
        stp             q20, q21, [x5],  #32            // side destination
        b.ge            L(setup_thr_simple_h4_16_2x)
L(setup_thr_simple_h4_16_tail):
        cbz             w3,  L(setup_thr_simple_h4_16_ret) // width
        ldr             h5,  [x1]                       // mask; mask pointer
        tbl             v5.16b,  {v5.16b},  v30.16b     // mask shuffle
        cmtst           v5.16b,  v5.16b,  v29.16b       // bit masks
        bit             v17.16b, v18.16b, v5.16b        // q thresholds
        bit             v16.16b, v19.16b, v5.16b        // side thresholds
        str             q17, [x0]                       // q destination
        str             q16, [x5]                       // side destination
L(setup_thr_simple_h4_16_ret):
        ret

        // h4 > 8 and h4 < 16
L(setup_thr_simple_h4_gt8):
        ldr             h5,  [x1],  #40                 // mask bits; mask pointer
        add             x10, x0,  #8                    // q tail pointer
        tbl             v5.16b,  {v5.16b},  v30.16b     // mask shuffle
        add             x11, x5,  #8                    // side tail pointer
        cmtst           v5.16b,  v5.16b,  v29.16b       // bit masks
        subs            w3,  w3,  #1                    // width
        mov             v6.16b,  v5.16b                 // side mask
        bsl             v5.16b,  v18.16b, v17.16b       // shifted/full q thresholds
        bsl             v6.16b,  v19.16b, v16.16b       // shifted/full side thresholds
        fmov            x7,  v5.d[1]                    // q tail
        fmov            x8,  v6.d[1]                    // side tail

        // Store 32 bits of q and side tails, then shift down to store
        // the next 16 bits.
        tbz             w4,  #2,  L(setup_thr_simple_h4_gt8_2b)
        str             w7,  [x10], #4
        str             w8,  [x11], #4
        lsr             x7,  x7,  #32
        lsr             x8,  x8,  #32
L(setup_thr_simple_h4_gt8_2b):
        tbz             w4,  #1,  L(setup_thr_simple_h4_gt8_1b)
        strh            w7,  [x10], #2
        strh            w8,  [x11], #2
        lsr             w7,  w7,  #16
        lsr             w8,  w8,  #16
L(setup_thr_simple_h4_gt8_1b):
        tbz             w4,  #0,  L(setup_thr_simple_h4_gt8_next)
        strb            w7,  [x10]
        strb            w8,  [x11]
L(setup_thr_simple_h4_gt8_next):
        str             d5,  [x0],  #16                 // q destination
        str             d6,  [x5],  #16                 // side destination
        b.ne            L(setup_thr_simple_h4_gt8)
        ret

        .align 4
L(setup_thr_simple_h4_8):
        cmp             w3,  #4                         // width
        b.lt            L(setup_thr_simple_h4_8_tail)
        mov             w7,  #80                        // mask stride
        add             x9,  x1,  #40                   // odd-column mask pointer
        // Keep this hot loop 16-byte aligned; the setup above is four instructions.
L(setup_thr_simple_h4_8_4x):
        ld1r            {v5.8b},  [x1],  x7             // column 0 mask; even-column mask pointer
        ld1r            {v20.8b}, [x9],  x7             // column 1 mask; odd-column mask pointer
        ld1r            {v6.8b},  [x1],  x7             // column 2 mask
        ld1r            {v21.8b}, [x9],  x7             // column 3 mask
        mov             v5.d[1], v20.d[0]
        mov             v6.d[1], v21.d[0]
        cmtst           v5.16b,  v5.16b,  v29.16b       // bit masks
        cmtst           v6.16b,  v6.16b,  v29.16b
        sub             w3,  w3,  #4                    // width
        mov             v20.16b, v5.16b
        mov             v21.16b, v6.16b
        cmp             w3,  #4
        bsl             v5.16b,  v18.16b, v17.16b       // shifted/full q thresholds
        bsl             v6.16b,  v18.16b, v17.16b
        mov             d22, v5.d[1]                    // q column 1
        bsl             v20.16b, v19.16b, v16.16b       // shifted/full side thresholds
        mov             d23, v6.d[1]                    // q column 3
        bsl             v21.16b, v19.16b, v16.16b
        mov             d24, v20.d[1]                   // side column 1
        mov             d25, v21.d[1]                   // side column 3
        str             d22, [x0, #16]                  // q destination
        str             d6,  [x0, #32]
        str             d23, [x0, #48]
        str             d5,  [x0],  #64
        str             d24, [x5, #16]                  // side destination
        str             d21, [x5, #32]
        str             d25, [x5, #48]
        str             d20, [x5],  #64
        b.ge            L(setup_thr_simple_h4_8_4x)
L(setup_thr_simple_h4_8_tail):
        cbz             w3,  L(setup_thr_simple_h4_8_ret) // width
L(setup_thr_simple_h4_8_1x):
        ld1r            {v5.8b},  [x1]                  // mask; mask pointer
        add             x1,  x1,  #40
        cmtst           v5.8b,   v5.8b,   v29.8b        // bit masks
        mov             v6.8b,   v5.8b                  // side mask
        subs            w3,  w3,  #1                    // width
        bsl             v5.8b,   v18.8b,  v17.8b        // shifted/full q thresholds
        bsl             v6.8b,   v19.8b,  v16.8b        // shifted/full side thresholds
        str             d5,  [x0],  #16                 // q destination
        str             d6,  [x5],  #16                 // side destination
        b.ne            L(setup_thr_simple_h4_8_1x)
L(setup_thr_simple_h4_8_ret):
        ret

L(setup_thr_simple_h4_lt8):
        ld1r            {v5.8b},  [x1]                  // mask; mask pointer
        add             x1,  x1,  #40
        cmtst           v5.8b,   v5.8b,   v29.8b        // bit masks
        mov             v6.8b,   v5.8b                  // q mask
        subs            w3,  w3,  #1                    // width
        bsl             v6.8b,   v18.8b,  v17.8b        // shifted/full q thresholds
        bsl             v5.8b,   v19.8b,  v16.8b        // shifted/full side thresholds
        fmov            x7,  d6                         // q tail
        fmov            x8,  d5                         // side tail
        mov             x10, x0                         // q destination pointer
        mov             x11, x5                         // side destination pointer
        tbz             w4,  #2,  L(setup_thr_simple_h4_lt8_2b) // height
        str             w7,  [x10], #4
        str             w8,  [x11], #4
        lsr             x7,  x7,  #32
        lsr             x8,  x8,  #32
L(setup_thr_simple_h4_lt8_2b):
        tbz             w4,  #1,  L(setup_thr_simple_h4_lt8_1b)
        strh            w7,  [x10], #2
        strh            w8,  [x11], #2
        lsr             w7,  w7,  #16
        lsr             w8,  w8,  #16
L(setup_thr_simple_h4_lt8_1b):
        tbz             w4,  #0,  L(setup_thr_simple_h4_lt8_next)
        strb            w7,  [x10]
        strb            w8,  [x11]
L(setup_thr_simple_h4_lt8_next):
        add             x0,  x0,  #16
        add             x5,  x5,  #16
        b.ne            L(setup_thr_simple_h4_lt8)
        ret
endfunc

// DEBLOCK 101
// Related paragraph in the AV2 spec:
// https://av2.aomedia.org/v1.0.0/index.html#deblocking_filter_process

// Deblocking filters across block boundaries. Vertical filtering (`deblock_v`)
// crosses a horizontal border; horizontal filtering (`deblock_h`) crosses a
// vertical border. The border is divided into independent 4-pixel chunks; each
// chunk therefore contains four parallel rows or columns ("lanes").
//
// `dst` points to the first pixel on the positive side of the border. Pixels
// before `dst` in the filtering direction are on the negative side. A width of
// N means that up to N pixels per lane are updated on that side of the border.
//
// Width selection is performed independently for each chunk and depends on
// these factors:
// - `vmask` selects the maximum positive-side width. The possible maxima are
//   1, 3, 6, or 8 for luma and 1, 3, or 4 for chroma. An inactive `vmask` means
//   that the chunk is not filtered.
// - `filter_choice` compares derivatives against the per-chunk `q_thr` and
//   `side_thr` values. It can reduce the selected width to one of 0, 1, 2, 3,
//   4, 6, or 8. The `x` pixels in the diagrams are the two ends of the 4-pixel
//   chunk whose derivatives are averaged for these tests. The selection works
//   by computing the derivates that are closest to the border first, check if
//   they pass the threshold for width 1, then moves to the next width, using
//   pixels further from the border.
// - `edge` caps only the negative-side width when farther negative-side
//   samples are unavailable: 6 for luma and 2 for chroma. It also suppresses
//   selection tests which would need those unavailable samples. If `edge` is
//   zero the maximum width is also given by vmask.
// - `ll_mask` disables updates independently on the negative (`neg_lossless`)
//   and positive (`pos_lossless`) sides when the adjacent block is lossless.
//
// The pixel-selected width is used on the positive side. The negative side
// uses the smaller of that width and the edge cap. A lossless side is not
// updated at all. The arrows below show the resulting update extent. Both
// examples assume `edge == 0` and no lossless blocks.
//
// Layout for vertical deblock (4 chunks are pictured), with an example of
// selected filter widths:
//|<- 4 pixels ->|<- 4 pixels ->|<- 4 pixels ->|<- 4 pixels ->|
//|    width 0   |    width 3   |    width 6   |    width 1   |
//|x            x|x            x|x    ^       x|x            x|
//|x            x|x            x|x    |       x|x            x| ^
//|x            x|x            x|x    |       x|x            x| |
//|x            x|x     ^      x|x    |       x|x            x| |
//|x            x|x     |      x|x    |       x|x            x| | Negative side
//|x            x|x     |      x|x    |       x|x    ^       x| |
//|x no filter  x|x     |      x|x    |       x|x    |       x| |
//------------------------------------------------------------- horizontal border
//|x no filter  x|x     |      x|x    |       x|x    |       x| |
//|x            x|x     |      x|x    |       x|x    v       x| | Positive side
//|x            x|x     |      x|x    |       x|x            x| |
//|x            x|x     v      x|x    |       x|x            x| |
//|x            x|x            x|x    |       x|x            x| |
//|x            x|x            x|x    |       x|x            x| v
//|x            x|x            x|x    v       x|x            x|
//
// Same example for horizontal deblock:
//           Negative side | Positive side
//           <-------------|------------->
//            width        |
//-------------------------|--------
//^                xxxxxxxx|xxxxxxxx
//| 4 pixels    0    no    | no
//|                  filter| filter
//v                xxxxxxxx|xxxxxxxx
//-------------------------|--------
//^                xxxxxxxx|xxxxxxxx
//| 4 pixels    3      <---|--->
//|                        |
//v                xxxxxxxx|xxxxxxxx
//-------------------------|--------
//^                xxxxxxxx|xxxxxxxx
//| 4 pixels    6   <------|------>
//|                        |
//v                xxxxxxxx|xxxxxxxx
//-------------------------|--------
//^                xxxxxxxx|xxxxxxxx
//| 4 pixels    1        <-|->
//|                        |
//v                xxxxxxxx|xxxxxxxx
//-------------------------|--------
//                         ^
//                   vertical border
//
// These do not take into account `edge`. If `edge` is true, then the negative
// side cannot go past 2 for chroma and 6 for luma.
//
// Filtering: The filtering itself computes a delta using the four rows/columns
// around the border (vertical: two rows above the border and two rows below
// the border, horizontal: two columns left of the border and two columns right
// of the border) for each pixel along the border. It is then multiplied by
// some values to get to a final diff which is then added to the pixels in the
// same column/row on the negative side and subtracted from the pixels in the
// same column/row on the positive side. For each of the four lanes, the update
// starts by computing delta using the nearest two pixels on either side of the
// border:
//
//              negative | positive
//                 N1 N0 | P0 P1
//                       ^
//                     border (`dst` points to P0)
//
// delta = clip(4 * (3 * (P0 - N0) - (P1 - N1)), -q_thr_clamp, q_thr_clamp)
//
// The selected, uncapped width determines `q_thr_clamp`. For either side, let
// `side_width` be that side's effective width. At distance `j`, where zero is
// nearest the border, the final diff is computed as follows:
//
// diff_side = (delta * w_mult[side_width - 1] * (side_width - j) + 1024) >> 11
//
// Each pixel in dst is then updated (provided ll_mask allows it):
// N[j] = clip_pixel(N[j] + diff_neg)
// P[j] = clip_pixel(P[j] - diff_pos)
//
// The SIMD implementation handles eight chunks together. It first computes
// cumulative pass masks for every candidate width, then uses those masks to
// select coefficients and update only the lanes and sides that require it.
//
// For the filtering process, because q_thresh_mults and w_mult are fixed
// arrays and the chosen value depends on the selected width, the code uses the
// cumulative pass masks to build a table of indices for use with TBL, to
// position each value of q_thresh_mults and w_mult in the correct place (one
// for each chunk).
//
// Shuffle the input pixels according to their position in a chunk to minimise
// the number of registers required to hold the results of the TBL for
// q_thresh_mults and w_mult_down, as shown below:
//
// Call w0, .. w7 the width selected for each chunk.
//
// Without shuffling the widths will apply as follows:
// w0 w0 w0 w0 w1 w1 w1 w1 w2 w2 w2 w2 w3 w3 w3 w3 w4 w4 w4 w4 w5 w5 w5 w5 w6 w6 w6 w6 w7 w7 w7 w7
// A0 A1 A2 A3 B0 B1 B2 B3 C0 C1 C2 C3 D0 D1 D2 D3 E0 E1 E2 E3 F0 F1 F2 F3 G0 G1 G2 G3 H0 H1 H2 H3
//
// Therefore we need 4 int16x8_t registers to map each 16-bit delta value with
// its corresponding value in the q_thresh_mults and w_mult tables (4 registers
// per table).
//
// With shuffling:
// w0 w1 w2 w3 w4 w5 w6 w7 w0 w1 w2 w3 w4 w5 w6 w7 w0 w1 w2 w3 w4 w5 w6 w7 w0 w1 w2 w3 w4 w5 w6 w7
// A0 B0 C0 D0 E0 F0 G0 H0 A1 B1 C1 D1 E1 F1 G1 H1 A2 B2 C2 D2 E2 F2 G2 H2 A3 B3 C3 D3 E3 F3 G3 H3
//
// The width pattern repeats across all 8 chunks, hence we need only a single
// int16x8_t register to map each 16-bit delta value with its corresponding
// table value.

// Table used to gather the borders of each block in the vertical case - first
// all the left borders, then all the right borders:
// A0, A1, A2, A3, B0, B1, B2, B3, C0, C1, C2, C3, D0, D1, D2, D3, etc.
// Becomes:
// A0, B0, C0, D0, ..., A3, B3, C3, D3,...
const gather_borders, align=4
        .byte 0, 4, 8, 12, 16, 20, 24, 28, 3, 7, 11, 15, 19, 23, 27, 31
endconst

// Load the first and last row of each block. In the horizontal case, 4-high
// blocks follow a vertical line like so:
// -----------------------------------------------
// 00 01 02 03 04 05 06 07 | 08 09 0A 0B 0C 0D 0E 0F
// 10 11 12 13 14 15 16 17 | 18 19 1A 1B 1C 1D 1E 1F
// 20 21 22 23 24 25 26 27 | 28 29 2A 2B 2C 2D 2E 2F
// 30 31 32 33 34 35 36 37 | 38 39 3A 3B 3C 3D 3E 3F
// ------------------------| -----------------------
// 40 41 42 43 44 45 46 47 | 48 49 4A 4B 4C 4D 4E 4F
// 50 51 52 53 54 55 56 57 | 58 59 5A 5B 5C 5D 5E 5F
// 60 61 62 63 64 65 66 67 | 68 69 6A 6B 6C 6D 6E 6F
// 70 71 72 73 74 75 76 77 | 78 79 7A 7B 7C 7D 7E 7F
// -----------------------------------------------
// etc.
// For each column we gather all the top borders then all the bottom
// borders, therefore at the end of the transpose we'll have:
// 00 40 80 B0 F0... 30 70 C0...
// 01 41 81 B1 F1... 31 71 C1...
// etc.
// Which covers 8 4-high blocks.
.macro transpose_u8_16x16,  max_w
        sub             x12, x0,  #8
        mov             x17, #3
        lsl             x2,  x1,  #2
        madd            x13, x1,  x17, x12
        ldr             q0,  [x12]
        ldr             q1,  [x12, x2]
        add             x12, x12, x2, lsl #1
        ldr             q10, [x13]
        ldr             q11, [x13, x2]
        add             x13, x13, x2, lsl #1
        ldr             q2,  [x12]
        ldr             q3,  [x12, x2]
        add             x12, x12, x2, lsl #1
        ldr             q12, [x13]
        ldr             q13, [x13, x2]
        add             x13, x13, x2, lsl #1
        ldr             q4,  [x12]
        ldr             q5,  [x12, x2]
        add             x12, x12, x2, lsl #1
        ldr             q14, [x13]
        ldr             q15, [x13, x2]
        add             x13, x13, x2, lsl #1
        ldr             q8,  [x12]
        ldr             q9,  [x12, x2]
        ldr             q18, [x13]
        ldr             q19, [x13, x2]
        trn1            v20.16b, v0.16b,  v1.16b
        trn2            v1.16b,  v0.16b,  v1.16b
        trn1            v0.16b,  v2.16b,  v3.16b
        trn2            v3.16b,  v2.16b,  v3.16b
        trn1            v2.16b,  v4.16b,  v5.16b
        trn2            v5.16b,  v4.16b,  v5.16b
        trn1            v4.16b,  v8.16b,  v9.16b
        trn2            v9.16b,  v8.16b,  v9.16b
        trn1            v8.16b,  v10.16b, v11.16b
        trn2            v11.16b, v10.16b, v11.16b
        trn1            v10.16b, v12.16b, v13.16b
        trn2            v13.16b, v12.16b, v13.16b
        trn1            v12.16b, v14.16b, v15.16b
        trn2            v15.16b, v14.16b, v15.16b
        trn1            v14.16b, v18.16b, v19.16b
        trn2            v19.16b, v18.16b, v19.16b

        trn1            v18.8h,  v20.8h,  v0.8h
        trn2            v0.8h,   v20.8h,  v0.8h
        trn1            v20.8h,  v1.8h,   v3.8h
        trn2            v3.8h,   v1.8h,   v3.8h
        trn1            v1.8h,   v2.8h,   v4.8h
        trn2            v4.8h,   v2.8h,   v4.8h
        trn1            v2.8h,   v5.8h,   v9.8h
        trn2            v9.8h,   v5.8h,   v9.8h
        trn1            v5.8h,   v8.8h,   v10.8h
        trn2            v10.8h,  v8.8h,   v10.8h
        trn1            v8.8h,   v11.8h,  v13.8h
        trn2            v13.8h,  v11.8h,  v13.8h
        trn1            v11.8h,  v12.8h,  v14.8h
        trn2            v14.8h,  v12.8h,  v14.8h
        trn1            v12.8h,  v15.8h,  v19.8h
        trn2            v19.8h,  v15.8h,  v19.8h

        trn1            v15.4s,  v18.4s,  v1.4s
        trn2            v1.4s,   v18.4s,  v1.4s
        trn1            v18.4s,  v20.4s,  v2.4s
        trn2            v2.4s,   v20.4s,  v2.4s
        trn1            v20.4s,  v0.4s,   v4.4s
        trn2            v4.4s,   v0.4s,   v4.4s
        trn1            v0.4s,   v3.4s,   v9.4s
        trn2            v9.4s,   v3.4s,   v9.4s
        trn1            v3.4s,   v5.4s,   v11.4s
        trn2            v11.4s,  v5.4s,   v11.4s
        trn1            v5.4s,   v8.4s,   v12.4s
        trn2            v12.4s,  v8.4s,   v12.4s
        trn1            v8.4s,   v10.4s,  v14.4s
        trn2            v14.4s,  v10.4s,  v14.4s
        trn1            v10.4s,  v13.4s,  v19.4s
        trn2            v19.4s,  v13.4s,  v19.4s

        // There is no width 5 so no need to compute columns 5 and -6.
        trn1            v26.2d,  v1.2d,   v11.2d                 // column -4
        trn2            v27.2d,  v0.2d,   v10.2d                 // column 3
        trn1            v28.2d,  v0.2d,   v10.2d                 // column -5
        trn2            v29.2d,  v1.2d,   v11.2d                 // column 4
.if \max_w >= 6
        trn1            v30.2d,  v18.2d,  v5.2d                  // column -7
        trn2            v31.2d,  v4.2d,   v14.2d                 // column 6
.endif
        stp             q26, q27, [sp]
        stp             q28, q29, [sp, #32]
.if \max_w >= 8
        trn1            v26.2d,  v15.2d,  v3.2d                  // column -8
        trn2            v27.2d,  v9.2d,   v19.2d                 // column 7
.endif
.if \max_w >= 6
        stp             q30, q31, [sp, #64]
.endif
.if \max_w >= 8
        stp             q26, q27, [sp, #96]
.endif

        trn2            v22.2d,  v20.2d,  v8.2d                  // column 2
        trn2            v20.2d,  v15.2d,  v3.2d                  // column 0
        trn2            v21.2d,  v18.2d,  v5.2d                  // column 1
        trn1            v23.2d,  v9.2d,   v19.2d                 // column -1
        trn1            v24.2d,  v4.2d,   v14.2d                 // column -2
        trn1            v25.2d,  v2.2d,   v12.2d                 // column -3
.endm

// Same but when the max filter size is below 4, only 8 columns are needed.
// Load the first and last row of each block.
// In the horizontal case, blocks are as follows:
// -------------------------
// 00 01 02 03 | 04 05 06 07
// 10 11 12 13 | 14 15 16 17
// 20 21 22 23 | 24 25 26 27
// 30 31 32 33 | 34 35 36 37
// ----------- |------------
// 40 41 42 43 | 44 45 46 47
// 50 51 52 53 | 54 55 56 57
// 60 61 62 63 | 64 65 66 67
// 70 71 72 73 | 74 75 76 77
// -------------------------
// etc.
// For each column we gather all the top borders then all the bottom
// borders, therefore at the end of the transpose we'll have:
// 00 40 80 B0 F0... 30 70 C0...
// 01 41 81 B1 F1... 31 71 C1...
// etc.
// Which covers 8 4-high blocks.
.macro transpose_u8_8x16, max_w
        sub             x12, x0,  #4
        mov             x17, #3
        lsl             x2,  x1,  #2
        madd            x13, x1,  x17, x12
        ldr             d0,  [x12]
        ldr             d1,  [x12, x2]
        add             x12, x12, x2, lsl #1
        ldr             d10, [x13]
        ldr             d11, [x13, x2]
        add             x13, x13, x2, lsl #1
        ldr             d2,  [x12]
        ldr             d3,  [x12, x2]
        add             x12, x12, x2, lsl #1
        ldr             d12, [x13]
        ldr             d13, [x13, x2]
        add             x13, x13, x2, lsl #1
        ldr             d4,  [x12]
        ldr             d5,  [x12, x2]
        add             x12, x12, x2, lsl #1
        ldr             d14, [x13]
        ldr             d15, [x13, x2]
        add             x13, x13, x2, lsl #1
        ldr             d8,  [x12]
        ldr             d9,  [x12, x2]
        ldr             d18, [x13]
        ldr             d19, [x13, x2]
        zip1            v0.16b,  v0.16b,  v1.16b
        zip1            v10.16b, v10.16b, v11.16b
        zip1            v2.16b,  v2.16b,  v3.16b
        zip1            v12.16b, v12.16b, v13.16b
        zip1            v4.16b,  v4.16b,  v5.16b
        zip1            v14.16b, v14.16b, v15.16b

        zip1            v8.16b,  v8.16b,  v9.16b
        zip1            v18.16b, v18.16b, v19.16b

        zip1            v1.8h,   v0.8h,   v2.8h
        zip2            v2.8h,   v0.8h,   v2.8h
        zip1            v3.8h,   v4.8h,   v8.8h
        zip2            v4.8h,   v4.8h,   v8.8h
        zip1            v11.8h,  v10.8h,  v12.8h
        zip2            v12.8h,  v10.8h,  v12.8h
        zip1            v15.8h,  v14.8h,  v18.8h
        zip2            v18.8h,  v14.8h,  v18.8h

        zip1            v5.4s,   v1.4s,   v3.4s
        zip2            v3.4s,   v1.4s,   v3.4s
        zip1            v1.4s,   v2.4s,   v4.4s
        zip2            v4.4s,   v2.4s,   v4.4s
        zip1            v13.4s,  v11.4s,  v15.4s
        zip2            v15.4s,  v11.4s,  v15.4s
        zip1            v19.4s,  v12.4s,  v18.4s
        zip2            v18.4s,  v12.4s,  v18.4s

.if \max_w >= 3
        zip1            v26.2d,  v5.2d,   v13.2d                 // column -4
        zip2            v27.2d,  v4.2d,   v18.2d                 // column 3
        stp             q26, q27, [sp]
.endif

        zip2            v25.2d,  v5.2d,   v13.2d                 // column -3
        zip1            v24.2d,  v3.2d,   v15.2d                 // column -2
        zip2            v23.2d,  v3.2d,   v15.2d                 // column -1
        zip1            v20.2d,  v1.2d,   v19.2d                 // column 0
        zip2            v21.2d,  v1.2d,   v19.2d                 // column 1
        zip1            v22.2d,  v4.2d,   v18.2d                 // column 2
.endm

// Check avg(abs(base - far - dist * slope)) <= thr.
// Negative side: base = v23 {s[-1], t[-1]},
// slope = v11/v12 {s[-1] - s[-2], t[-1] - t[-2]}.
// Positive side: base = v20 {s[0], t[0]},
// slope = v13/v15 {s[0] - s[1], t[0] - t[1]}.
// far = v0, dist = v2.
.macro check_end mask, thr, base, slope_lo, slope_hi
        usubl           v9.8h,   \base\().8b,  v0.8b
        usubl2          v10.8h,  \base\().16b, v0.16b
        mls             v9.8h,   \slope_lo\().8h,  v2.8h
        mls             v10.8h,  \slope_hi\().8h,  v2.8h
        abs             v9.8h,   v9.8h
        abs             v10.8h,  v10.8h
        urhadd          v9.8h,   v9.8h,   v10.8h
        cmge            v9.8h,   \thr\().8h, v9.8h
        and             \mask\().16b, \mask\().16b, v9.16b
.endm

// Load a far sample from dst for vertical filtering, or from the transposed
// stack buffer for horizontal filtering.
.macro load_check_end dir, addr, stack_offset
  .ifc \dir, v
        ldp             q0,  q1,  [\addr]
        tbl             v0.16b,  {v0.16b,  v1.16b},  v19.16b
  .else
        ldr             q0,  [sp, #\stack_offset]
  .endif // dir == v
.endm

// Compute max filter size for 8 blocks.
.macro filter_choice, type, dir, edge, max_w
        ldr             d6,  [x4]                                // q_thr
        ldr             d7,  [x5]                                // side_thr
        uxtl            v6.8h,   v6.8b
        uxtl            v7.8h,   v7.8b
// Load data and shuffle, we only need the borders of each 4x4 block.
.ifc \dir, v
        sub             x17, x0,  x1                             // dst - stride
        add             x16, x0,  x1                             // dst + stride
        add             x12, x0,  x1, lsl #1                     // dst + 2 * stride
        sub             x13, x0,  x1, lsl #1                     // dst - 2 * stride
        ldrel           q19, x2,  gather_borders
        ldp             q26, q27, [x17]
        ldp             q20, q21, [x0]
        sub             x17, x17, x1, lsl #1                     // dst - 3 * stride
        ldp             q22, q23, [x16]
        ldp             q24, q25, [x12]
        ldp             q28, q29, [x13]
        ldp             q30, q31, [x17]
        // Each vector has the left border of all 8 blocks followed by the
        // right border of all 8 blocks: {s[0-7], t[0-7]}.
        tbl             v20.16b, {v20.16b, v21.16b}, v19.16b     // {s[0][0-7], t[0][0-7]}
        tbl             v21.16b, {v22.16b, v23.16b}, v19.16b     // {s[1][0-7], t[1][0-7]}
        tbl             v22.16b, {v24.16b, v25.16b}, v19.16b     // {s[2][0-7], t[2][0-7]}
        tbl             v23.16b, {v26.16b, v27.16b}, v19.16b     // {s[-1][0-7], t[-1][0-7]}
        tbl             v24.16b, {v28.16b, v29.16b}, v19.16b     // {s[-2][0-7], t[-2][0-7]}
        tbl             v25.16b, {v30.16b, v31.16b}, v19.16b     // {s[-3][0-7], t[-3][0-7]}
.else
// For the horizontal functions, the same requires a transpose.
  .if \max_w >= 4
        transpose_u8_16x16 \max_w
  .else
        transpose_u8_8x16 \max_w
  .endif // max_w >= 4
.endif // dir

        // Compute second_deriv[-2], [-1], [0], [1]
        uaddl           v14.8h,  v22.8b,  v20.8b
        uaddl2          v4.8h,   v22.16b, v20.16b
        uaddl           v15.8h,  v21.8b,  v21.8b
        uaddl2          v28.8h,  v21.16b, v21.16b
        uaddl           v26.8h,  v25.8b,  v23.8b
        uaddl2          v1.8h,   v25.16b, v23.16b
        uabd            v14.8h,  v14.8h,  v15.8h
        uabd            v4.8h,   v4.8h,   v28.8h
        uaddl           v27.8h,  v24.8b,  v24.8b
        uaddl2          v28.8h,  v24.16b, v24.16b
        uabd            v26.8h,  v26.8h,  v27.8h
        uabd            v1.8h,   v1.8h,   v28.8h
        srhadd          v4.8h,   v4.8h,   v14.8h                 // second_deriv[1]
        srhadd          v1.8h,   v1.8h,   v26.8h                 // second_deriv[-2]

        umax            v30.8h,  v1.8h,   v4.8h                  // high_deriv
        cmge            v26.8h,  v7.8h,   v30.8h                 // mask for width = 1 passing
.if \max_w >= 3
        ushr            v18.8h,  v7.8h,   #3                     // side_thr3
        ushr            v16.8h,  v7.8h,   #2                     // side_thr2
        uaddl           v11.8h,  v23.8b,  v21.8b
        uaddl2          v3.8h,   v23.16b, v21.16b
        uaddl           v8.8h,   v24.8b,  v20.8b
        uaddl2          v2.8h,   v24.16b, v20.16b
        uaddl           v12.8h,  v20.8b,  v20.8b
        uaddl2          v13.8h,  v20.16b, v20.16b
        uaddl2          v10.8h,  v23.16b, v23.16b
        uaddl           v9.8h,   v23.8b,  v23.8b
        uabd            v11.8h,  v11.8h,  v12.8h
        uabd            v3.8h,   v3.8h,   v13.8h
        uabd            v8.8h,   v8.8h,   v9.8h
        uabd            v2.8h,   v2.8h,   v10.8h
        srhadd          v3.8h,   v3.8h,   v11.8h                 // second_deriv[0]
        srhadd          v2.8h,   v2.8h,   v8.8h                  // second_deriv[-1]
        add             v28.8h,  v2.8h,   v3.8h                  // transition = second_deriv[-1] + second_deriv[0]
        shl             v17.8h,  v6.8h,   #2                     // q_thr * 4
        cmge            v17.8h,  v17.8h,  v28.8h                 // q_thr * 4 >= transition
        cmge            v27.8h,  v16.8h,  v30.8h                 // side_thr2 >= high_deriv
        movi            v2.8h,   #3
        and             v27.16b, v27.16b, v17.16b                // mask for width = 2 passing
        mul             v16.8h,  v6.8h,   v2.8h                  // q_thr * 3
        and             v27.16b, v27.16b, v26.16b                // Should only pass if width 1 also does
        cmge            v29.8h,  v18.8h,  v30.8h                 // side_thr3 >= high_deriv
        mov             x12, #3
        cmge            v30.8h,  v16.8h,  v28.8h                 // q_thr * 3 >= transition
        mul             v18.8h,  v7.8h,   v2.8h                  // side_thr * 3
        madd            x17, x1,  x12, x0
        and             v30.16b, v29.16b, v30.16b                // mask for width = 3 passing
        ushr            v18.8h,  v18.8h,  #4                     // end_thr
  // if !(chroma && edge)
  .set is_y, 0
  .ifc \type, y
    .set is_y, 1
  .endif

  .if \edge == 0 || is_y == 1
        // dst - 4 * stride: {s[-4][0-7], t[-4][0-7]}
    .ifc \dir, v
        sub             x16, x0,  x1, lsl #2
    .endif
        load_check_end  \dir, x16, 0
        // The following v11/v12 pair is reused for all values of dist.
        usubl           v11.8h,  v23.8b,  v24.8b                 // s[-1] - s[-2]
        usubl2          v12.8h,  v23.16b, v24.16b                // s[-1] - s[-2]
        check_end       v30, v18, v23, v11, v12                  // s[-1] - s[-4] - 3 * (s[-1] - s[-2])
  .endif // edge == 0 || is_y == 1
        // dst + 3 * stride: {s[3][0-7], t[3][0-7]}
        load_check_end  \dir, x17, 16
        // The following v13/v15 pair is reused for all values of dist.
        usubl           v13.8h,  v20.8b,  v21.8b                 // s[0] - s[1]
        usubl2          v15.8h,  v20.16b, v21.16b                // s[0] - s[1]
        shl             v28.8h,  v28.8h,  #4                     // transition <<= 4
        check_end       v30, v18, v20, v13, v15                  // s[0] - s[3] - 3 * (s[0] - s[1])
        and             v30.16b, v30.16b, v27.16b                // Should only pass if width 2 also does
        // mask1 = v26, mask2 = v27, mask3 = v30
.endif // max_w >= 3

.if \max_w >= 4
        // dist = 4, prev_dist = 3
        movi            v8.8h,   #45                             // From q_first in deblock_tmpl.c
        movi            v2.8h,   #4
        mul             v16.8h,  v6.8h,   v8.8h                  // q_thr4
        sshr            v17.8h,  v7.8h,   #2                     // end_thr4
        cmge            v29.8h,  v16.8h, v28.8h                  // transition <= q_thr4, mask for width 4 passing

// max_width_neg >= 4 => !(edge && chroma)
  .if \edge == 0 || is_y == 1
        // dst - 5 * stride: {s[-5][0-7], t[-5][0-7]}
    .ifc \dir, v
        sub             x16, x16, x1
    .endif
        load_check_end  \dir, x16, 32
        check_end       v29, v17, v23, v11, v12                  // s[-1] - s[-5] - 4 * (s[-1] - s[-2])
  .endif // edge == 0 || is_y == 1
        // dst + 4 * stride: {s[4][0-7], t[4][0-7]}
  .ifc \dir, v
        add             x17, x17, x1
  .endif
        load_check_end  \dir, x17, 48
        check_end       v29, v17, v20, v13, v15                  // s[0] - s[4] - 4 * (s[0] - s[1])
        and             v29.16b, v29.16b, v30.16b                // Should only pass if width 3 also does
.endif // max_w >= 4
.if \max_w >= 6
        // mask1 = v26, mask2 = v27, mask3 = v30, mask4 = v29
        // dist = 6, prev_dist = 4
        movi            v8.8h,   #40                             // From q_first in deblock_tmpl.c
        movi            v2.8h,   #6
        mul             v16.8h,  v6.8h,   v8.8h                  // q_thr4
        mul             v17.8h,  v7.8h,   v2.8h
        cmge            v31.8h,  v16.8h,  v28.8h                 // transition <= q_thr4, mask for width 6 passing
        ushr            v17.8h,  v17.8h,  #4                     // end_thr4

// The max width is 4 for chroma.
  .ifc \type, y
        // dst - 7 * stride: {s[-7][0-7], t[-7][0-7]}
    .ifc \dir, v
        sub             x16, x16, x1, lsl #1
    .endif
        load_check_end  \dir, x16, 64
        check_end       v31, v17, v23, v11, v12                  // s[-1] - s[-7] - 6 * (s[-1] - s[-2])
        // dst + 6 * stride: {s[6][0-7], t[6][0-7]}
    .ifc \dir, v
        add             x17, x17, x1, lsl #1
    .endif
        load_check_end  \dir, x17, 80
        check_end       v31, v17, v20, v13, v15                  // s[0] - s[6] - 6 * (s[0] - s[1])
        // mask1 = v26, mask2 = v27, mask3 = v30, mask4 = v29, mask6 = v31
        and             v31.16b, v31.16b, v29.16b                // should only pass if width 4 also does
  .endif // max_w >= 6
  .if \max_w >= 8
        // dist = 8, prev_dist = 6
        shl             v16.8h,  v6.8h,   #5                     // q_thr4 (same as * 32, from q_first in deblock_tmpl.c)
        sshr            v17.8h,  v7.8h,   #1                     // end_thr4
        cmge            v14.8h,  v16.8h,  v28.8h                 // transition <= q_thr4, mask for width 8 passing
        movi            v2.8h,   #7
    .if \edge == 0
        // dst - 8 * stride: {s[-8][0-7], t[-8][0-7]}
      .ifc \dir, v
        sub             x16, x16, x1
      .endif
        load_check_end  \dir, x16, 96
        check_end       v14, v17, v23, v11, v12                  // s[-1] - s[-8] - 7 * (s[-1] - s[-2])
    .endif                                                       // edge 0
        // dst + 7 * stride: {s[7][0-7], t[7][0-7]}
    .ifc \dir, v
        add             x17, x17, x1
    .endif
        load_check_end  \dir, x17, 112
        check_end       v14, v17, v20, v13, v15                  // s[0] - s[7] - 7 * (s[0] - s[1])
        and             v14.16b, v14.16b, v31.16b                // should only pass if width 6 also does
  .endif                                                         // type y
.endif // max_w >= 8
        // mask1 = v26, mask2 = v27, mask3 = v30, mask4 = v29, mask6 = v31, mask8 = v14
.endm

const q_thresh_lut, align=4
        .short 0, 32, 25, 19, 19, 18, 17, 0
endconst

const vertical_shuffle
        .byte  0, 4, 8,  12, 16, 20, 24, 28, 1, 5, 9,  13, 17, 21, 25, 29
        .byte  2, 6, 10, 14, 18, 22, 26, 30, 3, 7, 11, 15, 19, 23, 27, 31
endconst

const bitmask, align=4
        .short 1, 2, 4, 8, 16, 32, 64, 128
endconst

// This table allows to select the correct w_mult value depending on
// width_pos/neg and which line we're processing. All the values have been
// first multiplied by 16 to allow the use of sqrdmulh to compute diff.
const mul_lut
        .short 0, 1360, 816*2, 592*3, 448*4, 320*6, 240*8, 0    // j = 0
        .short 0,    0, 816*1, 592*2, 448*3, 320*5, 240*7, 0    // j = 1
        .short 0,    0,     0, 592*1, 448*2, 320*4, 240*6, 0    // j = 2
        .short 0,    0,     0,     0, 448*1, 320*3, 240*5, 0    // j = 3
        .short 0,    0,     0,     0,     0, 320*2, 240*4, 0    // j = 4
        .short 0,    0,     0,     0,     0, 320*1, 240*3, 0    // j = 5
        .short 0,    0,     0,     0,     0,     0, 240*2, 0    // j = 6
        .short 0,    0,     0,     0,     0,     0, 240*1, 0    // j = 7
endconst

// When w = 1 we only need to store for j = 0 and j = -1, so need to store a
// pair of bytes on each line.
.macro store_w1
        zip1            v11.16b, v30.16b, v31.16b
        zip2            v12.16b, v30.16b, v31.16b
        zip1            v13.16b, v16.16b, v17.16b
        zip2            v15.16b, v16.16b, v17.16b

        sub             x12, x0,  #1
        add             x13, x12, x1, lsl #3
        add             x16, x12, x1, lsl #4
        add             x17, x13, x1, lsl #4
        str             h11, [x12]
        add             x12, x12, x1
        str             h12, [x13]
        add             x13, x13, x1
        str             h13, [x16]
        add             x16, x16, x1
        str             h15, [x17]
        add             x17, x17, x1
        st1             {v11.h}[1], [x12], x1
        st1             {v12.h}[1], [x13], x1
        st1             {v13.h}[1], [x16], x1
        st1             {v15.h}[1], [x17], x1
        st1             {v11.h}[2], [x12], x1
        st1             {v12.h}[2], [x13], x1
        st1             {v13.h}[2], [x16], x1
        st1             {v15.h}[2], [x17], x1
        st1             {v11.h}[3], [x12], x1
        st1             {v12.h}[3], [x13], x1
        st1             {v13.h}[3], [x16], x1
        st1             {v15.h}[3], [x17], x1
        st1             {v11.h}[4], [x12], x1
        st1             {v12.h}[4], [x13], x1
        st1             {v13.h}[4], [x16], x1
        st1             {v15.h}[4], [x17], x1
        st1             {v11.h}[5], [x12], x1
        st1             {v12.h}[5], [x13], x1
        st1             {v13.h}[5], [x16], x1
        st1             {v15.h}[5], [x17], x1
        st1             {v11.h}[6], [x12], x1
        st1             {v12.h}[6], [x13], x1
        st1             {v13.h}[6], [x16], x1
        st1             {v15.h}[6], [x17], x1
        st1             {v11.h}[7], [x12]
        st1             {v12.h}[7], [x13]
        st1             {v13.h}[7], [x16]
        st1             {v15.h}[7], [x17]
.endm

.macro load_transpose_16x16 tile
        load_transpose_8x16 \tile, 8, 0
        load_transpose_8x16 \tile, 0, 8
.endm

.macro load_transpose_8x16 tile, offset, offset_store
        sub             x12, x0,  #\offset
.if \tile == 1
        add             x12, x12, x1, lsl #4
.endif
        lsl             x2,  x1,  #2
        add             x13, x12, x1
        add             x16, x12, x1, lsl #1
        add             x17, x13, x1, lsl #1
        // Pack rows n and n + 8 into each vector before transposing.
        ldr             d13, [x12]
        ldr             d15, [x13]
        ldr             d16, [x16]
        ldr             d17, [x17]
        ldr             d18, [x12, x2]
        ldr             d19, [x13, x2]
        ldr             d20, [x16, x2]
        ldr             d21, [x17, x2]
        add             x12, x12, x2, lsl #1
        add             x13, x13, x2, lsl #1
        add             x16, x16, x2, lsl #1
        add             x17, x17, x2, lsl #1
        ld1             {v13.d}[1], [x12], x2
        ld1             {v15.d}[1], [x13], x2
        ld1             {v16.d}[1], [x16], x2
        ld1             {v17.d}[1], [x17], x2
        ld1             {v18.d}[1], [x12]
        ld1             {v19.d}[1], [x13]
        ld1             {v20.d}[1], [x16]
        ld1             {v21.d}[1], [x17]

        transpose_8x16b v13, v15, v16, v17, v18, v19, v20, v21, v22, v23

        str             q13, [sp, #((\offset_store + 0) * 32 + \tile * 16)]
        str             q15, [sp, #((\offset_store + 1) * 32 + \tile * 16)]
        str             q16, [sp, #((\offset_store + 2) * 32 + \tile * 16)]
        str             q17, [sp, #((\offset_store + 3) * 32 + \tile * 16)]
        str             q18, [sp, #((\offset_store + 4) * 32 + \tile * 16)]
        str             q19, [sp, #((\offset_store + 5) * 32 + \tile * 16)]
        str             q20, [sp, #((\offset_store + 6) * 32 + \tile * 16)]
        str             q21, [sp, #((\offset_store + 7) * 32 + \tile * 16)]
.endm

.macro h_load pos, neg, max_w, p0, p1, n0, n1
.if \max_w <= 4
        ldp             \p0, \p1, [sp, #((\pos + 4) * 32)]
        ldp             \n0, \n1, [sp, #((\neg + 4) * 32)]
.else
        ldp             \p0, \p1, [sp, #((\pos + 8) * 32)]
        ldp             \n0, \n1, [sp, #((\neg + 8) * 32)]
.endif
.endm

.macro h_store pos, neg, max_w, p0, p1, n0, n1
.if \max_w <= 4
        stp             \p0, \p1, [sp, #((\pos + 4) * 32)]
        stp             \n0, \n1, [sp, #((\neg + 4) * 32)]
.else
        stp             \p0, \p1, [sp, #((\pos + 8) * 32)]
        stp             \n0, \n1, [sp, #((\neg + 8) * 32)]
.endif
.endm

.macro h_load_line pos, max_w, p0, p1
.if \max_w <= 4
        ldp             \p0, \p1, [sp, #((\pos + 4) * 32)]
.else
        ldp             \p0, \p1, [sp, #((\pos + 8) * 32)]
.endif
.endm

.macro h_store_line pos, max_w, p0, p1
.if \max_w <= 4
        stp             \p0, \p1, [sp, #((\pos + 4) * 32)]
.else
        stp             \p0, \p1, [sp, #((\pos + 8) * 32)]
.endif
.endm

.macro transpose_store_16x16 tile
        transpose_store_8x16 \tile, 0, 8
        transpose_store_8x16 \tile, 8, 0
.endm

.macro transpose_store_8x16 tile, offset_load, offset_store
        ldr             q0,  [sp, #((\offset_load + 0) * 32 + \tile * 16)]
        ldr             q1,  [sp, #((\offset_load + 1) * 32 + \tile * 16)]
        ldr             q2,  [sp, #((\offset_load + 2) * 32 + \tile * 16)]
        ldr             q3,  [sp, #((\offset_load + 3) * 32 + \tile * 16)]
        ldr             q4,  [sp, #((\offset_load + 4) * 32 + \tile * 16)]
        ldr             q5,  [sp, #((\offset_load + 5) * 32 + \tile * 16)]
        ldr             q6,  [sp, #((\offset_load + 6) * 32 + \tile * 16)]
        ldr             q7,  [sp, #((\offset_load + 7) * 32 + \tile * 16)]

        sub             x12, x0,  #\offset_store
.if \tile == 1
        add             x12, x12, x1, lsl #4
.endif
        transpose_8x16b v0,  v1,  v2,  v3,  v4,  v5,  v6,  v7,  v8,  v9

        // Each vector contains rows n and n + 8 after transposition.
        add             x13, x12, x1
        add             x16, x12, x1, lsl #1
        add             x17, x13, x1, lsl #1
        str             d0,  [x12]
        str             d1,  [x13]
        str             d2,  [x16]
        str             d3,  [x17]
        str             d4,  [x12, x2]
        str             d5,  [x13, x2]
        str             d6,  [x16, x2]
        str             d7,  [x17, x2]
        add             x12, x12, x2, lsl #1
        add             x13, x13, x2, lsl #1
        add             x16, x16, x2, lsl #1
        add             x17, x17, x2, lsl #1
        st1             {v0.d}[1], [x12], x2
        st1             {v1.d}[1], [x13], x2
        st1             {v2.d}[1], [x16], x2
        st1             {v3.d}[1], [x17], x2
        st1             {v4.d}[1], [x12]
        st1             {v5.d}[1], [x13]
        st1             {v6.d}[1], [x16]
        st1             {v7.d}[1], [x17]
.endm

// For all lines except j=0, diff can fit in 128 bits.
.macro update_pos_line p0, p1, mul
        // Compute diff
        // This is equivalent to (delta_m2 * (width - j) + (1 << 10)) >> 11.
        sqrdmulh        v11.8h,  v6.8h,   \mul\().8h
        sqrdmulh        v12.8h,  v7.8h,   \mul\().8h
        sqrdmulh        v13.8h,  v4.8h,   \mul\().8h
        sqrdmulh        v15.8h,  v5.8h,   \mul\().8h

        // De-interleave.
        trn1            v22.16b, v11.16b, v13.16b
        trn1            v23.16b, v12.16b, v15.16b
        zip1            v11.16b, v22.16b, v23.16b
        zip2            v12.16b, v22.16b, v23.16b
        neg             v11.16b, v11.16b
        neg             v12.16b, v12.16b
        usqadd          \p0\().16b, v11.16b
        usqadd          \p1\().16b, v12.16b
.endm

.macro update_two_lines p0, p1, n0, n1, v0, v1
        // Compute diff
        // This is equivalent to (delta_m2 * (width - j) + (1 << 10)) >> 11.
        sqrdmulh        v11.8h,  v6.8h,   \v0\().8h
        sqrdmulh        v12.8h,  v7.8h,   \v0\().8h
        sqrdmulh        v13.8h,  v4.8h,   \v0\().8h
        sqrdmulh        v15.8h,  v5.8h,   \v0\().8h

        sqrdmulh        v18.8h,  v6.8h,   \v1\().8h
        sqrdmulh        v25.8h,  v7.8h,   \v1\().8h
        sqrdmulh        v20.8h,  v4.8h,   \v1\().8h
        sqrdmulh        v21.8h,  v5.8h,   \v1\().8h

        // De-interleave.
        trn1            v22.16b, v11.16b, v13.16b
        trn1            v23.16b, v12.16b, v15.16b
        zip1            v11.16b, v22.16b, v23.16b
        zip2            v12.16b, v22.16b, v23.16b
        trn1            v22.16b, v18.16b, v20.16b
        trn1            v23.16b, v25.16b, v21.16b
        zip1            v18.16b, v22.16b, v23.16b
        zip2            v25.16b, v22.16b, v23.16b
        neg             v11.16b, v11.16b
        neg             v12.16b, v12.16b
        usqadd          \p0\().16b, v11.16b
        usqadd          \p1\().16b, v12.16b
        usqadd          \n0\().16b, v18.16b
        usqadd          \n1\().16b, v25.16b
.endm

// De-interleave and update dst on positive and negative sides.
.macro apply_two_lines_large p0, p1, n0, n1
        zip1            v22.8h,  v11.8h,  v13.8h
        zip1            v23.8h,  v12.8h,  v15.8h
        zip2            v24.8h,  v11.8h,  v13.8h
        zip2            v25.8h,  v12.8h,  v15.8h
        zip1            v11.8h,  v22.8h,  v23.8h
        zip2            v12.8h,  v22.8h,  v23.8h
        zip1            v13.8h,  v24.8h,  v25.8h
        zip2            v15.8h,  v24.8h,  v25.8h
        zip1            v26.8h,  v18.8h,  v20.8h
        zip1            v27.8h,  v14.8h,  v21.8h
        zip2            v28.8h,  v18.8h,  v20.8h
        zip2            v29.8h,  v14.8h,  v21.8h
        zip1            v18.8h,  v26.8h,  v27.8h
        zip2            v14.8h,  v26.8h,  v27.8h
        zip1            v20.8h,  v28.8h,  v29.8h
        zip2            v21.8h,  v28.8h,  v29.8h
        neg             v11.8h,  v11.8h
        neg             v12.8h,  v12.8h
        neg             v13.8h,  v13.8h
        neg             v15.8h,  v15.8h
        uaddw           v11.8h,  v11.8h,  \p0\().8b
        uaddw           v13.8h,  v13.8h,  \p1\().8b
        uaddw2          v12.8h,  v12.8h,  \p0\().16b
        uaddw2          v15.8h,  v15.8h,  \p1\().16b
        uaddw           v18.8h,  v18.8h,  \n0\().8b
        uaddw           v20.8h,  v20.8h,  \n1\().8b
        uaddw2          v14.8h,  v14.8h,  \n0\().16b
        uaddw2          v21.8h,  v21.8h,  \n1\().16b
        sqxtun          \p0\().8b,  v11.8h
        sqxtun          \p1\().8b,  v13.8h
        sqxtun          \n0\().8b,  v18.8h
        sqxtun          \n1\().8b,  v20.8h
        sqxtun2         \p0\().16b, v12.8h
        sqxtun2         \p1\().16b, v15.8h
        sqxtun2         \n0\().16b, v14.8h
        sqxtun2         \n1\().16b, v21.8h
.endm

.macro update_two_lines_large p0, p1, n0, n1, v0, v1
        // Compute diff.
        // This is equivalent to (delta_m2 * (width - j) + (1 << 10)) >> 11.
        sqrdmulh        v11.8h,  v6.8h,   \v0\().8h
        sqrdmulh        v12.8h,  v7.8h,   \v0\().8h
        sqrdmulh        v13.8h,  v4.8h,   \v0\().8h
        sqrdmulh        v15.8h,  v5.8h,   \v0\().8h
        sqrdmulh        v18.8h,  v6.8h,   \v1\().8h
        sqrdmulh        v14.8h,  v7.8h,   \v1\().8h
        sqrdmulh        v20.8h,  v4.8h,   \v1\().8h
        sqrdmulh        v21.8h,  v5.8h,   \v1\().8h
        apply_two_lines_large \p0, \p1, \n0, \n1
.endm

.macro update_two_lines_large_w1 p0, p1, n0, n1, v0
        // For width 1, the positive and negative diff magnitude is the same,
        // so reduce the number of SQRDMULH. This means needing to apply the
        // lossless masks to each individual line instead of beforehand, but
        // removing 4 SQRDMULH to add 6 BIC should be worth it.
        sqrdmulh        v11.8h,  v6.8h,   \v0\().8h
        sqrdmulh        v12.8h,  v7.8h,   \v0\().8h
        sqrdmulh        v13.8h,  v4.8h,   \v0\().8h
        sqrdmulh        v15.8h,  v5.8h,   \v0\().8h
        // Apply lossless masks.
        bic             v18.16b, v11.16b, v8.16b
        bic             v14.16b, v12.16b, v8.16b
        bic             v20.16b, v13.16b, v8.16b
        bic             v21.16b, v15.16b, v8.16b
        bic             v11.16b, v11.16b, v9.16b
        bic             v12.16b, v12.16b, v9.16b
        bic             v13.16b, v13.16b, v9.16b
        bic             v15.16b, v15.16b, v9.16b
        apply_two_lines_large \p0, \p1, \n0, \n1
.endm

// When max_w = 1 only lines 0 and -1 are filled and these are already
// loaded when computing delta, so use this table to extract them.
const w1_shuffle, align=4
        .byte 1, 2, 17, 18, 5, 6, 21, 22, 9, 10, 25, 26, 13, 14, 29, 30
        // Interleave the gathered rows and extract lines -1 and 0.
        .byte 0, 2, 16, 18, 4, 6, 20, 22, 8, 10, 24, 26, 12, 14, 28, 30
        .byte 1, 3, 17, 19, 5, 7, 21, 23, 9, 11, 25, 27, 13, 15, 29, 31
endconst

// Load columns -2 to +1 and interleave so that all the pixels at the same
// position in the 8 blocks are together:
// For one column this is:
// A0
// A1
// A2
// A3
// --
// A4
// A5
// A6
// A7
// --
// etc.
// Becomes:
// A0 A4 A8 A12 A16 ... A28 A1 A5 A9 A13 A17 ... A29
// A2 A6 A10 A14 A18 ... A30 A3 A7 A11 A15 A19 ... A31
.macro load_delta_horiz, max_w
        // First 4 blocks.
        lsl             x2,  x1,  #2
        sub             x12, x0,  #2
        add             x13, x12, x1
        add             x16, x12, x1, lsl #1
        add             x17, x13, x1, lsl #1
        ldr             s4,  [x12]
        ldr             s5,  [x13]
        ldr             s6,  [x16]
        ldr             s7,  [x17]
        add             x12, x12, x1, lsl #2
        add             x13, x13, x1, lsl #2
        add             x16, x16, x1, lsl #2
        add             x17, x17, x1, lsl #2
        ld1             {v4.s}[1], [x12], x2
        ld1             {v5.s}[1], [x13], x2
        ld1             {v6.s}[1], [x16], x2
        ld1             {v7.s}[1], [x17], x2
        ld1             {v4.s}[2], [x12], x2
        ld1             {v5.s}[2], [x13], x2
        ld1             {v6.s}[2], [x16], x2
        ld1             {v7.s}[2], [x17], x2
        ld1             {v4.s}[3], [x12], x2
        ld1             {v5.s}[3], [x13], x2
        ld1             {v6.s}[3], [x16], x2
        ld1             {v7.s}[3], [x17], x2

// Take the opportunity to get the source data for the update part to avoid a
// separate load/shuffle sequence.
.if \max_w == 1
        movrel          x6,  w1_shuffle
        ldr             q27, [x6]
        ldp             q28, q29, [x6, #16]
        tbl             v11.16b, {v4.16b, v5.16b}, v27.16b
        tbl             v12.16b, {v6.16b, v7.16b}, v27.16b
        tbl             v30.16b, {v11.16b, v12.16b}, v28.16b
        tbl             v31.16b, {v11.16b, v12.16b}, v29.16b
.endif

        // Second 4 blocks.
        add             x12, x0,  x1, lsl #4
        sub             x12, x12, #2
        add             x13, x12, x1
        add             x16, x12, x1, lsl #1
        add             x17, x13, x1, lsl #1
        ldr             s10, [x12]
        ldr             s11, [x13]
        ldr             s12, [x16]
        ldr             s13, [x17]
        add             x12, x12, x1, lsl #2
        add             x13, x13, x1, lsl #2
        add             x16, x16, x1, lsl #2
        add             x17, x17, x1, lsl #2
        ld1             {v10.s}[1], [x12], x2
        ld1             {v11.s}[1], [x13], x2
        ld1             {v12.s}[1], [x16], x2
        ld1             {v13.s}[1], [x17], x2
        ld1             {v10.s}[2], [x12], x2
        ld1             {v11.s}[2], [x13], x2
        ld1             {v12.s}[2], [x16], x2
        ld1             {v13.s}[2], [x17], x2
        ld1             {v10.s}[3], [x12]
        ld1             {v11.s}[3], [x13]
        ld1             {v12.s}[3], [x16]
        ld1             {v13.s}[3], [x17]

        uzp1            v16.8h,  v4.8h,   v10.8h
        uzp2            v17.8h,  v4.8h,   v10.8h
        uzp1            v18.8h,  v5.8h,   v11.8h
        uzp2            v21.8h,  v5.8h,   v11.8h
        uzp1            v22.8h,  v6.8h,   v12.8h
        uzp2            v23.8h,  v6.8h,   v12.8h
        uzp1            v24.8h,  v7.8h,   v13.8h
        uzp2            v25.8h,  v7.8h,   v13.8h

        uzp1            v20.16b, v16.16b, v18.16b
        uzp2            v19.16b, v16.16b, v18.16b
        uzp1            v6.16b,  v17.16b, v21.16b
        uzp2            v7.16b,  v17.16b, v21.16b
        uzp1            v15.16b, v22.16b, v24.16b
        uzp2            v21.16b, v22.16b, v24.16b
        uzp1            v4.16b,  v23.16b, v25.16b
        uzp2            v23.16b, v23.16b, v25.16b

.if \max_w == 1
        tbl             v24.16b, {v10.16b, v11.16b}, v27.16b
        tbl             v25.16b, {v12.16b, v13.16b}, v27.16b
        tbl             v16.16b, {v24.16b, v25.16b}, v28.16b
        tbl             v17.16b, {v24.16b, v25.16b}, v29.16b
.endif
.endm

// mask1 = v26
.macro deblock_w1, type, dir
        dup             v4.8h,   w8                              // vmask[0]
        ldrel           q10, x2,  bitmask
        cmtst           v4.8h,   v4.8h,   v10.8h                 // vmask[0]
        // Only filter where allowed by vmask.
        and             v26.16b, v26.16b, v4.16b
        // If the filter is now all zeros we can just exit the function.
        xtn             v2.8b,   v26.8h

        dup             v8.8h,   w14                             // ll_mask[0]
        fmov            x3,  d2
        dup             v9.8h,   w15                             // ll_mask[1]
        shl             v2.8h,   v6.8h,   #5                     // q_thr_clamp = q_thr * 32
        cbz             x3,  L(deblock_w1_done_\@)
        cmtst           v8.8h,   v8.8h,   v10.8h                 // ll_mask[0]
        cmtst           v9.8h,   v9.8h,   v10.8h                 // ll_mask[1]
        neg             v3.8h,   v2.8h                           // -q_thr_clamp

.ifc \dir, v
// Load rows -2, -1, 0 and +1 relative to dst, each containing eight 4-pixel
// chunks. Shuffle each row to group the first pixel of every chunk, then the
// second pixel of every chunk, etc.
// For each row, the two input vectors contain:
// A0, A1, A2, A3| B0, B1, B2, B3 | C0, C1, C2, C3 | D0, D1, D2, D3
// E0, E1, E2, E3| F0, F1, F2, F3 | G0, G1, G2, G3 | H0, H1, H2, H3
// To:
// A0, B0, C0, D0, E0, F0, G0, H0
// A1, B1, C1, D1, E1, F1, G1, H1
// etc.
        movrel          x12, vertical_shuffle
        add             x17, x0,  x1                             // dst + stride
        sub             x16, x0,  x1                             // dst - stride
        sub             x13, x0,  x1, lsl #1                     // dst - 2 * stride
        ldp             q17, q18, [x12]                          // shuffle table
        ldp             q4,  q5,  [x0]                           // dst
        ldp             q10, q11, [x17]                          // dst + stride
        ldp             q12, q13, [x16]                          // dst - stride
        ldp             q15, q16, [x13]                          // dst - 2 * stride
        tbl             v6.16b,  {v4.16b,  v5.16b},  v17.16b     // dst
        tbl             v7.16b,  {v10.16b, v11.16b}, v17.16b     // dst + stride
        tbl             v19.16b, {v12.16b, v13.16b}, v17.16b     // dst - stride
        tbl             v20.16b, {v15.16b, v16.16b}, v17.16b     // dst - 2 * stride
        tbl             v4.16b,  {v4.16b,  v5.16b},  v18.16b     // dst
        tbl             v23.16b, {v10.16b, v11.16b}, v18.16b     // dst + stride
        tbl             v21.16b, {v12.16b, v13.16b}, v18.16b     // dst - stride
        tbl             v15.16b, {v15.16b, v16.16b}, v18.16b     // dst - 2 * stride
.else
        load_delta_horiz 1
.endif
        // Compute delta for all 8 blocks.
        movi            v10.8h,  #3
        usubl           v5.8h,   v6.8b,   v19.8b
        usubl2          v11.8h,  v6.16b,  v19.16b                // dst[0] - dst[-1 * strideb]
        usubl           v6.8h,   v20.8b,  v7.8b
        usubl2          v7.8h,   v20.16b, v7.16b                 // -(dst[strideb] - dst[-2 * strideb])
        mla             v6.8h,   v5.8h,   v10.8h
        mla             v7.8h,   v11.8h,  v10.8h                 // delta_m2
        shl             v6.8h,   v6.8h,   #2
        shl             v7.8h,   v7.8h,   #2                     // * 4
        smin            v6.8h,   v6.8h,   v2.8h
        smin            v7.8h,   v7.8h,   v2.8h
        smax            v6.8h,   v6.8h,   v3.8h
        smax            v7.8h,   v7.8h,   v3.8h
        usubl           v19.8h,  v4.8b,   v21.8b
        usubl2          v11.8h,  v4.16b,  v21.16b                // dst[0] - dst[-1 * strideb]
        usubl           v4.8h,   v15.8b,  v23.8b
        usubl2          v5.8h,   v15.16b, v23.16b                // -(dst[strideb] - dst[-2 * strideb])
        mov             w12, #1360                               // 85(w_mult[0]) * 16(adjust to use SQRDMULH's >> 15).
        mla             v4.8h,   v19.8h,  v10.8h
        mla             v5.8h,   v11.8h,  v10.8h                 // delta_m2
        shl             v4.8h,   v4.8h,   #2
        shl             v5.8h,   v5.8h,   #2                     // * 4
        dup             v10.8h,  w12
        smin            v4.8h,   v4.8h,   v2.8h
        smin            v5.8h,   v5.8h,   v2.8h
        smax            v4.8h,   v4.8h,   v3.8h
        smax            v5.8h,   v5.8h,   v3.8h

        and             v10.16b, v10.16b, v26.16b

.ifc \dir, v
        sub             x16, x0,  x1                             // dst - 1 * stride
        ldp             q31, q17, [x0]
        ldp             q30, q16, [x16]
.endif
        update_two_lines_large_w1 v31, v17, v30, v16, v10
.ifc \dir, v
        stp             q31, q17, [x0]
        stp             q30, q16, [x16]
.else
        store_w1
.endif
L(deblock_w1_done_\@):
.endm

// mask1 = v26, mask2 = v27, mask3 = v30, mask4 = v29, mask6 = v31, mask8 = v14
.macro deblock_edge, type, dir, max_w, edge
.set is_y, 0
.ifc \type, y
  .set is_y, 1
.endif // type == y
// For a given max width chosen via the filter selection + vmask restrictions,
// all lines underneath need to be updated, so make sure the filters are
// cumulative.
// For example, if the max widths are for 8 consecutive blocks: 1, 2, 6, 4, 0, 1, 0, 8
// Then we should have the following mask layout:
// v26 (width 1 pass mask): {1, 1, 1, 1, 0, 1, 0, 1}
// v27 (width 2 pass mask): {0, 1, 1, 1, 0, 0, 0, 1}
// v30 (width 3 pass mask): {0, 0, 1, 1, 0, 0, 0, 1}
// v29 (width 4 pass mask): {0, 0, 1, 1, 0, 0, 0, 1}
// v31 (width 6 pass mask): {0, 0, 1, 0, 0, 0, 0, 1}
// v14 (width 8 pass mask): {0, 0, 0, 0, 0, 0, 0, 1}
        dup             v4.8h,   w8                              // vmask[0]
        ldrel           q10, x2,  bitmask
        dup             v5.8h,   w9                              // vmask[1]
.if \max_w >= 4
        dup             v15.8h,  w10                             // vmask[2]
.endif
.if \max_w >= 8
        dup             v7.8h,   w11                             // vmask[3]
.endif
        cmtst           v4.8h,   v4.8h,   v10.8h                 // vmask[0]
        cmtst           v5.8h,   v5.8h,   v10.8h                 // vmask[1]
.if \max_w >= 4
        cmtst           v15.8h,  v15.8h,  v10.8h                 // vmask[2]
.endif
.if \max_w >= 8
        cmtst           v7.8h,   v7.8h,   v10.8h                 // vmask[3]
        and             v14.16b, v14.16b, v7.16b
        orr             v15.16b, v15.16b, v7.16b                 // vmask[2] |= vmask[3]
.endif
.if \max_w >= 6
        and             v31.16b, v31.16b, v15.16b
.endif
.if \max_w >= 4
        and             v29.16b, v29.16b, v15.16b
        orr             v5.16b,  v5.16b,  v15.16b                // vmask[1] |= vmask[2] |= vmask[3]
.endif
        and             v30.16b, v30.16b, v5.16b
        and             v27.16b, v27.16b, v5.16b
        orr             v4.16b,  v4.16b,  v5.16b                 // vmask[0] |= vmask[1] |= vmask[2] |= vmask[3]
        and             v26.16b, v26.16b, v4.16b
        // If the filter for width 1 is now all zeros we can just exit the function.
        xtn             v2.8b,   v26.8h
// Use the computed masks to build a table of indices to allow us to choose the
// correct value for q_thresh_mults for each block.
// Using the example above, if the filters widths (i.e. number of taps per
// filter) are { 1, 2, 6, 4, 0, 1, 0, 8}, then after adding all the filters
// together we'll have {1, 2, 5, 4, 0, 1, 0, 6}. There is no width 5 or 7 hence
// why index 5 points at the value for 6 taps and index 6 points at the value
// for 8 taps.
        movi            v7.8h,   #1, lsl #8
        fmov            x16, d2
// Adding the masks together will give negative values.
        add             v0.8h,   v26.8h,  v27.8h
        cbz             x16, L(deblock_edge_done_\@)
.if \max_w >= 4
        add             v1.8h,   v30.8h,  v29.8h
        add             v0.8h,   v0.8h,   v1.8h
.else
        add             v0.8h,   v0.8h,   v30.8h
.endif
.if \max_w >= 8
        add             v2.8h,   v31.8h,  v14.8h
        add             v0.8h,   v0.8h,   v2.8h
.elseif \max_w >= 6
        add             v0.8h,   v0.8h,   v31.8h
.endif
        neg             v0.8h,   v0.8h                           // Negate the sum to get positive values.
        dup             v8.8h,   w14                             // ll_mask[0]
        umaxv           h2,  v0.8h                               // Keep the largest width so we can exit after all needed filtering is done.
        add             v0.8h,   v0.8h,   v0.8h                  // double values for 8-bit indexing with TBL
        dup             v9.8h,   w15                             // ll_mask[1]
        trn1            v0.16b,  v0.16b,  v0.16b                 // duplicate each index
        fmov            w3,  s2                                  // Largest selected width
        ldrel           q2,  x16, q_thresh_lut
        add             v0.16b,  v0.16b,  v7.16b                 // add 0, 1, 0, 1,... to index adjacent bytes
.if \edge == 1
// If we're near an edge the negative side cannot be updated past a certain
// limit: 2 for chroma and 6 for luma, so amend the idx table.
// v3 is built from w16 so that it will be:
// { 4,   5,  4,  5,  4,  5,  4,  5 } for chroma
// { 10, 11, 10, 11, 10, 11, 10, 11 } for luma
// As stated above index 5 is used for width 6, and the indices are doubled to
// emulate a 16-bit TBL, hence the values above.
  .ifc \type, y
        mov             w16, #0x0B0A                             // 10, 11
  .else
        mov             w16, #0x0504                             // 4, 5
  .endif
        dup             v3.8h,   w16
        smin            v1.16b,  v0.16b,  v3.16b

.endif // edge == 1
        tbl             v4.16b,  {v2.16b},  v0.16b               // q_thresh_mul value to use for each block
        cmtst           v8.8h,   v8.8h,   v10.8h                 // ll_mask[0]
        // Compute q_thr_clamp, v6 still holds q_thr at this stage.
        mul             v2.8h,   v4.8h,   v6.8h                  // q_thr_clamp
        cmtst           v9.8h,   v9.8h,   v10.8h                 // ll_mask[1]
        neg             v3.8h,   v2.8h                           // - q_thr_clamp

.ifc \dir, v
// Load rows -2, -1, 0 and +1 relative to dst, each containing eight 4-pixel
// chunks. Shuffle each row to group the first pixel of every chunk, then the
// second pixel of every chunk, etc.
// For each row, the two input vectors contain:
// A0, A1, A2, A3| B0, B1, B2, B3 | C0, C1, C2, C3 | D0, D1, D2, D3
// E0, E1, E2, E3| F0, F1, F2, F3 | G0, G1, G2, G3 | H0, H1, H2, H3
// To:
// A0, B0, C0, D0, E0, F0, G0, H0
// A1, B1, C1, D1, E1, F1, G1, H1
// etc.
        movrel          x12, vertical_shuffle
        add             x17, x0,  x1                             // dst + stride
        sub             x16, x0,  x1                             // dst - stride
        sub             x13, x0,  x1, lsl #1                     // dst - 2 * stride
        ldp             q4,  q5,  [x0]                           // dst
        ldp             q10, q11, [x17]                          // dst + stride
        ldp             q12, q13, [x16]                          // dst - stride
        ldp             q15, q16, [x13]                          // dst - 2 * stride
        ldp             q17, q18, [x12]                          // shuffle table
        // First half contains first element of each 4x4 block, the 2nd half
        // contains the second element.
        tbl             v6.16b,  {v4.16b, v5.16b},   v17.16b     // dst
        tbl             v7.16b,  {v10.16b, v11.16b}, v17.16b     // dst + stride
        tbl             v19.16b, {v12.16b, v13.16b}, v17.16b     // dst - stride
        tbl             v20.16b, {v15.16b, v16.16b}, v17.16b     // dst - 2 * stride
        // Second 2 elements of the block
        tbl             v4.16b,  {v4.16b, v5.16b},   v18.16b     // dst
        tbl             v23.16b, {v10.16b, v11.16b}, v18.16b     // dst + stride
        tbl             v21.16b, {v12.16b, v13.16b}, v18.16b     // dst - stride
        tbl             v15.16b, {v15.16b, v16.16b}, v18.16b     // dst - 2 * stride
.else
        load_delta_horiz \max_w
.endif // dir == v
        movi            v10.8h,  #3
        usubl           v5.8h,   v6.8b,   v19.8b
        usubl2          v11.8h,  v6.16b,  v19.16b                // dst[0] - dst[-1 * strideb]
        usubl           v6.8h,   v20.8b,  v7.8b
        usubl2          v7.8h,   v20.16b, v7.16b                 //  -(dst[strideb] - dst[-2 * strideb])
        mla             v6.8h,   v5.8h,   v10.8h
        mla             v7.8h,   v11.8h,  v10.8h                 // delta_m2
        shl             v6.8h,   v6.8h,   #2
        shl             v7.8h,   v7.8h,   #2                     // * 4
        smin            v6.8h,   v6.8h,   v2.8h                  // min(delta_m2, q_thr_clamp)
        smin            v7.8h,   v7.8h,   v2.8h                  // min(delta_m2, q_thr_clamp)
        smax            v6.8h,   v6.8h,   v3.8h                  // max(delta_m2, -q_thr_clamp)
        smax            v7.8h,   v7.8h,   v3.8h                  // max(delta_m2, -q_thr_clamp)
        usubl           v19.8h,  v4.8b,   v21.8b
        usubl2          v11.8h,  v4.16b,  v21.16b                // (dst[0] - dst[-1 * strideb])
        usubl           v4.8h,   v15.8b,  v23.8b
        usubl2          v5.8h,   v15.16b, v23.16b                //  -(dst[strideb] - dst[-2 * strideb])
        movrel          x6,  mul_lut
        mla             v4.8h,   v19.8h,  v10.8h
        mla             v5.8h,   v11.8h,  v10.8h                 // delta_m2
        shl             v4.8h,   v4.8h,   #2
        shl             v5.8h,   v5.8h,   #2                     // * 4
        smin            v4.8h,   v4.8h,   v2.8h                  // min(delta_m2, q_thr_clamp)
        smin            v5.8h,   v5.8h,   v2.8h                  // min(delta_m2, q_thr_clamp)
        smax            v4.8h,   v4.8h,   v3.8h                  // max(delta_m2, -q_thr_clamp)
        smax            v5.8h,   v5.8h,   v3.8h                  // max(delta_m2, -q_thr_clamp)

.ifc \dir, h
  .if \max_w <= 4
        load_transpose_8x16 0,   4,   0
        load_transpose_8x16 1,   4,   0
  .else
        load_transpose_16x16 0
        load_transpose_16x16 1
  .endif // max_w <= 4
.endif // dir == h

        // Masks are cumulative so a 0 mask for width n means there won't be
        // any filtering at widths >= n. Update the closest pixels first so we
        // can exit early if possible.
        // No need to check the presence of at least width 1 as this was
        // already done.
        ldp             q18, q19, [x6]                          // j = 0, 1
        tbl             v10.16b, {v18.16b}, v0.16b
        bic             v2.16b,  v10.16b, v9.16b                // Apply pos_lossless mask
.if \edge == 1
        // Use edge capped tbl.
        tbl             v3.16b,  {v18.16b}, v1.16b
        bic             v3.16b,  v3.16b,  v8.16b                // Apply neg_lossless mask
.else
        bic             v3.16b,  v10.16b, v8.16b                // Apply neg_lossless mask
.endif // edge == 1
.ifc \dir, v
        sub             x16, x0,  x1                            // dst - 1 * dst_stride
        ldp             q16, q17, [x0]
        ldp             q30, q31, [x16]
.else
        h_load          0, -1, \max_w, q16, q17, q30, q31
.endif // dir == v
        update_two_lines_large v16, v17, v30, v31, v2,  v3
.ifc \dir, v
        stp             q16, q17, [x0]
        stp             q30, q31, [x16]
.else
        h_store         0, -1, \max_w, q16, q17, q30, q31
.endif // dir == v

        cmp             w3,  #2                                 // Check whether filtering is needed.
        b.lo            L(deblock_updates_done_\@)
        tbl             v10.16b, {v19.16b}, v0.16b
        bic             v2.16b,  v10.16b, v9.16b                // Apply pos_lossless mask
.if \edge == 1
        // Use edge capped tbl.
        tbl             v3.16b,  {v19.16b}, v1.16b
        bic             v3.16b,  v3.16b,  v8.16b                // Apply neg_lossless mask
.else
        bic             v3.16b,  v10.16b, v8.16b                // Apply neg_lossless mask
.endif // edge == 1
.ifc \dir, v
        add             x17, x0,  x1                            // dst + 1 * dst_stride
        sub             x16, x0,  x1, lsl #1                    // dst - 2 * dst_stride
        ldp             q16, q17, [x17]
        ldp             q10, q28, [x16]
.else
        h_load          1, -2, \max_w, q16, q17, q10, q28
.endif // dir == v
        update_two_lines v16, v17, v10, v28, v2,  v3
.ifc \dir, v
        stp             q16, q17, [x17]
        stp             q10, q28, [x16]
.else
        h_store         1, -2, \max_w, q16, q17, q10, q28
.endif // dir == v

// From this point chroma cannot update the negative side if edge == 1.
        cmp             w3,  #3                                 // Check whether filtering is needed.
        b.lo            L(deblock_updates_done_\@)
        ldp             q18, q19, [x6, #32]                     // j = 2, 3
        tbl             v10.16b, {v18.16b}, v0.16b
        bic             v2.16b,  v10.16b, v9.16b                // Apply pos_lossless mask
.if \edge == 0 || is_y == 1
  .if \edge == 1
        // Use edge capped tbl.
        tbl             v3.16b,  {v18.16b}, v1.16b
        bic             v3.16b,  v3.16b,  v8.16b                // Apply neg_lossless mask
  .else
        bic             v3.16b,  v10.16b, v8.16b                // Apply neg_lossless mask
  .endif // edge == 1
.endif // edge == 0 || is_y == 1
.ifc \dir, v
        add             x17, x0,  x1, lsl #1                    // dst + 2 * dst_stride
  .if \edge == 0 || is_y == 1
        sub             x16, x16, x1                            // dst - 3 * dst_stride
  .endif // edge == 0 || is_y == 1
        ldp             q16, q17, [x17]
  .if \edge == 0 || is_y == 1
        ldp             q10, q28, [x16]
  .endif // edge == 0 || is_y == 1
.else
  .if \edge == 0 || is_y == 1
        h_load          2, -3, \max_w, q16, q17, q10, q28
  .else
        h_load_line     2, \max_w, q16, q17
  .endif // edge == 0 || is_y == 1
.endif // dir == v
.if \edge == 0 || is_y == 1
        update_two_lines v16, v17, v10, v28, v2,  v3
.else
        update_pos_line v16, v17, v2
.endif // edge == 0 || is_y == 1
.ifc \dir, v
        stp             q16, q17, [x17]
  .if \edge == 0 || is_y == 1
        stp             q10, q28, [x16]
  .endif // edge == 0 || is_y == 1
.else
  .if \edge == 0 || is_y == 1
        h_store         2, -3, \max_w, q16, q17, q10, q28
  .else
        h_store_line    2, \max_w, q16, q17
  .endif // edge == 0 || is_y == 1
.endif // dir == v

.if \max_w >= 4
        cmp             w3,  #4                                 // Check whether filtering is needed.
        b.lo            L(deblock_updates_done_\@)
        tbl             v10.16b, {v19.16b}, v0.16b
        bic             v2.16b,  v10.16b, v9.16b                // Apply pos_lossless mask
  .if \edge == 0 || is_y == 1
    .if \edge == 1
        // Use edge capped tbl.
        tbl             v3.16b,  {v19.16b}, v1.16b
        bic             v3.16b,  v3.16b,  v8.16b                // Apply neg_lossless mask
    .else
        bic             v3.16b,  v10.16b, v8.16b                // Apply neg_lossless mask
    .endif // edge == 1
  .endif // edge == 0 || is_y == 1
  .ifc \dir, v
        add             x17, x17, x1                            // dst + 3 * dst_stride
    .if \edge == 0 || is_y == 1
        sub             x16, x0,  x1, lsl #2                    // dst - 4 * dst_stride
    .endif // edge == 0 || is_y == 1
        ldp             q16, q17, [x17]
    .if \edge == 0 || is_y == 1
        ldp             q10, q28, [x16]
    .endif // edge == 0 || is_y == 1
  .else
    .if \edge == 0 || is_y == 1
        h_load          3, -4, \max_w, q16, q17, q10, q28
    .else
        h_load_line     3, \max_w, q16, q17
    .endif // edge == 0 || is_y == 1
  .endif // dir == v
  .if \edge == 0 || is_y == 1
        update_two_lines v16, v17, v10, v28, v2,  v3
  .else
        update_pos_line  v16, v17, v2
  .endif // edge == 0 || is_y == 1
  .ifc \dir, v
        stp             q16, q17, [x17]
    .if \edge == 0 || is_y == 1
        stp             q10, q28, [x16]
    .endif // edge == 0 || is_y == 1
  .else
    .if \edge == 0 || is_y == 1
        h_store         3, -4, \max_w, q16, q17, q10, q28
    .else
        h_store_line    3, \max_w, q16, q17
    .endif // edge == 0 || is_y == 1
  .endif // dir == v
.endif // max_w >= 4

// From this point we can assume that type == y as chroma width cannot exceed 4.
.if \max_w >= 6
        cmp             w3,  #5                                 // Check whether filtering is needed.
        b.lo            L(deblock_updates_done_\@)
        ldp             q18, q19, [x6, #64]                     // j = 4, 5
        tbl             v10.16b, {v18.16b}, v0.16b
        bic             v2.16b,  v10.16b, v9.16b                // Apply pos_lossless mask
  .if \edge == 1
        // Use edge capped tbl.
        tbl             v3.16b,  {v18.16b}, v1.16b
        bic             v3.16b,  v3.16b,  v8.16b                // Apply neg_lossless mask
  .else
        bic             v3.16b,  v10.16b, v8.16b                // Apply neg_lossless mask
  .endif // edge == 1
  .ifc \dir, v
        add             x17, x0,  x1, lsl #2                    // dst + 4 * dst_stride
        sub             x16, x16, x1                            // dst - 5 * dst_stride
        ldp             q16, q17, [x17]
        ldp             q10, q28, [x16]
  .else
        h_load          4, -5, \max_w, q16, q17, q10, q28
  .endif // dir == v
        update_two_lines v16, v17, v10, v28, v2,  v3
  .ifc \dir, v
        stp             q16, q17, [x17]
        stp             q10, q28, [x16]
  .else
        h_store         4, -5, \max_w, q16, q17, q10, q28
  .endif // dir == v

        tbl             v10.16b, {v19.16b}, v0.16b
        bic             v2.16b,  v10.16b, v9.16b                // Apply pos_lossless mask
  .if \edge == 1
        // Use edge capped tbl.
        tbl             v3.16b,  {v19.16b}, v1.16b
        bic             v3.16b,  v3.16b,  v8.16b                // Apply neg_lossless mask
  .else
        bic             v3.16b,  v10.16b, v8.16b                // Apply neg_lossless mask
  .endif // edge == 1
  .ifc \dir, v
        add             x17, x17, x1                            // dst + 5 * dst_stride
        sub             x16, x16, x1                            // dst - 6 * dst_stride
        ldp             q16, q17, [x17]
        ldp             q10, q28, [x16]
  .else
        h_load          5, -6, \max_w, q16, q17, q10, q28
  .endif // dir == v
        update_two_lines v16, v17, v10, v28, v2,  v3
  .ifc \dir, v
        stp             q16, q17, [x17]
        stp             q10, q28, [x16]
  .else
        h_store         5, -6, \max_w, q16, q17, q10, q28
  .endif // dir == v
.endif // max_w >= 6

// From this point there is no update on the negative side if edge == 1.
.if \max_w >= 8
        cmp             w3,  #6                                 // Check whether filtering is needed.
        b.lo            L(deblock_updates_done_\@)
        ldp             q18, q19, [x6, #96]                     // j = 6, 7
        tbl             v10.16b, {v18.16b}, v0.16b
        bic             v2.16b,  v10.16b, v9.16b                // Apply pos_lossless mask
  .if \edge == 0
        bic             v3.16b,  v10.16b, v8.16b                // Apply neg_lossless mask
  .endif // edge == 0
  .ifc \dir, v
        add             x17, x17, x1                            // dst + 6 * dst_stride
    .if \edge == 0
        sub             x16, x16, x1                            // dst - 7 * dst_stride
    .endif // edge == 0
        ldp             q16, q17, [x17]
    .if \edge == 0
        ldp             q10, q28, [x16]
    .endif // edge == 0
  .else
    .if \edge == 0
        h_load          6, -7, \max_w, q16, q17, q10, q28
    .else
        h_load_line     6, \max_w, q16, q17
    .endif // edge == 0
  .endif // dir == v
  .if \edge == 0
        update_two_lines v16, v17, v10, v28, v2,  v3
  .else
        update_pos_line v16, v17, v2
  .endif // edge == 0
  .ifc \dir, v
        stp             q16, q17, [x17]
    .if \edge == 0
        stp             q10, q28, [x16]
    .endif // edge == 0
  .else
    .if \edge == 0
        h_store         6, -7, \max_w, q16, q17, q10, q28
    .else
        h_store_line    6, \max_w, q16, q17
    .endif // edge == 0
  .endif // dir == v

        tbl             v10.16b, {v19.16b}, v0.16b
        bic             v2.16b,  v10.16b, v9.16b                // Apply pos_lossless mask
  .if \edge == 0
        bic             v3.16b,  v10.16b, v8.16b                // Apply neg_lossless mask
  .endif // edge == 0
  .ifc \dir, v
        add             x17, x17, x1                            // dst + 7 * dst_stride
    .if \edge == 0
        sub             x16, x0,  x1, lsl #3                    // dst - 8 * dst_stride
    .endif // edge == 0
        ldp             q16, q17, [x17]
    .if \edge == 0
        ldp             q10, q28, [x16]
    .endif // edge == 0
  .else
    .if \edge == 0
        h_load          7, -8, \max_w, q16, q17, q10, q28
    .else
        h_load_line     7, \max_w, q16, q17
    .endif // edge == 0
  .endif // dir == v
  .if \edge == 0
        update_two_lines v16, v17, v10, v28, v2,  v3
  .else
        update_pos_line v16, v17, v2
  .endif // edge == 0
  .ifc \dir, v
        stp             q16, q17, [x17]
    .if \edge == 0
        stp             q10, q28, [x16]
    .endif // edge == 0
  .else
    .if \edge == 0
        h_store         7, -8, \max_w, q16, q17, q10, q28
    .else
        h_store_line    7, \max_w, q16, q17
    .endif // edge == 0
  .endif // dir == v
.endif // max_w >= 8

L(deblock_updates_done_\@):
.ifc \dir, h
  .if \max_w <= 4
        transpose_store_8x16 0,   0,   4
        transpose_store_8x16 1,   0,   4
  .else
        transpose_store_16x16 0
        transpose_store_16x16 1
  .endif // max_w <= 4
.endif // dir == h
L(deblock_edge_done_\@):
.endm

.macro deblock_edge_loop, dir, type, max_w, edge, id
1:
        orr             w12, w8,  w9
.ifc \type, y
        orr             w13, w10, w11
        orr             w12, w12, w13
.else
        orr             w12, w12, w10
.endif
        // Isolate the 8 chunks we're interested in.
        and             w17, w11, #0xff
        and             w16, w10, #0xff
        tst             w12, #0xff
        and             w13, w9,  #0xff
        and             w12, w8,  #0xff
        b.eq            L(skip\edge\()_end_\id)

.ifc \type, y
        cbz             w17, L(skip\edge\()_v3_\id)
        filter_choice   \type, \dir, \edge, 8
        deblock_edge    \type, \dir, 8, \edge
        b               L(skip\edge\()_end_\id)
.endif
L(skip\edge\()_v3_\id):
        cbz             w16, L(skip\edge\()_v2_\id)
        filter_choice   \type, \dir, \edge, \max_w
        deblock_edge    \type, \dir, \max_w, \edge
        b               L(skip\edge\()_end_\id)
L(skip\edge\()_v2_\id):
        cbz             w13, L(skip\edge\()_v1_\id)
        filter_choice   \type, \dir, \edge, 3
        deblock_edge    \type, \dir, 3, \edge
        b               L(skip\edge\()_end_\id)
L(skip\edge\()_v1_\id):
        cbz             w12, L(skip\edge\()_end_\id)
        filter_choice   \type,  \dir,  \edge, 1
        deblock_w1      \type, \dir
L(skip\edge\()_end_\id):
        subs            w7,  w7,  #8
        b.le            L(end_\id)
        lsr             w8,  w8,  #8
        lsr             w9,  w9,  #8
        lsr             w10, w10, #8
.ifc \type, y
        lsr             w11, w11, #8
.endif
        lsr             w14, w14, #8
        lsr             w15, w15, #8
        add             x4,  x4,  #8
        add             x5,  x5,  #8
.ifc \dir, h
        add             x0,  x0,  x1, lsl #5                     // dst += 8 * 4 * stride
.else
        add             x0,  x0,  #32                            // dst += 8 * 4
.endif
        b               1b
.endm

.macro deblock_func, dir, type, max_w
function deblock_\dir\()_sb64\type\()_8bpc_neon, export=1
        stp             d8,  d9,  [sp, #-64]!
        stp             d10, d11, [sp, #16]
        stp             d12, d13, [sp, #32]
        stp             d14, d15, [sp, #48]
.ifc \dir, h
        // Scratch area used for the border samples during filter selection,
        // then for transposed input during actual filtering.
        // Since we are processing 8 chunks at a time, for the largest filter
        // value (8) we will need 8 * 4(pixels per chunks) * 16 (columns/rows
        // -8 to +7) = 512.
        sub             sp,  sp,  #512
.endif
        ldrh            w8,  [x2]                                // vmask[0]
        ldrh            w9,  [x2, #2]                            // vmask[1]
        ldrh            w10, [x2, #4]                            // vmask[2]
        ldrh            w14, [x3]                                // ll_mask[0]
        ldrh            w15, [x3, #2]                            // ll_mask[1]
.ifc \type, y
        ldrh            w11, [x2, #6]                            // vmask[3]
.endif
        cmp             w6,  #1
        b.eq            L(edge1_\@)
L(edge0_\@):
        deblock_edge_loop \dir, \type, \max_w, 0, \@
L(edge1_\@):
        deblock_edge_loop \dir, \type, \max_w, 1, \@
L(end_\@):
.ifc \dir, h
        add             sp,  sp,  #512
.endif
        ldp             d10, d11, [sp, #16]
        ldp             d12, d13, [sp, #32]
        ldp             d14, d15, [sp, #48]
        ldp             d8,  d9,  [sp], #64
        ret
endfunc
.endm

deblock_func v, y, 6
deblock_func h, y, 6
deblock_func v, uv, 4
deblock_func h, uv, 4
