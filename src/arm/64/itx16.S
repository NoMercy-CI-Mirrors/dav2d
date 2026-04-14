/******************************************************************************
 * Copyright © 2026, Arm Limited
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are met:
 *
 * 1. Redistributions of source code must retain the above copyright notice, this
 *    list of conditions and the following disclaimer.
 *
 * 2. Redistributions in binary form must reproduce the above copyright notice,
 *    this list of conditions and the following disclaimer in the documentation
 *    and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR
 * ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
 * ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
 * SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 *****************************************************************************/

#include "src/arm/asm.S"
#include "util.S"

#define RECT2_SCALE (181 << 23)

.macro clamp_transpose_4x4s r0, r1, r2, r3, t4, t5, t6, t7, low, high
        smax            \r0\().4s,  \r0\().4s,  \low\().4s
        smax            \r1\().4s,  \r1\().4s,  \low\().4s
        smax            \r2\().4s,  \r2\().4s,  \low\().4s
        smax            \r3\().4s,  \r3\().4s,  \low\().4s
        smin            \r0\().4s,  \r0\().4s,  \high\().4s
        smin            \r1\().4s,  \r1\().4s,  \high\().4s
        smin            \r2\().4s,  \r2\().4s,  \high\().4s
        smin            \r3\().4s,  \r3\().4s,  \high\().4s
        transpose_4x4s  \r0, \r1, \r2, \r3, \t4, \t5, \t6, \t7
.endm

.macro dot1_4rows_s32 op, acc0, acc1, acc2, acc3, a, b0, b1, b2, b3, lane
        \op             \acc0\().4s,  \a\().4s,  \b0\().s[\lane]
        \op             \acc1\().4s,  \a\().4s,  \b1\().s[\lane]
        \op             \acc2\().4s,  \a\().4s,  \b2\().s[\lane]
        \op             \acc3\().4s,  \a\().4s,  \b3\().s[\lane]
.endm

// Add four 4x1 values with a shared replication mode and clip for 16bpc.
// Advances dst by 4 * step. have_repx/have_repy indicate whether the
// generated kernel can encounter the corresponding replication case.
.macro iclip_sum4_16bpc_x4 dst, dst_stride, repx_shift, have_repx, repy_shift, have_repy, step, ptr_tmp, a, b, c, d, vmax
  .if \have_repy
        cbz             \repy_shift, 4f
    .if \have_repx
        cbz             \repx_shift, 1f
        load_8_strided  q0,  q1,  q2,  q3,  q4,  q5,  q6,  q7,  \dst, \ptr_tmp, \dst_stride
        zip1            \a\().8h,  \a\().8h,  \a\().8h
        zip1            \b\().8h,  \b\().8h,  \b\().8h
        zip1            \c\().8h,  \c\().8h,  \c\().8h
        zip1            \d\().8h,  \d\().8h,  \d\().8h
        usqadd          v0.8h,   \a\().8h
        usqadd          v1.8h,   \a\().8h
        usqadd          v2.8h,   \b\().8h
        usqadd          v3.8h,   \b\().8h
        usqadd          v4.8h,   \c\().8h
        usqadd          v5.8h,   \c\().8h
        usqadd          v6.8h,   \d\().8h
        usqadd          v7.8h,   \d\().8h
        umin            v0.8h,   v0.8h,   \vmax\().8h
        umin            v1.8h,   v1.8h,   \vmax\().8h
        umin            v2.8h,   v2.8h,   \vmax\().8h
        umin            v3.8h,   v3.8h,   \vmax\().8h
        umin            v4.8h,   v4.8h,   \vmax\().8h
        umin            v5.8h,   v5.8h,   \vmax\().8h
        umin            v6.8h,   v6.8h,   \vmax\().8h
        umin            v7.8h,   v7.8h,   \vmax\().8h
        store_8_strided q0,  q1,  q2,  q3,  q4,  q5,  q6,  q7,  \dst, \dst, \dst_stride, 1
        b               99f
1:
    .endif
        load_8_strided  d0,  d1,  d2,  d3,  d4,  d5,  d6,  d7,  \dst, \ptr_tmp, \dst_stride
        usqadd          v0.4h,   \a\().4h
        usqadd          v1.4h,   \a\().4h
        usqadd          v2.4h,   \b\().4h
        usqadd          v3.4h,   \b\().4h
        usqadd          v4.4h,   \c\().4h
        usqadd          v5.4h,   \c\().4h
        usqadd          v6.4h,   \d\().4h
        usqadd          v7.4h,   \d\().4h
        umin            v0.4h,   v0.4h,   \vmax\().4h
        umin            v1.4h,   v1.4h,   \vmax\().4h
        umin            v2.4h,   v2.4h,   \vmax\().4h
        umin            v3.4h,   v3.4h,   \vmax\().4h
        umin            v4.4h,   v4.4h,   \vmax\().4h
        umin            v5.4h,   v5.4h,   \vmax\().4h
        umin            v6.4h,   v6.4h,   \vmax\().4h
        umin            v7.4h,   v7.4h,   \vmax\().4h
        store_8_strided d0,  d1,  d2,  d3,  d4,  d5,  d6,  d7,  \dst, \dst, \dst_stride, 1
        b               99f
4:
  .endif
  .if \have_repx
        cbz             \repx_shift, 1f
        load_4_strided  q0,  q1,  q2,  q3,  \dst, \ptr_tmp, \step
        zip1            \a\().8h,  \a\().8h,  \a\().8h
        zip1            \b\().8h,  \b\().8h,  \b\().8h
        zip1            \c\().8h,  \c\().8h,  \c\().8h
        zip1            \d\().8h,  \d\().8h,  \d\().8h
        usqadd          v3.8h,   \d\().8h
        usqadd          v2.8h,   \c\().8h
        usqadd          v1.8h,   \b\().8h
        usqadd          v0.8h,   \a\().8h
        umin            v3.8h,   v3.8h,   \vmax\().8h
        umin            v2.8h,   v2.8h,   \vmax\().8h
        umin            v1.8h,   v1.8h,   \vmax\().8h
        umin            v0.8h,   v0.8h,   \vmax\().8h
        store_4_strided q0,  q1,  q2,  q3,  \dst, \dst, \step, 1
        b               99f
1:
  .endif
        load_4_strided  d0,  d1,  d2,  d3,  \dst, \ptr_tmp, \step
        usqadd          v3.4h,   \d\().4h
        usqadd          v2.4h,   \c\().4h
        usqadd          v1.4h,   \b\().4h
        usqadd          v0.4h,   \a\().4h
        umin            v3.4h,   v3.4h,   \vmax\().4h
        umin            v2.4h,   v2.4h,   \vmax\().4h
        umin            v1.4h,   v1.4h,   \vmax\().4h
        umin            v0.4h,   v0.4h,   \vmax\().4h
        store_4_strided d0,  d1,  d2,  d3,  \dst, \dst, \step, 1
99:
.endm

.macro compute_clip_bounds_s32 clip_min, clip_max, bitdepth
        mvn             \clip_min, \bitdepth
        lsl             \clip_min, \clip_min, #7
        mvn             \clip_max, \clip_min
.endm

.macro itx_row_zero_tail_s32 out_ptr, coeff_ptr, stride, out_stride, howmany
        sub             w12, \stride, \howmany
        cbz             w12, 2f
        mul             w12, w12, \out_stride
        lsr             w12, w12, #2
