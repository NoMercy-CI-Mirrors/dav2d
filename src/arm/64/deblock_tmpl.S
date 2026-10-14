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

#define DST_STRIDE (16)

// Load the full segmap, transpose, and store on the stack.
// The stack pointer should already be decremented such that there is 256 bytes
// of free space from the pointer.
// Expected inputs:
// x1: segmap
// x9: segmap + seg_stride
// x2: seg_stride << 1
// x12: seg_stride << 2
// Vector registers v0-7 and v16-31 are clobbered.
.macro transpose_segmap
        // Subsampling layouts:
        // 4:2:0: up to 8x8
        // 4:2:2: up to 8x16
        // 4:4:4: up to 16x16
        // Callers provide (at least) the maximum layout's (for the respective
        // subsampling scheme) amount of (strided) memory in the segmap pointer,
        // and therefore safe loads require:
        // - Width <= 8 must be respected regardless.
        // - Height <= 8 must be respected iff width <= 8 also, as 4:2:0 chroma
        //   subsampling may supply only 8x8 pixels' worth of accessible memory
        //   from the segmap pointer.
        cmp             w6,  #8
        cset            w13, ls                             // w13 = width <= 8
        // If width > 8, immediately branch to the w16 loads, without changing
        // the NZCV flags. This ensures that we only branch on height <= 8 iff
        // the width is also <= 8.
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
        b.le            L(transpose_8)                     // height <= 8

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
        // Skip to the next stage if height <= 8 (and width <= 8), as we've
        // already zipped the eight rows together into the four full-width
        // vector registers.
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
.endm