1:
        stp             xzr, xzr, [\out_ptr]
        stp             xzr, xzr, [\out_ptr, #16]
        stp             xzr, xzr, [\out_ptr, #32]
        stp             xzr, xzr, [\out_ptr, #48]
        add             \out_ptr, \out_ptr, #64
        subs            w12, w12, #4
        b.ne            1b
2:
        mul             w12, \stride, \out_stride
        lsr             w12, w12, #2
3:
        stp             xzr, xzr, [\coeff_ptr], #16
        subs            w12, w12, #1
        b.ne            3b
.endm

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: shift, x5: do_scale,
// x6: howmany, x7: bitdepth_max, x8: mat, x9: flip
function inv_dst4_1d_transpose_16bpc_neon
        lsl             x16, x3,  #2
        lsl             x17, x1,  #2
        neg             w11, w4
        compute_clip_bounds_s32 w12, w13, w7
        dup             v31.4s,  w11  // -shift
        dup             v29.4s,  w12  // clip_min
        dup             v28.4s,  w13  // clip_max
        mov             w15, w6
        mov             w12, #RECT2_SCALE
        dup             v30.4s,  w12  // 1/sqrt2

        ldp             q0,  q1,  [x8]
        ldp             q2,  q3,  [x8,  #32]

L(dst4_transpose_loop):
        load_4_strided  q4,  q5,  q6,  q7,  x2,  x13, x16, 0
        subs            w6,  w6,  #4
        cbz             w5,  1f
        sqrdmulh        v4.4s,   v4.4s,   v30.4s
        sqrdmulh        v5.4s,   v5.4s,   v30.4s
        sqrdmulh        v6.4s,   v6.4s,   v30.4s
        sqrdmulh        v7.4s,   v7.4s,   v30.4s
1:

        dot1_4rows_s32  mul, v16, v17, v18, v19, v4,  v0,  v1,  v2,  v3,  0
        dot1_4rows_s32  mla, v16, v17, v18, v19, v5,  v0,  v1,  v2,  v3,  1
        dot1_4rows_s32  mla, v16, v17, v18, v19, v6,  v0,  v1,  v2,  v3,  2
        dot1_4rows_s32  mla, v16, v17, v18, v19, v7,  v0,  v1,  v2,  v3,  3

        shift_4x4s      v16, v17, v18, v19, v16, v17, v18, v19, v31
        clamp_transpose_4x4s v16, v17, v18, v19, v24, v25, v26, v27, v29, v28

        store_4_strided q16, q17, q18, q19, x0,  x13, x17, 0
        add             x2,  x2,  #16
        add             x0,  x0,  x1,  lsl #4
        b.ne            L(dst4_transpose_loop)
        sub             x11, x2,  x15, lsl #2
        itx_row_zero_tail_s32 x0, x11, w3, w1, w15
        ret
endfunc

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: repx_shift, x5: repy_shift,
// x6: howmany, x7: mat, x8: unused, x9: shift, x10: bitdepth_max
function inv_dst4_1d_16bpc_neon
        lsl             x3,  x3,  #2
        neg             w9,  w9
        dup             v28.8h,  w10  // bitdepth_max
        dup             v31.4s,  w9   // -shift

        mov             w15, #4
        mov             w16, #0
        lsl             w15, w15, w4  // (4 << repx_shift)
        mov             w17, #0
L(dst4_loop):
        add             x12, x0,  x17, lsl #1
        add             x13, x2,  x16, lsl #2
        load_4_strided  q4,  q5,  q6,  q7,  x13, x13, x3
        ldp             q0,  q1,  [x7]
        ldp             q2,  q3,  [x7,  #32]

        dot1_4rows_s32  mul, v16, v17, v18, v19, v4,  v0,  v1,  v2,  v3,  0
        dot1_4rows_s32  mla, v16, v17, v18, v19, v5,  v0,  v1,  v2,  v3,  1
        dot1_4rows_s32  mla, v16, v17, v18, v19, v6,  v0,  v1,  v2,  v3,  2
        dot1_4rows_s32  mla, v16, v17, v18, v19, v7,  v0,  v1,  v2,  v3,  3

        shift_and_narrow_4x4s v16, v17, v18, v19, v16, v17, v18, v19, v31

        iclip_sum4_16bpc_x4 x12, x1,  w4,  1, w5,  0, x1,  x14, v16, v17, v18, v19, v28

        add             w16, w16, #4
        add             w17, w17, w15
        cmp             w16, w6
        b.lt            L(dst4_loop)
        ret
endfunc

.macro scale_8xn_inplace_s32 base, stride, ptr_tmp, scale
        load_8_strided  q0,  q1,  q2,  q3,  q4,  q5,  q6,  q7,  \base, \ptr_tmp, \stride
        sqrdmulh        v0.4s,   v0.4s,   \scale\().4s
        sqrdmulh        v1.4s,   v1.4s,   \scale\().4s
        sqrdmulh        v2.4s,   v2.4s,   \scale\().4s
        sqrdmulh        v3.4s,   v3.4s,   \scale\().4s
        sqrdmulh        v4.4s,   v4.4s,   \scale\().4s
        sqrdmulh        v5.4s,   v5.4s,   \scale\().4s
        sqrdmulh        v6.4s,   v6.4s,   \scale\().4s
        sqrdmulh        v7.4s,   v7.4s,   \scale\().4s
        store_8_strided q0,  q1,  q2,  q3,  q4,  q5,  q6,  q7,  \base, \ptr_tmp, \stride
.endm

.macro scale_inplace_s32_x4 do_scale, c, stride, rows, scale
        cbz             \do_scale, 99f
        mov             x12, \c
  .rept \rows / 8
        scale_8xn_inplace_s32 x12, \stride, x13, \scale
        add             x12, x12, \stride, lsl #3
  .endr
99:
.endm

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: shift, x5: do_scale,
// x6: howmany, x7: bitdepth_max, x8: mat, x9: flip
function inv_dst8_1d_transpose_16bpc_neon
        lsl             x10, x3,  #2
        lsl             x17, x1,  #2
        neg             w11, w4
        compute_clip_bounds_s32 w12, w13, w7
        dup             v31.4s,  w11  // -shift
        dup             v29.4s,  w12  // clip_min
        dup             v28.4s,  w13  // clip_max
        mov             w15, w6
        mov             w12, #RECT2_SCALE
        dup             v30.4s,  w12  // 1/sqrt2

        mov             x16, #32
        cmp             w9,  #0
        cneg            x16, x16, ne  // (flip ? -32 : 32)
        add             x8,  x8,  x9,  lsl #5

L(dst8_transpose_loop):
        scale_inplace_s32_x4 w5,  x2,  x10, 8,  v30

        mov             x14, x8
        mov             x9,  #0
L(dst8_row_loop):
        mov             x7,  x14
        load_4_strided  q0,  q1,  q2,  q3,  x14, x11, x16, 0
        load_4_strided  q4,  q5,  q6,  q7,  x2,  x13, x10, 1

        dot1_4rows_s32  mul, v16, v17, v18, v19, v4,  v0,  v1,  v2,  v3,  0
        dot1_4rows_s32  mla, v16, v17, v18, v19, v5,  v0,  v1,  v2,  v3,  1
        dot1_4rows_s32  mla, v16, v17, v18, v19, v6,  v0,  v1,  v2,  v3,  2
        dot1_4rows_s32  mla, v16, v17, v18, v19, v7,  v0,  v1,  v2,  v3,  3

        add             x11, x7,  #16
        load_4_strided  q4,  q5,  q6,  q7,  x13, x13, x10
        load_4_strided  q0,  q1,  q2,  q3,  x11, x11, x16

        dot1_4rows_s32  mla, v16, v17, v18, v19, v4,  v0,  v1,  v2,  v3,  0
        dot1_4rows_s32  mla, v16, v17, v18, v19, v5,  v0,  v1,  v2,  v3,  1
        dot1_4rows_s32  mla, v16, v17, v18, v19, v6,  v0,  v1,  v2,  v3,  2
        dot1_4rows_s32  mla, v16, v17, v18, v19, v7,  v0,  v1,  v2,  v3,  3

        shift_4x4s      v16, v17, v18, v19, v16, v17, v18, v19, v31
        clamp_transpose_4x4s v16, v17, v18, v19, v24, v25, v26, v27, v29, v28

        add             x13, x0,  x9,  lsl #2
        store_4_strided q16, q17, q18, q19, x13, x13, x17

        add             x9,  x9,  #4
        add             x14, x7,  x16, lsl #2
        cmp             x9,  #8
        b.lt            L(dst8_row_loop)
        add             x2,  x2,  #16
        add             x0,  x0,  x1,  lsl #4
        subs            w6,  w6,  #4
        b.ne            L(dst8_transpose_loop)
        sub             x11, x2,  x15, lsl #2
        itx_row_zero_tail_s32 x0, x11, w3, w1, w15
        ret
endfunc

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: repx_shift, x5: repy_shift,
// x6: howmany, x7: mat, x8: flip, x9: shift, x10: bitdepth_max
function inv_dst8_1d_16bpc_neon
        lsl             x3,  x3,  #2
        neg             w9,  w9
        dup             v28.8h,  w10  // bitdepth_max
        mov             x16, #32
        dup             v31.4s,  w9   // -shift
        cmp             x8,  #0
        mov             w17, #4
        cneg            x16, x16, ne  // (flip ? -32 : 32)
        lsl             w17, w17, w4  // (4 << repx_shift)
L(dst8_loop):
        mov             x12, x0
        mov             x10, x2

        mov             x9,  #0
        add             x14, x7,  x8,  lsl #5
L(dst8_i_loop):
        load_4_strided  q0,  q1,  q2,  q3,  x14, x15, x16, 0
        load_4_strided  q4,  q5,  q6,  q7,  x10, x13, x3,  1

        dot1_4rows_s32  mul, v16, v17, v18, v19, v4,  v0,  v1,  v2,  v3,  0
        dot1_4rows_s32  mla, v16, v17, v18, v19, v5,  v0,  v1,  v2,  v3,  1
        dot1_4rows_s32  mla, v16, v17, v18, v19, v6,  v0,  v1,  v2,  v3,  2
        dot1_4rows_s32  mla, v16, v17, v18, v19, v7,  v0,  v1,  v2,  v3,  3

        add             x15, x14, #16
        load_4_strided  q4,  q5,  q6,  q7,  x13, x13, x3
        load_4_strided  q0,  q1,  q2,  q3,  x15, x15, x16

        dot1_4rows_s32  mla, v16, v17, v18, v19, v4,  v0,  v1,  v2,  v3,  0
        dot1_4rows_s32  mla, v16, v17, v18, v19, v5,  v0,  v1,  v2,  v3,  1
        dot1_4rows_s32  mla, v16, v17, v18, v19, v6,  v0,  v1,  v2,  v3,  2
        dot1_4rows_s32  mla, v16, v17, v18, v19, v7,  v0,  v1,  v2,  v3,  3

        shift_and_narrow_4x4s v16, v17, v18, v19, v16, v17, v18, v19, v31

        iclip_sum4_16bpc_x4 x12, x1,  w4,  1, w5,  0, x1,  x13, v16, v17, v18, v19, v28

        add             x9,  x9,  #4
        add             x14, x14, x16, lsl #2
        cmp             x9,  #8
        b.lt            L(dst8_i_loop)

        add             x0,  x0,  x17, lsl #1
        add             x2,  x2,  #16
        subs            w6,  w6,  #4
        b.ne            L(dst8_loop)
        ret
endfunc

// x13: input base (advanced by 16 rows), stride: byte stride,
// x14: row-0 coefficients, row_step: byte distance between coefficient rows
// returns 4 raw 16-point dot products in v16-v19
.macro dot16_4rows_s32_x4 first_op, stride, row_step
        load_4_strided  q0,  q1,  q2,  q3,  x14, x12, \row_step, 0
        load_4_strided  q4,  q5,  q6,  q7,  x13, x13, \stride, 1

        dot1_4rows_s32  \first_op, v16, v17, v18, v19, v4,  v0,  v1,  v2,  v3,  0
        dot1_4rows_s32  mla, v16, v17, v18, v19, v5,  v0,  v1,  v2,  v3,  1
        dot1_4rows_s32  mla, v16, v17, v18, v19, v6,  v0,  v1,  v2,  v3,  2
        dot1_4rows_s32  mla, v16, v17, v18, v19, v7,  v0,  v1,  v2,  v3,  3

        add             x12, x14, #16
        load_4_strided  q0,  q1,  q2,  q3,  x12, x12, \row_step
        load_4_strided  q4,  q5,  q6,  q7,  x13, x13, \stride, 1

        dot1_4rows_s32  mla, v16, v17, v18, v19, v4,  v0,  v1,  v2,  v3,  0
        dot1_4rows_s32  mla, v16, v17, v18, v19, v5,  v0,  v1,  v2,  v3,  1
        dot1_4rows_s32  mla, v16, v17, v18, v19, v6,  v0,  v1,  v2,  v3,  2
        dot1_4rows_s32  mla, v16, v17, v18, v19, v7,  v0,  v1,  v2,  v3,  3

        add             x12, x14, #32
        load_4_strided  q0,  q1,  q2,  q3,  x12, x12, \row_step
        load_4_strided  q4,  q5,  q6,  q7,  x13, x13, \stride, 1

        dot1_4rows_s32  mla, v16, v17, v18, v19, v4,  v0,  v1,  v2,  v3,  0
        dot1_4rows_s32  mla, v16, v17, v18, v19, v5,  v0,  v1,  v2,  v3,  1
        dot1_4rows_s32  mla, v16, v17, v18, v19, v6,  v0,  v1,  v2,  v3,  2
        dot1_4rows_s32  mla, v16, v17, v18, v19, v7,  v0,  v1,  v2,  v3,  3

        add             x12, x14, #48
        load_4_strided  q0,  q1,  q2,  q3,  x12, x12, \row_step
        load_4_strided  q4,  q5,  q6,  q7,  x13, x13, \stride, 1

        dot1_4rows_s32  mla, v16, v17, v18, v19, v4,  v0,  v1,  v2,  v3,  0
        dot1_4rows_s32  mla, v16, v17, v18, v19, v5,  v0,  v1,  v2,  v3,  1
        dot1_4rows_s32  mla, v16, v17, v18, v19, v6,  v0,  v1,  v2,  v3,  2
        dot1_4rows_s32  mla, v16, v17, v18, v19, v7,  v0,  v1,  v2,  v3,  3
.endm

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: shift, x5: do_scale,
// x6: howmany, x7: bitdepth_max, x8: mat, x9: flip
function inv_dst16_1d_transpose_16bpc_neon
        lsl             x16, x3,  #2
        lsl             x17, x1,  #2
        neg             w11, w4
        compute_clip_bounds_s32 w12, w13, w7
        dup             v31.4s,  w11  // -shift
        dup             v29.4s,  w12  // clip_min
        dup             v28.4s,  w13  // clip_max
        mov             w15, w6
        mov             w12, #RECT2_SCALE
        dup             v30.4s,  w12  // 1/sqrt2

        mov             x10, #64
        cmp             w9,  #0
        cneg            x10, x10, ne  // (flip ? -64 : 64)
        add             x8,  x8,  x9,  lsl #6

        cmp             w6,  #4
        b.eq            L(dst16_transpose_tail)
L(dst16_transpose_loop8):
        scale_inplace_s32_x4 w5,  x2,  x16, 16, v30
        add             x11, x2,  #16
        scale_inplace_s32_x4 w5,  x11, x16, 16, v30

        mov             x14, x8
        mov             x9,  #0
L(dst16_row_loop8):
        mov             x11, x14
        mov             x13, x2
        mov             x14, x11
        dot16_4rows_s32_x4 mul, x16, x10

        shift_4x4s      v16, v17, v18, v19, v16, v17, v18, v19, v31
        clamp_transpose_4x4s v16, v17, v18, v19, v24, v25, v26, v27, v29, v28

        add             x13, x0,  x9,  lsl #2
        store_4_strided q16, q17, q18, q19, x13, x13, x17

        add             x13, x2,  #16
        mov             x14, x11
        dot16_4rows_s32_x4 mul, x16, x10

        shift_4x4s      v16, v17, v18, v19, v16, v17, v18, v19, v31
        clamp_transpose_4x4s v16, v17, v18, v19, v24, v25, v26, v27, v29, v28

        add             x13, x0,  x1,  lsl #4
        add             x13, x13, x9,  lsl #2
        store_4_strided q16, q17, q18, q19, x13, x13, x17

        add             x9,  x9,  #4
        add             x14, x11, x10, lsl #2
        cmp             x9,  #16
        b.lt            L(dst16_row_loop8)
        add             x2,  x2,  #32
        add             x0,  x0,  x1,  lsl #5
        subs            w6,  w6,  #8
        b.eq            L(dst16_transpose_done)
        cmp             w6,  #4
        b.ne            L(dst16_transpose_loop8)
L(dst16_transpose_tail):
        scale_inplace_s32_x4 w5,  x2,  x16, 16, v30

        mov             x14, x8
        mov             x9,  #0
L(dst16_row_tail_loop):
        mov             x13, x2
        dot16_4rows_s32_x4 mul, x16, x10

        shift_4x4s      v16, v17, v18, v19, v16, v17, v18, v19, v31
        clamp_transpose_4x4s v16, v17, v18, v19, v24, v25, v26, v27, v29, v28

        add             x13, x0,  x9,  lsl #2
        store_4_strided q16, q17, q18, q19, x13, x13, x17

        add             x9,  x9,  #4
        add             x14, x14, x10, lsl #2
        cmp             x9,  #16
        b.lt            L(dst16_row_tail_loop)
        add             x2,  x2,  #16
        add             x0,  x0,  x1,  lsl #4
L(dst16_transpose_done):
        sub             x11, x2,  x15, lsl #2
        itx_row_zero_tail_s32 x0, x11, w3, w1, w15
        ret
endfunc

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: repx_shift, x5: repy_shift,
// x6: howmany, x7: mat, x8: flip, x9: shift, x10: bitdepth_max
function inv_dst16_1d_16bpc_neon
        lsl             x3,  x3,  #2
        neg             w9,  w9
        dup             v28.8h,  w10  // bitdepth_max
        mov             x15, #64
        mov             w16, #4
        dup             v31.4s,  w9   // -shift
        cmp             x8,  #0
        lsl             w16, w16, w4  // (4 << repx_shift)
        cneg            x15, x15, ne  // (flip ? -64 : 64)
L(dst16_loop):
        mov             x10, x2
        mov             x17, x0

        mov             x9,  #0
        add             x14, x7,  x8,  lsl #6
L(dst16_i_loop):
        mov             x13, x10
        dot16_4rows_s32_x4 mul, x3,  x15

        shift_and_narrow_4x4s v16, v17, v18, v19, v16, v17, v18, v19, v31

        iclip_sum4_16bpc_x4 x17, x1,  w4,  1, w5,  0, x1,  x13, v16, v17, v18, v19, v28

        add             x9,  x9,  #4
        add             x14, x14, x15, lsl #2
        cmp             x9,  #16
        b.lt            L(dst16_i_loop)

        add             x0,  x0,  x16, lsl #1
        add             x2,  x2,  #16
        subs            w6,  w6,  #4
        b.ne            L(dst16_loop)
        ret
endfunc

// x13: input base, stride: byte stride, x14: row-0 coefficients, row_step:
// byte distance between coefficient rows
// returns 4 raw 32-point dot products in v16-v19
.macro dot32_4rows_s32 stride, row_step
        dot16_4rows_s32_x4 mul, \stride, \row_step
        add             x14, x14, #64
        dot16_4rows_s32_x4 mla, \stride, \row_step
.endm

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: shift, x5: do_scale,
// x6: howmany, x7: bitdepth_max, x8: mat, x9: flip
function dst32_1d_transpose_16bpc_neon
        lsl             x16, x3,  #2
        lsl             x17, x1,  #2
        neg             w11, w4
        compute_clip_bounds_s32 w12, w13, w7
        dup             v31.4s,  w11  // -shift
        dup             v29.4s,  w12  // clip_min
        dup             v28.4s,  w13  // clip_max
        mov             w15, w6
        mov             w12, #RECT2_SCALE
        dup             v30.4s,  w12  // 1/sqrt2

        mov             x10, #128

L(dst32_transpose_loop):
        scale_inplace_s32_x4 w5,  x2,  x16, 32, v30

        mov             x9,  #0
L(dst32_row_loop):
        add             x14, x8,  x9,  lsl #7
        mov             x13, x2
        dot32_4rows_s32 x16, x10

        shift_4x4s      v16, v17, v18, v19, v16, v17, v18, v19, v31
        clamp_transpose_4x4s v16, v17, v18, v19, v24, v25, v26, v27, v29, v28

        add             x13, x0,  x9,  lsl #2
        store_4_strided q16, q17, q18, q19, x13, x13, x17

        add             x9,  x9,  #4
        cmp             x9,  #32
        b.lt            L(dst32_row_loop)
        add             x2,  x2,  #16
        add             x0,  x0,  x1,  lsl #4
        subs            w6,  w6,  #4
        b.ne            L(dst32_transpose_loop)
        sub             x11, x2,  x15, lsl #2
        itx_row_zero_tail_s32 x0, x11, w3, w1, w15
        ret
endfunc

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: repx_shift, x5: repy_shift,
// x6: howmany, x7: mat, x8: unused, x9: shift, x10: bitdepth_max
function inv_dst32_1d_16bpc_neon
        lsl             x3,  x3,  #2
        neg             w9,  w9
        dup             v28.8h,  w10  // bitdepth_max
        lsl             x11, x1,  x5

        mov             x15, #128
        mov             w16, #4
        dup             v31.4s,  w9   // -shift
        lsl             w16, w16, w4  // (4 << repx_shift)
L(dst32_loop):
        mov             x17, x0

        mov             x8,  #0
L(dst32_i_loop):
        add             x14, x7,  x8,  lsl #7
        mov             x13, x2
        dot32_4rows_s32 x3,  x15

        shift_and_narrow_4x4s v16, v17, v18, v19, v16, v17, v18, v19, v31

        iclip_sum4_16bpc_x4 x17, x1,  w4,  1, w5,  1, x11, x13, v16, v17, v18, v19, v28

        add             x8,  x8,  #4
        cmp             x8,  #32
        b.lt            L(dst32_i_loop)
        add             x0,  x0,  x16, lsl #1
        add             x2,  x2,  #16
        subs            w6,  w6,  #4
        b.ne            L(dst32_loop)
        ret
endfunc

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: shift, x5: do_scale,
// x6: howmany, x7: bitdepth_max
.macro inv_dst_row_wrapper_s32 name, coeffs, flip, worker
function \name, export=1
        movrel          x8,  \coeffs
        mov             w9,  #\flip
        b               \worker
endfunc
.endm

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: w, x5: h, x6: shift,
// x7: howmany, [sp]: bitdepth_max
.macro inv_dst_col_wrapper_s32 name, size_shift, coeffs, flip, target
function \name, export=1
        ldr             w10, [sp]
        mov             w9,  w6
        lsr             w4,  w4,  #6
        lsr             w5,  w5,  #(\size_shift + 1)
        mov             w6,  w7
        movrel          x7,  \coeffs
        mov             x8,  #\flip
        b               \target
endfunc
.endm

inv_dst_row_wrapper_s32 inv_adst4_1d_row_16bpc_neon, adst4_coeffs_s32, 0, inv_dst4_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_adst4_1d_col_16bpc_neon, 2, adst4_coeffs_s32, 0, inv_dst4_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_flipadst4_1d_row_16bpc_neon, flipadst4_coeffs_s32, 0, inv_dst4_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_flipadst4_1d_col_16bpc_neon, 2, flipadst4_coeffs_s32, 0, inv_dst4_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_dct4_1d_row_16bpc_neon, dct4_coeffs_s32, 0, inv_dst4_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_dct4_1d_col_16bpc_neon, 2, dct4_coeffs_s32, 0, inv_dst4_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_adst8_1d_row_16bpc_neon, adst8_coeffs_s32, 0, inv_dst8_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_adst8_1d_col_16bpc_neon, 3, adst8_coeffs_s32, 0, inv_dst8_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_flipadst8_1d_row_16bpc_neon, adst8_coeffs_s32, 7, inv_dst8_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_flipadst8_1d_col_16bpc_neon, 3, adst8_coeffs_s32, 7, inv_dst8_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_ddt8_1d_row_16bpc_neon, ddt8_coeffs_s32, 0, inv_dst8_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_ddt8_1d_col_16bpc_neon, 3, ddt8_coeffs_s32, 0, inv_dst8_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_flipddt8_1d_row_16bpc_neon, ddt8_coeffs_s32, 7, inv_dst8_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_flipddt8_1d_col_16bpc_neon, 3, ddt8_coeffs_s32, 7, inv_dst8_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_dct8_1d_row_16bpc_neon, dct8_coeffs_s32, 0, inv_dst8_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_dct8_1d_col_16bpc_neon, 3, dct8_coeffs_s32, 0, inv_dst8_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_adst16_1d_row_16bpc_neon, adst16_coeffs_s32, 0, inv_dst16_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_adst16_1d_col_16bpc_neon, 4, adst16_coeffs_s32, 0, inv_dst16_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_flipadst16_1d_row_16bpc_neon, flipadst16_coeffs_s32, 0, inv_dst16_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_flipadst16_1d_col_16bpc_neon, 4, flipadst16_coeffs_s32, 0, inv_dst16_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_ddt16_1d_row_16bpc_neon, ddt16_coeffs_s32, 0, inv_dst16_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_ddt16_1d_col_16bpc_neon, 4, ddt16_coeffs_s32, 0, inv_dst16_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_flipddt16_1d_row_16bpc_neon, ddt16_coeffs_s32, 15, inv_dst16_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_flipddt16_1d_col_16bpc_neon, 4, ddt16_coeffs_s32, 15, inv_dst16_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_dct16_1d_row_16bpc_neon, dct16_coeffs_s32, 0, inv_dst16_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_dct16_1d_col_16bpc_neon, 4, dct16_coeffs_s32, 0, inv_dst16_1d_16bpc_neon
inv_dst_row_wrapper_s32 inv_dct32_1d_row_16bpc_neon, dct32_coeffs_s32, 0, dst32_1d_transpose_16bpc_neon
inv_dst_col_wrapper_s32 inv_dct32_1d_col_16bpc_neon, 5, dct32_coeffs_s32, 0, inv_dst32_1d_16bpc_neon

// The identity row/col families only differ in block size and the
// widen/multiply step, so generate them from common macros to keep the scale
// and noscale paths in sync.
.macro identity_row_block_s32 do_scale, src, src_stride, dst, dst_stride, src_inc=0, dst_inc=0
        load_4_strided  q4,  q5,  q6,  q7,  \src, \src, \src_stride, \src_inc
        cbz             \do_scale, 1f
        sqrdmulh        v4.4s,   v4.4s,   v28.4s
        sqrdmulh        v5.4s,   v5.4s,   v28.4s
        sqrdmulh        v6.4s,   v6.4s,   v28.4s
        sqrdmulh        v7.4s,   v7.4s,   v28.4s
1:
        mul             v16.4s,  v4.4s,   v27.4s
        mul             v17.4s,  v5.4s,   v27.4s
        mul             v18.4s,  v6.4s,   v27.4s
        mul             v19.4s,  v7.4s,   v27.4s
        shift_4x4s      v16, v17, v18, v19, v16, v17, v18, v19, v31
        clamp_transpose_4x4s v16, v17, v18, v19, v20, v21, v22, v23, v29, v30
        store_4_strided q16, q17, q18, q19, \dst, \dst, \dst_stride, \dst_inc
.endm

.macro identity_col_block_s32_x4 src0, src1, src2, src3, dst0, dst1, dst2, dst3
        mul             \dst0\().4s,  \src0\().4s,  v30.4s
        mul             \dst1\().4s,  \src1\().4s,  v30.4s
        mul             \dst2\().4s,  \src2\().4s,  v30.4s
        mul             \dst3\().4s,  \src3\().4s,  v30.4s
        shift_and_narrow_4x4s \dst0, \dst1, \dst2, \dst3, \dst0, \dst1, \dst2, \dst3, v31
.endm

function inv_identity4_1d_row_16bpc_neon, export=1
        mov             w8,  w6
        lsl             x9,  x3,  #2
        lsl             x10, x1,  #2
        neg             w11, w4
        compute_clip_bounds_s32 w12, w13, w7
        dup             v31.4s,  w11  // -shift
        dup             v29.4s,  w12  // clip_min
        dup             v30.4s,  w13  // clip_max
        mov             x17, x0
        movi            v27.4s,  #128  // amount
        mov             w12, #RECT2_SCALE
        mov             x13, #0
        dup             v28.4s,  w12  // 1/sqrt2
L(id4_row_s32_loop):
        add             x15, x2,  x13, lsl #2
        identity_row_block_s32 w5,  x15, x9,  x17, x10, 0, 1
        add             x13, x13, #4
        cmp             x13, x8
        b.lt            L(id4_row_s32_loop)
        itx_row_zero_tail_s32 x17, x2,  w3,  w1,  w8
        ret
endfunc

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: shift, x5: do_scale,
// x6: howmany, x7: bitdepth_max
.macro inv_identity_row_s32 name, size, amount
function \name, export=1
        mov             w8,  w6
        lsl             x9,  x3,  #2
        lsl             x10, x1,  #2
        neg             w11, w4
        compute_clip_bounds_s32 w12, w13, w7
        dup             v31.4s,  w11  // -shift
        dup             v29.4s,  w12  // clip_min
        dup             v30.4s,  w13  // clip_max
        mov             w12, #\amount
        mov             x17, x0
        dup             v27.4s,  w12  // amount
        mov             w12, #RECT2_SCALE
        mov             x13, #0
        dup             v28.4s,  w12  // 1/sqrt2
2:
        add             x15, x2,  x13, lsl #2
        mov             x11, #0
        mov             x14, x15
3:
        add             x16, x17, x11, lsl #2
        identity_row_block_s32 w5,  x14, x9,  x16, x10, 1, 0
        add             x11, x11, #4
        cmp             x11, #\size
        b.lt            3b
        add             x17, x17, x10, lsl #2
        add             x13, x13, #4
        cmp             x13, x8
        b.lt            2b
        itx_row_zero_tail_s32 x17, x2,  w3,  w1,  w8
        ret
endfunc
.endm

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: w, x5: h, x6: shift,
// x7: howmany, [sp]: bitdepth_max
.macro inv_identity_col_s32 name, size, size_shift, amount
function \name, export=1
        lsr             w4,  w4,  #6
        lsr             w5,  w5,  #(\size_shift + 1)
        lsl             x9,  x3,  #2
        neg             w11, w6
        ld1r            {v28.8h},  [sp]   // bitdepth_max
        mov             w8,  #4
        dup             v31.4s,  w11  // -shift
        mov             w12, #\amount
        lsl             w8,  w8,  w4  // (4 << repx_shift)
        mov             w13, #0
        dup             v30.4s,  w12  // amount
        mov             w12, #0
2:
        add             x14, x2,  x12, lsl #2
        add             x15, x0,  x13, lsl #1
        mov             w11, #0
3:
        load_4_strided  q4,  q5,  q6,  q7,  x14, x14, x9,  1
        identity_col_block_s32_x4 v4,  v5,  v6,  v7,  v16, v17, v18, v19
        iclip_sum4_16bpc_x4 x15, x1,  w4,  1, w5,  0, x1,  x16, v16, v17, v18, v19, v28
        add             w11, w11, #4
        cmp             w11, #\size
        b.lt            3b
        add             w12, w12, #4
        add             w13, w13, w8
        cmp             w12, w7
        b.lt            2b
        ret
endfunc
.endm

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: shift, x5: do_scale,
// x6: howmany, x7: bitdepth_max
// 4-wide is specialized to avoid the inner loop.
inv_identity_row_s32 inv_identity8_1d_row_16bpc_neon, 8, 181
inv_identity_row_s32 inv_identity16_1d_row_16bpc_neon, 16, 256
inv_identity_row_s32 inv_identity32_1d_row_16bpc_neon, 32, 362

// x0: dst, x1: dst_stride, x2: c, x3: stride, x4: w, x5: h, x6: shift,
// x7: howmany, [sp]: bitdepth_max
inv_identity_col_s32 inv_identity4_1d_col_16bpc_neon, 4, 2, 128
inv_identity_col_s32 inv_identity8_1d_col_16bpc_neon, 8, 3, 181
inv_identity_col_s32 inv_identity16_1d_col_16bpc_neon, 16, 4, 256
inv_identity_col_s32 inv_identity32_1d_col_16bpc_neon, 32, 5, 362

.macro residual_add_store4_u16_x4 dst, dst_stride, ptr_tmp, a, b, c, d, inc=0
        load_4_strided  d4,  d5,  d6,  d7,  \dst, \ptr_tmp, \dst_stride, 0
        sqxtn           v\a\().4h,  v\a\().4s
        sqxtn           v\b\().4h,  v\b\().4s
        sqxtn           v\c\().4h,  v\c\().4s
        sqxtn           v\d\().4h,  v\d\().4s
        usqadd          v4.4h,   v\a\().4h
        usqadd          v5.4h,   v\b\().4h
        usqadd          v6.4h,   v\c\().4h
        usqadd          v7.4h,   v\d\().4h
        umin            v4.4h,   v4.4h,   v30.4h
        umin            v5.4h,   v5.4h,   v30.4h
        umin            v6.4h,   v6.4h,   v30.4h
        umin            v7.4h,   v7.4h,   v30.4h
  .if \inc
        store_4_strided d4,  d5,  d6,  d7,  \dst, \dst, \dst_stride, 1
  .else
        store_4_strided d4,  d5,  d6,  d7,  \dst, \ptr_tmp, \dst_stride, 0
  .endif
.endm

.macro load_idtx_s32_x4 src, src_stride, ptr_tmp, out0, out1, out2, out3, inc=0
  .if \inc
        load_4_strided  q4,  q5,  q6,  q7,  \src, \src, \src_stride, 1
  .else
        load_4_strided  q4,  q5,  q6,  q7,  \src, \ptr_tmp, \src_stride, 0
  .endif
        mul             v\out0\().4s,  v4.4s,   v0.4s
        mul             v\out1\().4s,  v5.4s,   v0.4s
        mul             v\out2\().4s,  v6.4s,   v0.4s
        mul             v\out3\().4s,  v7.4s,   v0.4s
        shift_4x4s      v\out0, v\out1, v\out2, v\out3, v\out0, v\out1, v\out2, v\out3, v31
.endm

.macro prefix_sum_local_s32 s0, s1, s2, s3
        add             \s1\().4s,  \s0\().4s,  \s1\().4s
        add             \s2\().4s,  \s1\().4s,  \s2\().4s
        add             \s3\().4s,  \s2\().4s,  \s3\().4s
.endm

.macro prefix_sum_accum_s32 acc, s0, s1, s2, s3
        add             \s0\().4s,  \s0\().4s,  \acc\().4s
        add             \s1\().4s,  \s1\().4s,  \s0\().4s
        add             \s2\().4s,  \s2\().4s,  \s1\().4s
        add             \s3\().4s,  \s3\().4s,  \s2\().4s
        mov             \acc\().16b, \s3\().16b
.endm

.macro inv_wht4_1d_s32 c0, c1, c2, c3, t0, t2, t4
        add             v\t0\().4s,  v\c0\().4s,  v\c1\().4s
        sub             v\t2\().4s,  v\c2\().4s,  v\c3\().4s
        sub             v\t4\().4s,  v\t0\().4s,  v\t2\().4s
        sshr            v\t4\().4s,  v\t4\().4s,  #1
        sub             v\c2\().4s,  v\t4\().4s,  v\c1\().4s
        sub             v\c1\().4s,  v\t4\().4s,  v\c3\().4s
        sub             v\c0\().4s,  v\t0\().4s,  v\c1\().4s
        add             v\c3\().4s,  v\t2\().4s,  v\c2\().4s
.endm

// x0: dst, x1: dst_stride, x2: c, x3: w, x4: h, x5: shift, x6: txtp,
// x7: bitdepth_max
.macro residual_add_idtx_s32 name, amount
function \name, export=1
        lsl             x8,  x3,  #2
        lsr             w9,  w6,  #8
        neg             w10, w5
        dup             v30.8h,  w7   // bitdepth_max
        mov             w11, #\amount
        dup             v31.4s,  w10  // -shift
        dup             v0.4s,   w11  // amount
        cbz             w9,  L(ridtx_s32_case0_\@)
        tbz             w9,  #1, L(ridtx_s32_case1_\@)

        mov             w12, w3
L(ridtx_s32_case2_x_\@):
        mov             x13, x2
        mov             x14, x0
        movi            v24.16b, #0
        mov             w11, w4
L(ridtx_s32_case2_y_\@):
        load_idtx_s32_x4 x13, x8,  x16, 16, 17, 18, 19, 1
        prefix_sum_accum_s32 v24, v16, v17, v18, v19
        residual_add_store4_u16_x4 x14, x1,  x16, 16, 17, 18, 19, 1
        subs            w11, w11, #4
        b.ne            L(ridtx_s32_case2_y_\@)
        add             x2,  x2,  #16
        add             x0,  x0,  #8
        subs            w12, w12, #4
        b.ne            L(ridtx_s32_case2_x_\@)
        ret

L(ridtx_s32_case1_\@):
        mov             w12, w4
L(ridtx_s32_case1_y_\@):
        movi            v24.16b, #0
        mov             x13, x2
        mov             x14, x0
        mov             w15, w3
L(ridtx_s32_case1_x_\@):
        load_idtx_s32_x4 x13, x8,  x16, 16, 17, 18, 19
        transpose_4x4s  v16, v17, v18, v19, v20, v21, v22, v23
        prefix_sum_accum_s32 v24, v16, v17, v18, v19
        transpose_4x4s  v16, v17, v18, v19, v20, v21, v22, v23
        residual_add_store4_u16_x4 x14, x1,  x16, 16, 17, 18, 19
        add             x13, x13, #16
        add             x14, x14, #8
        subs            w15, w15, #4
        b.ne            L(ridtx_s32_case1_x_\@)
        add             x2,  x2,  x8,  lsl #2
        add             x0,  x0,  x1,  lsl #2
        subs            w12, w12, #4
        b.ne            L(ridtx_s32_case1_y_\@)
        ret

L(ridtx_s32_case0_\@):
        mov             w12, w4
L(ridtx_s32_case0_y_\@):
        mov             x13, x2
        mov             x14, x0
        mov             w15, w3
L(ridtx_s32_case0_x_\@):
        load_idtx_s32_x4 x13, x8,  x16, 16, 17, 18, 19
        residual_add_store4_u16_x4 x14, x1,  x16, 16, 17, 18, 19
        add             x13, x13, #16
        add             x14, x14, #8
        subs            w15, w15, #4
        b.ne            L(ridtx_s32_case0_x_\@)
        add             x2,  x2,  x8,  lsl #2
        add             x0,  x0,  x1,  lsl #2
        subs            w12, w12, #4
        b.ne            L(ridtx_s32_case0_y_\@)
        ret
endfunc
.endm

// x0: dst, x1: dst_stride, x2: c, x3: w, x4: h, x5: shift, x6: txtp,
// x7: bitdepth_max
residual_add_idtx_s32 residual_add_idtx4_16bpc_neon, 128
residual_add_idtx_s32 residual_add_idtx8_16bpc_neon, 181
residual_add_idtx_s32 residual_add_idtx16_16bpc_neon, 256
residual_add_idtx_s32 residual_add_idtx32_16bpc_neon, 362

// x0: dst, x1: dst_stride, x2: coeff, x3: txtp, x4: bitdepth_max
function inv_txfm_add_4x4_wht_wht_16bpc_neon, export=1
        lsr             w6,  w3,  #8
        dup             v30.8h,  w4  // bitdepth_max
        ldp             q16, q17, [x2]
        ldp             q18, q19, [x2,  #32]
        sshr            v16.4s,  v16.4s,  #3
        sshr            v17.4s,  v17.4s,  #3
        sshr            v18.4s,  v18.4s,  #3
        sshr            v19.4s,  v19.4s,  #3

        stp             xzr, xzr, [x2]
        stp             xzr, xzr, [x2,  #16]
        stp             xzr, xzr, [x2,  #32]
        stp             xzr, xzr, [x2,  #48]

        inv_wht4_1d_s32 16, 17, 18, 19, 20, 21, 22
        transpose_4x4s  v16, v17, v18, v19, v20, v21, v22, v23
        inv_wht4_1d_s32 16, 17, 18, 19, 20, 21, 22

        cbz             w6,  L(wht4_s32_store)
        tbz             w6,  #1, L(wht4_s32_case1)

        prefix_sum_local_s32 v16, v17, v18, v19
        b               L(wht4_s32_store)

L(wht4_s32_case1):
        transpose_4x4s  v16, v17, v18, v19, v20, v21, v22, v23
        prefix_sum_local_s32 v16, v17, v18, v19
        transpose_4x4s  v16, v17, v18, v19, v20, v21, v22, v23

L(wht4_s32_store):
        residual_add_store4_u16_x4 x0,  x1,  x7,  16, 17, 18, 19
        ret
endfunc

// x0: dst, x1: dst_stride, x2: coeff, x3: shift0, x4: shift1, x5: w,
// x6: h, x7: is_rect2, [sp]: bitdepth_max
function itx_dc_only_16bpc_neon, export=1
        add             w8,  w3,  w4
        ldr             w10, [x2]      // dc = coeff[0]
        sub             w8,  w8,  #12  // shift = shift0 + shift1 - 12
        mov             w9,  #1
        str             wzr, [x2]
        sub             w11, w8,  #1
        lsl             w9,  w9,  w11
        add             w9,  w9,  w3
        sub             w9,  w9,  #6  // rnd = (1 << (shift - 1)) + shift0 - 6
        cbz             w7,  1f       // If !is_rect2 skip to 1f.

        mov             w11, #181
        mov             w12, #128
        madd            w10, w10, w11, w12
        asr             w10, w10, #8  // dc = (dc * 181 + 128) >> 8
1:
        ldr             w11, [sp]     // bitdepth_max
        add             w10, w10, w9
        asr             w10, w10, w8  // dc = (dc + rnd) >> shift
        fmov            s31, w10
        dup             v30.8h,  w11
        sqxtn           v31.4h,  v31.4s
        dup             v31.8h,  v31.h[0]
        cmp             w5,  #8
        b.eq            L(itx_dc_only_w8)
        b.lt            L(itx_dc_only_w4)

L(itx_dc_only_w16_y):
        mov             x9,  x0
        mov             x11, x0
        mov             w10, w5
L(itx_dc_only_w16_x):
        ldr             q0,  [x9], #16
        subs            w10, w10, #8
        usqadd          v0.8h,   v31.8h
        umin            v0.8h,   v0.8h,   v30.8h
        str             q0,  [x11], #16
        b.ne            L(itx_dc_only_w16_x)
        subs            w6,  w6,  #1
        add             x0,  x0,  x1
        b.ne            L(itx_dc_only_w16_y)
        ret

L(itx_dc_only_w8):
        ldr             q0,  [x0]
        subs            w6,  w6,  #1
        usqadd          v0.8h,   v31.8h
        umin            v0.8h,   v0.8h,   v30.8h
        str             q0,  [x0]
        add             x0,  x0,  x1
        b.ne            L(itx_dc_only_w8)
        ret

L(itx_dc_only_w4):
        ldr             d0,  [x0]
        ldr             d1,  [x0, x1]
        subs            w6,  w6,  #2
        usqadd          v0.4h,   v31.4h
        usqadd          v1.4h,   v31.4h
        umin            v0.4h,   v0.4h,   v30.4h
        umin            v1.4h,   v1.4h,   v30.4h
        str             d0,  [x0]
        str             d1,  [x0, x1]
        add             x0,  x0,  x1, lsl #1
        b.ne            L(itx_dc_only_w4)
        ret
endfunc

const dct4_coeffs_s32, align=4
        .word            64,   83,   64,   35
        .word            64,   35,  -64,  -83
        .word            64,  -35,  -64,   83
        .word            64,  -83,   64,  -35
endconst

const dct8_coeffs_s32, align=4
        .word            64,   89,   83,   75,   64,   50,   35,   18
        .word            64,   75,   35,  -18,  -64,  -89,  -83,  -50
        .word            64,   50,  -35,  -89,  -64,   18,   83,   75
        .word            64,   18,  -83,  -50,   64,   75,  -35,  -89
        .word            64,  -18,  -83,   50,   64,  -75,  -35,   89
        .word            64,  -50,  -35,   89,  -64,  -18,   83,  -75
        .word            64,  -75,   35,   18,  -64,   89,  -83,   50
        .word            64,  -89,   83,  -75,   64,  -50,   35,  -18
endconst

const dct16_coeffs_s32, align=4
        .word            64,   90,   89,   87,   83,   80,   75,   70,   64,   57,   50,   43,   35,   26,   18,    9
        .word            64,   87,   75,   57,   35,    9,  -18,  -43,  -64,  -80,  -89,  -90,  -83,  -70,  -50,  -26
        .word            64,   80,   50,    9,  -35,  -70,  -89,  -87,  -64,  -26,   18,   57,   83,   90,   75,   43
        .word            64,   70,   18,  -43,  -83,  -87,  -50,    9,   64,   90,   75,   26,  -35,  -80,  -89,  -57
        .word            64,   57,  -18,  -80,  -83,  -26,   50,   90,   64,   -9,  -75,  -87,  -35,   43,   89,   70
        .word            64,   43,  -50,  -90,  -35,   57,   89,   26,  -64,  -87,  -18,   70,   83,    9,  -75,  -80
        .word            64,   26,  -75,  -70,   35,   90,   18,  -80,  -64,   43,   89,    9,  -83,  -57,   50,   87
        .word            64,    9,  -89,  -26,   83,   43,  -75,  -57,   64,   70,  -50,  -80,   35,   87,  -18,  -90
        .word            64,   -9,  -89,   26,   83,  -43,  -75,   57,   64,  -70,  -50,   80,   35,  -87,  -18,   90
        .word            64,  -26,  -75,   70,   35,  -90,   18,   80,  -64,  -43,   89,   -9,  -83,   57,   50,  -87
        .word            64,  -43,  -50,   90,  -35,  -57,   89,  -26,  -64,   87,  -18,  -70,   83,   -9,  -75,   80
        .word            64,  -57,  -18,   80,  -83,   26,   50,  -90,   64,    9,  -75,   87,  -35,  -43,   89,  -70
        .word            64,  -70,   18,   43,  -83,   87,  -50,   -9,   64,  -90,   75,  -26,  -35,   80,  -89,   57
        .word            64,  -80,   50,   -9,  -35,   70,  -89,   87,  -64,   26,   18,  -57,   83,  -90,   75,  -43
        .word            64,  -87,   75,  -57,   35,   -9,  -18,   43,  -64,   80,  -89,   90,  -83,   70,  -50,   26
        .word            64,  -90,   89,  -87,   83,  -80,   75,  -70,   64,  -57,   50,  -43,   35,  -26,   18,   -9
endconst

const dct32_coeffs_s32, align=4
        .word            64,   90,   90,   90,   89,   88,   87,   85,   83,   82,   80,   78,   75,   73,   70,   67
        .word            64,   61,   57,   54,   50,   47,   43,   39,   35,   30,   26,   22,   18,   13,    9,    4
        .word            64,   90,   87,   82,   75,   67,   57,   47,   35,   22,    9,   -4,  -18,  -30,  -43,  -54
        .word           -64,  -73,  -80,  -85,  -89,  -90,  -90,  -88,  -83,  -78,  -70,  -61,  -50,  -39,  -26,  -13
        .word            64,   88,   80,   67,   50,   30,    9,  -13,  -35,  -54,  -70,  -82,  -89,  -90,  -87,  -78
        .word           -64,  -47,  -26,   -4,   18,   39,   57,   73,   83,   90,   90,   85,   75,   61,   43,   22
        .word            64,   85,   70,   47,   18,  -13,  -43,  -67,  -83,  -90,  -87,  -73,  -50,  -22,    9,   39
        .word            64,   82,   90,   88,   75,   54,   26,   -4,  -35,  -61,  -80,  -90,  -89,  -78,  -57,  -30
        .word            64,   82,   57,   22,  -18,  -54,  -80,  -90,  -83,  -61,  -26,   13,   50,   78,   90,   85
        .word            64,   30,   -9,  -47,  -75,  -90,  -87,  -67,  -35,    4,   43,   73,   89,   88,   70,   39
        .word            64,   78,   43,   -4,  -50,  -82,  -90,  -73,  -35,   13,   57,   85,   89,   67,   26,  -22
        .word           -64,  -88,  -87,  -61,  -18,   30,   70,   90,   83,   54,    9,  -39,  -75,  -90,  -80,  -47
        .word            64,   73,   26,  -30,  -75,  -90,  -70,  -22,   35,   78,   90,   67,   18,  -39,  -80,  -90
        .word           -64,  -13,   43,   82,   89,   61,    9,  -47,  -83,  -88,  -57,   -4,   50,   85,   87,   54
        .word            64,   67,    9,  -54,  -89,  -78,  -26,   39,   83,   85,   43,  -22,  -75,  -90,  -57,    4
        .word            64,   90,   70,   13,  -50,  -88,  -80,  -30,   35,   82,   87,   47,  -18,  -73,  -90,  -61
        .word            64,   61,   -9,  -73,  -89,  -47,   26,   82,   83,   30,  -43,  -88,  -75,  -13,   57,   90
        .word            64,   -4,  -70,  -90,  -50,   22,   80,   85,   35,  -39,  -87,  -78,  -18,   54,   90,   67
        .word            64,   54,  -26,  -85,  -75,   -4,   70,   88,   35,  -47,  -90,  -61,   18,   82,   80,   13
        .word           -64,  -90,  -43,   39,   89,   67,   -9,  -78,  -83,  -22,   57,   90,   50,  -30,  -87,  -73
        .word            64,   47,  -43,  -90,  -50,   39,   90,   54,  -35,  -90,  -57,   30,   89,   61,  -26,  -88
        .word           -64,   22,   87,   67,  -18,  -85,  -70,   13,   83,   73,   -9,  -82,  -75,    4,   80,   78
        .word            64,   39,  -57,  -88,  -18,   73,   80,   -4,  -83,  -67,   26,   90,   50,  -47,  -90,  -30
        .word            64,   85,    9,  -78,  -75,   13,   87,   61,  -35,  -90,  -43,   54,   89,   22,  -70,  -82
        .word            64,   30,  -70,  -78,   18,   90,   43,  -61,  -83,    4,   87,   54,  -50,  -88,   -9,   82
        .word            64,  -39,  -90,  -22,   75,   73,  -26,  -90,  -35,   67,   80,  -13,  -89,  -47,   57,   85
        .word            64,   22,  -80,  -61,   50,   85,   -9,  -90,  -35,   73,   70,  -39,  -89,   -4,   87,   47
        .word           -64,  -78,   26,   90,   18,  -82,  -57,   54,   83,  -13,  -90,  -30,   75,   67,  -43,  -88
        .word            64,   13,  -87,  -39,   75,   61,  -57,  -78,   35,   88,   -9,  -90,  -18,   85,   43,  -73
        .word           -64,   54,   80,  -30,  -89,    4,   90,   22,  -83,  -47,   70,   67,  -50,  -82,   26,   90
        .word            64,    4,  -90,  -13,   89,   22,  -87,  -30,   83,   39,  -80,  -47,   75,   54,  -70,  -61
        .word            64,   67,  -57,  -73,   50,   78,  -43,  -82,   35,   85,  -26,  -88,   18,   90,   -9,  -90
        .word            64,   -4,  -90,   13,   89,  -22,  -87,   30,   83,  -39,  -80,   47,   75,  -54,  -70,   61
        .word            64,  -67,  -57,   73,   50,  -78,  -43,   82,   35,  -85,  -26,   88,   18,  -90,   -9,   90
        .word            64,  -13,  -87,   39,   75,  -61,  -57,   78,   35,  -88,   -9,   90,  -18,  -85,   43,   73
        .word           -64,  -54,   80,   30,  -89,   -4,   90,  -22,  -83,   47,   70,  -67,  -50,   82,   26,  -90
        .word            64,  -22,  -80,   61,   50,  -85,   -9,   90,  -35,  -73,   70,   39,  -89,    4,   87,  -47
        .word           -64,   78,   26,  -90,   18,   82,  -57,  -54,   83,   13,  -90,   30,   75,  -67,  -43,   88
        .word            64,  -30,  -70,   78,   18,  -90,   43,   61,  -83,   -4,   87,  -54,  -50,   88,   -9,  -82
        .word            64,   39,  -90,   22,   75,  -73,  -26,   90,  -35,  -67,   80,   13,  -89,   47,   57,  -85
        .word            64,  -39,  -57,   88,  -18,  -73,   80,    4,  -83,   67,   26,  -90,   50,   47,  -90,   30
        .word            64,  -85,    9,   78,  -75,  -13,   87,  -61,  -35,   90,  -43,  -54,   89,  -22,  -70,   82
        .word            64,  -47,  -43,   90,  -50,  -39,   90,  -54,  -35,   90,  -57,  -30,   89,  -61,  -26,   88
        .word           -64,  -22,   87,  -67,  -18,   85,  -70,  -13,   83,  -73,   -9,   82,  -75,   -4,   80,  -78
        .word            64,  -54,  -26,   85,  -75,    4,   70,  -88,   35,   47,  -90,   61,   18,  -82,   80,  -13
        .word           -64,   90,  -43,  -39,   89,  -67,   -9,   78,  -83,   22,   57,  -90,   50,   30,  -87,   73
        .word            64,  -61,   -9,   73,  -89,   47,   26,  -82,   83,  -30,  -43,   88,  -75,   13,   57,  -90
        .word            64,    4,  -70,   90,  -50,  -22,   80,  -85,   35,   39,  -87,   78,  -18,  -54,   90,  -67
        .word            64,  -67,    9,   54,  -89,   78,  -26,  -39,   83,  -85,   43,   22,  -75,   90,  -57,   -4
        .word            64,  -90,   70,  -13,  -50,   88,  -80,   30,   35,  -82,   87,  -47,  -18,   73,  -90,   61
        .word            64,  -73,   26,   30,  -75,   90,  -70,   22,   35,  -78,   90,  -67,   18,   39,  -80,   90
        .word           -64,   13,   43,  -82,   89,  -61,    9,   47,  -83,   88,  -57,    4,   50,  -85,   87,  -54
        .word            64,  -78,   43,    4,  -50,   82,  -90,   73,  -35,  -13,   57,  -85,   89,  -67,   26,   22
        .word           -64,   88,  -87,   61,  -18,  -30,   70,  -90,   83,  -54,    9,   39,  -75,   90,  -80,   47
        .word            64,  -82,   57,  -22,  -18,   54,  -80,   90,  -83,   61,  -26,  -13,   50,  -78,   90,  -85
        .word            64,  -30,   -9,   47,  -75,   90,  -87,   67,  -35,   -4,   43,  -73,   89,  -88,   70,  -39
        .word            64,  -85,   70,  -47,   18,   13,  -43,   67,  -83,   90,  -87,   73,  -50,   22,    9,  -39
        .word            64,  -82,   90,  -88,   75,  -54,   26,    4,  -35,   61,  -80,   90,  -89,   78,  -57,   30
        .word            64,  -88,   80,  -67,   50,  -30,    9,   13,  -35,   54,  -70,   82,  -89,   90,  -87,   78
        .word           -64,   47,  -26,    4,   18,  -39,   57,  -73,   83,  -90,   90,  -85,   75,  -61,   43,  -22
        .word            64,  -90,   87,  -82,   75,  -67,   57,  -47,   35,  -22,    9,    4,  -18,   30,  -43,   54
        .word           -64,   73,  -80,   85,  -89,   90,  -90,   88,  -83,   78,  -70,   61,  -50,   39,  -26,   13
        .word            64,  -90,   90,  -90,   89,  -88,   87,  -85,   83,  -82,   80,  -78,   75,  -73,   70,  -67
        .word            64,  -61,   57,  -54,   50,  -47,   43,  -39,   35,  -30,   26,  -22,   18,  -13,    9,   -4
endconst

const adst4_coeffs_s32, align=4
        .word            18,   50,   75,   89
        .word            50,   89,   18,  -75
        .word            75,   18,  -89,   50
        .word            89,  -75,   50,  -18
endconst

const adst8_coeffs_s32, align=4
        .word            11,   34,   54,   71,   84,   88,   79,   50
        .word            28,   74,   89,   68,   17,  -44,  -83,  -69
        .word            44,   89,   48,  -41,  -89,  -44,   50,   81
        .word            58,   76,  -34,  -86,   10,   88,    6,  -84
        .word            70,   39,  -87,    1,   86,  -44,  -59,   78
        .word            79,  -12,  -66,   87,  -35,  -44,   86,  -62
        .word            86,  -58,   12,   38,  -75,   88,  -74,   40
        .word            89,  -86,   79,  -70,   58,  -44,   29,  -14
endconst

const adst16_coeffs_s32, align=4
        .word             8,   25,   41,   55,   67,   77,   84,   88,   89,   87,   81,   73,   62,   48,   33,   17
        .word            17,   48,   73,   87,   88,   77,   55,   25,   -8,  -41,  -67,  -84,  -89,  -81,  -62,  -33
        .word            25,   67,   88,   81,   48,    0,  -48,  -81,  -88,  -67,  -25,   25,   67,   88,   81,   48
        .word            33,   81,   84,   41,  -25,  -77,  -87,  -48,   17,   73,   88,   55,   -8,  -67,  -89,  -62
        .word            41,   88,   62,  -17,  -81,  -77,   -8,   67,   87,   33,  -48,  -89,  -55,   25,   84,   73
        .word            48,   88,   25,  -67,  -81,    0,   81,   67,  -25,  -88,  -48,   48,   88,   25,  -67,  -81
        .word            55,   81,  -17,  -89,  -25,   77,   62,  -48,  -84,    8,   88,   33,  -73,  -67,   41,   87
        .word            62,   67,  -55,  -73,   48,   77,  -41,  -81,   33,   84,  -25,  -87,   17,   88,   -8,  -89
        .word            67,   48,  -81,  -25,   88,    0,  -88,   25,   81,  -48,  -67,   67,   48,  -81,  -25,   88
        .word            73,   25,  -89,   33,   67,  -77,  -17,   88,  -41,  -62,   81,    8,  -87,   48,   55,  -84
        .word            77,    0,  -77,   77,    0,  -77,   77,    0,  -77,   77,    0,  -77,   77,    0,  -77,   77
        .word            81,  -25,  -48,   88,  -67,    0,   67,  -88,   48,   25,  -81,   81,  -25,  -48,   88,  -67
        .word            84,  -48,   -8,   62,  -88,   77,  -33,  -25,   73,  -89,   67,  -17,  -41,   81,  -87,   55
        .word            87,  -67,   33,    8,  -48,   77,  -89,   81,  -55,   17,   25,  -62,   84,  -88,   73,  -41
        .word            88,  -81,   67,  -48,   25,    0,  -25,   48,  -67,   81,  -88,   88,  -81,   67,  -48,   25
        .word            89,  -88,   87,  -84,   81,  -77,   73,  -67,   62,  -55,   48,  -41,   33,  -25,   17,   -8
endconst

const flipadst4_coeffs_s32, align=4
        .word            89,   75,   50,   18
        .word            75,  -18,  -89,  -50
        .word            50,  -89,   18,   75
        .word            18,  -50,   75,  -89
endconst

const ddt8_coeffs_s32, align=4
        .word             4,    6,   22,   57,   96,  103,   78,   56
        .word             7,   14,   48,   94,   73,  -17,  -79,  -96
        .word            15,   36,   85,   76,  -43,  -80,    7,   98
        .word            33,   77,   88,  -26,  -69,   56,   56,  -77
        .word            65,  100,    0,  -73,   55,   15,  -82,   54
        .word            98,   45,  -86,   34,   20,  -66,   79,  -33
        .word           106,  -57,  -23,   54,  -71,   75,  -56,   19
        .word            80,  -98,   82,  -66,   53,  -41,   26,   -6
endconst

const ddt16_coeffs_s32, align=4
        .word            12,   17,   37,   45,   47,   60,   64,   82,   89,  100,   92,   84,   69,   50,   51,   44
        .word            15,   23,   49,   60,   60,   74,   70,   73,   48,    9,  -35,  -71,  -83,  -79,  -89,  -95
        .word            19,   30,   60,   69,   61,   64,   40,    3,  -53,  -99,  -91,  -46,    2,   47,   73,  124
        .word            23,   38,   69,   73,   49,   28,  -19,  -80,  -96,  -45,   42,   88,   75,   14,  -17, -126
        .word            30,   48,   75,   66,   19,  -31,  -79,  -91,   -5,   84,   71,  -16,  -78,  -60,  -45,  108
        .word            39,   61,   75,   40,  -29,  -87,  -78,   10,   89,   36,  -69,  -67,   18,   67,   89,  -81
        .word            51,   76,   61,   -8,  -77,  -82,   11,   94,   16,  -81,  -22,   79,   50,  -37, -103,   54
        .word            66,   87,   29,  -65,  -83,    4,   92,   18,  -83,    4,   85,  -22,  -85,   -6,   97,  -30
        .word            78,   83,  -18,  -91,  -16,   88,   28,  -84,   12,   73,  -60,  -46,   81,   49,  -83,   16
        .word            88,   59,  -67,  -57,   75,   54,  -85,   -5,   75,  -60,  -17,   84,  -43,  -80,   71,   -6
        .word            94,   19,  -96,   21,   93,  -55,  -41,   80,  -51,  -17,   77,  -68,   -6,   98,  -56,    1
        .word            97,  -30,  -83,   86,    3,  -77,   82,  -17,  -43,   76,  -70,   15,   53,  -99,   44,    3
        .word            93,  -73,  -28,   81,  -92,   29,   39,  -70,   81,  -55,   11,   46,  -81,   90,  -31,   -4
        .word            83,  -99,   40,    8,  -74,   88,  -83,   47,  -14,  -21,   56,  -83,   88,  -71,   22,    5
        .word            68,  -99,   84,  -69,   32,    3,  -37,   55,  -75,   81,  -83,   82,  -69,   48,  -11,   -3
        .word            50,  -76,   83,  -90,   97,  -86,   83,  -68,   67,  -56,   49,  -40,   32,  -19,    5,    2
endconst

const flipadst16_coeffs_s32, align=4
        .word            89,   88,   87,   84,   81,   77,   73,   67,   62,   55,   48,   41,   33,   25,   17,    8
        .word            88,   81,   67,   48,   25,    0,  -25,  -48,  -67,  -81,  -88,  -88,  -81,  -67,  -48,  -25
        .word            87,   67,   33,   -8,  -48,  -77,  -89,  -81,  -55,  -17,   25,   62,   84,   88,   73,   41
        .word            84,   48,   -8,  -62,  -88,  -77,  -33,   25,   73,   89,   67,   17,  -41,  -81,  -87,  -55
        .word            81,   25,  -48,  -88,  -67,    0,   67,   88,   48,  -25,  -81,  -81,  -25,   48,   88,   67
        .word            77,    0,  -77,  -77,    0,   77,   77,    0,  -77,  -77,    0,   77,   77,    0,  -77,  -77
        .word            73,  -25,  -89,  -33,   67,   77,  -17,  -88,  -41,   62,   81,   -8,  -87,  -48,   55,   84
        .word            67,  -48,  -81,   25,   88,    0,  -88,  -25,   81,   48,  -67,  -67,   48,   81,  -25,  -88
        .word            62,  -67,  -55,   73,   48,  -77,  -41,   81,   33,  -84,  -25,   87,   17,  -88,   -8,   89
        .word            55,  -81,  -17,   89,  -25,  -77,   62,   48,  -84,   -8,   88,  -33,  -73,   67,   41,  -87
        .word            48,  -88,   25,   67,  -81,    0,   81,  -67,  -25,   88,  -48,  -48,   88,  -25,  -67,   81
        .word            41,  -88,   62,   17,  -81,   77,   -8,  -67,   87,  -33,  -48,   89,  -55,  -25,   84,  -73
        .word            33,  -81,   84,  -41,  -25,   77,  -87,   48,   17,  -73,   88,  -55,   -8,   67,  -89,   62
        .word            25,  -67,   88,  -81,   48,    0,  -48,   81,  -88,   67,  -25,  -25,   67,  -88,   81,  -48
        .word            17,  -48,   73,  -87,   88,  -77,   55,  -25,   -8,   41,  -67,   84,  -89,   81,  -62,   33
        .word             8,  -25,   41,  -55,   67,  -77,   84,  -88,   89,  -87,   81,  -73,   62,  -48,   33,  -17
endconst

// void cctx_16bpc_neon(coef *const u, coef *const v, const int16_t angle[3],
//                      const size_t sz, const int bitdepth_max)
function cctx_16bpc_neon, export=1
        mov             w7,  #127
        ldr             s31, [x2]
        orr             w7,  w7,  w4,  lsl #7
        sxtl            v31.4s,  v31.4h
        dup             v30.4s,  w7
        mvn             v29.16b, v30.16b

1:
        ldp             q0,  q1,  [x0]
        ldp             q2,  q3,  [x0, #32]
        mul             v16.4s,  v0.4s,   v31.s[1]
        mul             v17.4s,  v1.4s,   v31.s[1]
        ldp             q4,  q5,  [x1]
        ldp             q6,  q7,  [x1, #32]
        mul             v18.4s,  v2.4s,   v31.s[1]
        mul             v19.4s,  v3.4s,   v31.s[1]
        add             x0,  x0,  #64
        add             x1,  x1,  #64

        mls             v16.4s,  v4.4s,   v31.s[0]
        mls             v17.4s,  v5.4s,   v31.s[0]
        mls             v18.4s,  v6.4s,   v31.s[0]
        mls             v19.4s,  v7.4s,   v31.s[0]

        mul             v20.4s,  v0.4s,   v31.s[0]
        mul             v21.4s,  v1.4s,   v31.s[0]
        ssra            v16.4s,  v16.4s,  #31
        ssra            v17.4s,  v17.4s,  #31
        mul             v22.4s,  v2.4s,   v31.s[0]
        mul             v23.4s,  v3.4s,   v31.s[0]
        ssra            v18.4s,  v18.4s,  #31
        ssra            v19.4s,  v19.4s,  #31

        mla             v20.4s,  v4.4s,   v31.s[1]
        mla             v21.4s,  v5.4s,   v31.s[1]
        srshr           v16.4s,  v16.4s,  #8
        srshr           v17.4s,  v17.4s,  #8
        mla             v22.4s,  v6.4s,   v31.s[1]
        mla             v23.4s,  v7.4s,   v31.s[1]
        srshr           v18.4s,  v18.4s,  #8
        srshr           v19.4s,  v19.4s,  #8

        ssra            v20.4s,  v20.4s,  #31
        ssra            v21.4s,  v21.4s,  #31
        ssra            v22.4s,  v22.4s,  #31
        ssra            v23.4s,  v23.4s,  #31

        srshr           v20.4s,  v20.4s,  #8
        srshr           v21.4s,  v21.4s,  #8
        srshr           v22.4s,  v22.4s,  #8
        srshr           v23.4s,  v23.4s,  #8

        smin            v16.4s,  v16.4s,  v30.4s
        smin            v17.4s,  v17.4s,  v30.4s
        smin            v18.4s,  v18.4s,  v30.4s
        smin            v19.4s,  v19.4s,  v30.4s

        smin            v20.4s,  v20.4s,  v30.4s
        smin            v21.4s,  v21.4s,  v30.4s
        smin            v22.4s,  v22.4s,  v30.4s
        smin            v23.4s,  v23.4s,  v30.4s

        smax            v16.4s,  v16.4s,  v29.4s
        smax            v17.4s,  v17.4s,  v29.4s
        smax            v18.4s,  v18.4s,  v29.4s
        smax            v19.4s,  v19.4s,  v29.4s

        subs            w3,  w3,  #16
        smax            v20.4s,  v20.4s,  v29.4s
        smax            v21.4s,  v21.4s,  v29.4s
        smax            v22.4s,  v22.4s,  v29.4s
        stp             q16, q17, [x0, #-64]
        smax            v23.4s,  v23.4s,  v29.4s
        stp             q18, q19, [x0, #-32]
        stp             q20, q21, [x1, #-64]
        stp             q22, q23, [x1, #-32]
        b.gt            1b

        ret
endfunc
