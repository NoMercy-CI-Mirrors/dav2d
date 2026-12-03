/*
 * Copyright © 2018, VideoLAN and dav2d authors
 * Copyright © 2019, Martin Storsjo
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
 */

#include "src/arm/asm.S"
#include "util.S"

#define BIT_MRL (15)
#define BIT_IBP (12)

// void ipred_dc_128_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                             const pixel *const topleft,
//                             const int width, const int height, const int a,
//                             const int max_width, const int max_height);
function ipred_dc_128_8bpc_neon, export=1
        clz             w3,  w3
        movrel          x5,  ipred_dc_128_tbl
        sub             w3,  w3,  #25
        ldrsw           x3,  [x5, w3, uxtw #2]
        movi            v0.16b,  #128
        add             x5,  x5,  x3
        add             x6,  x0,  x1
        lsl             x1,  x1,  #1
        br              x5
40:
        AARCH64_VALID_JUMP_TARGET
4:
        str             s0,  [x0]
        str             s0,  [x6]
        subs            w4,  w4,  #4
        str             s0,  [x0, x1]
        add             x0,  x0,  x1,  lsl #1
        str             s0,  [x6, x1]
        add             x6,  x6,  x1,  lsl #1
        b.gt            4b
        ret
80:
        AARCH64_VALID_JUMP_TARGET
8:
        st1             {v0.8b},  [x0], x1
        st1             {v0.8b},  [x6], x1
        subs            w4,  w4,  #4
        st1             {v0.8b},  [x0], x1
        st1             {v0.8b},  [x6], x1
        b.gt            8b
        ret
160:
        AARCH64_VALID_JUMP_TARGET
16:
        st1             {v0.16b}, [x0], x1
        st1             {v0.16b}, [x6], x1
        subs            w4,  w4,  #4
        st1             {v0.16b}, [x0], x1
        st1             {v0.16b}, [x6], x1
        b.gt            16b
        ret
320:
        AARCH64_VALID_JUMP_TARGET
        movi            v1.16b,  #128
32:
        st1             {v0.16b, v1.16b}, [x0], x1
        st1             {v0.16b, v1.16b}, [x6], x1
        subs            w4,  w4,  #4
        st1             {v0.16b, v1.16b}, [x0], x1
        st1             {v0.16b, v1.16b}, [x6], x1
        b.gt            32b
        ret
640:
        AARCH64_VALID_JUMP_TARGET
        movi            v1.16b,  #128
        movi            v2.16b,  #128
        movi            v3.16b,  #128
64:
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x0], x1
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x6], x1
        subs            w4,  w4,  #4
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x0], x1
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x6], x1
        b.gt            64b
        ret
endfunc

jumptable ipred_dc_128_tbl
        .word 640b - ipred_dc_128_tbl
        .word 320b - ipred_dc_128_tbl
        .word 160b - ipred_dc_128_tbl
        .word 80b  - ipred_dc_128_tbl
        .word 40b  - ipred_dc_128_tbl
endjumptable

// void ipred_h_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                        const pixel *const topleft,
//                        const int width, const int height, const int a,
//                        const int max_width, const int max_height);
function ipred_h_8bpc_neon, export=1
        clz             w11, w3
        and             w5,  w5,  #(1 << BIT_MRL)   // preserve only MRL bit
        sub             w11, w11, #25
        movrel          x10, ipred_h_tbl
        orr             w11, w11, w5,  lsr #(BIT_MRL - 3)
        sub             x2,  x2,  #4
        add             x6,  x1,  x1                // 4..16 blocks only
        ldrsw           x11, [x10, x11, lsl #2]
        add             x9,  x2,  w4,  uxtw #1      // MRL cases only
        mov             x7,  #-4
        add             x10, x10, x11
        add             x8,  x1,  x1,  lsl #1       // 4..16 blocks only
        br              x10

L(ipred_h_w4):
        AARCH64_VALID_JUMP_TARGET
1:
        ld4r            {v0.8b, v1.8b, v2.8b, v3.8b},  [x2],  x7
        subs            w4,  w4,  #4
        str             s3,  [x0]
        str             s2,  [x0, x1]
        str             s1,  [x0, x6]
        str             s0,  [x0, x8]
        add             x0,  x0,  x1,  lsl #2
        b.gt            1b
        ret

L(ipred_h_w4_mrl):
        AARCH64_VALID_JUMP_TARGET
        add             x9,  x9,  #(1 + 2 * 4)
1:
        ldr             s0,  [x2],  #-4
        ldr             s1,  [x9],  #-4
        urhadd          v0.8b,   v0.8b,   v1.8b
        dup             v3.8b,   v0.b[3]
        dup             v2.8b,   v0.b[2]
        dup             v1.8b,   v0.b[1]
        dup             v0.8b,   v0.b[0]
        subs            w4,  w4,  #4
        str             s3,  [x0]
        str             s2,  [x0, x1]
        str             s1,  [x0, x6]
        str             s0,  [x0, x8]
        add             x0,  x0,  x1,  lsl #2
        b.gt            1b
        ret

L(ipred_h_w8):
        AARCH64_VALID_JUMP_TARGET
1:
        ld4r            {v0.8b, v1.8b, v2.8b, v3.8b},  [x2],  x7
        subs            w4,  w4,  #4
        str             d3,  [x0]
        str             d2,  [x0, x1]
        str             d1,  [x0, x6]
        str             d0,  [x0, x8]
        add             x0,  x0,  x1,  lsl #2
        b.gt            1b
        ret

L(ipred_h_w8_mrl):
        AARCH64_VALID_JUMP_TARGET
        add             x9,  x9,  #(1 + 2 * 8)
1:
        ldr             s0,  [x2],  #-4
        ldr             s1,  [x9],  #-4
        urhadd          v0.8b,   v0.8b,   v1.8b
        dup             v3.8b,   v0.b[3]
        dup             v2.8b,   v0.b[2]
        dup             v1.8b,   v0.b[1]
        dup             v0.8b,   v0.b[0]
        subs            w4,  w4,  #4
        str             d3,  [x0]
        str             d2,  [x0, x1]
        str             d1,  [x0, x6]
        str             d0,  [x0, x8]
        add             x0,  x0,  x1,  lsl #2
        b.gt            1b
        ret

L(ipred_h_w16):
        AARCH64_VALID_JUMP_TARGET
1:
        ld4r            {v0.16b, v1.16b, v2.16b, v3.16b}, [x2],  x7
        subs            w4,  w4,  #4
        str             q3,  [x0]
        str             q2,  [x0, x1]
        str             q1,  [x0, x6]
        str             q0,  [x0, x8]
        add             x0,  x0,  x1,  lsl #2
        b.gt            1b
        ret

L(ipred_h_w16_mrl):
        AARCH64_VALID_JUMP_TARGET
        add             x9,  x9,  #(1 + 2 * 16)
1:
        ldr             s0,  [x2],  #-4
        ldr             s1,  [x9],  #-4
        urhadd          v0.8b,   v0.8b,   v1.8b
        dup             v3.16b,  v0.b[3]
        dup             v2.16b,  v0.b[2]
        dup             v1.16b,  v0.b[1]
        dup             v0.16b,  v0.b[0]
        subs            w4,  w4,  #4
        str             q3,  [x0]
        str             q2,  [x0, x1]
        str             q1,  [x0, x6]
        str             q0,  [x0, x8]
        add             x0,  x0,  x1,  lsl #2
        b.gt            1b
        ret

L(ipred_h_w32):
        AARCH64_VALID_JUMP_TARGET
        add             x6,  x0,  x1
1:
        ld4r            {v0.16b, v1.16b, v2.16b, v3.16b}, [x2],  x7
        stp             q3,  q3,  [x0]
        add             x0,  x0,  x1,  lsl #1
        stp             q2,  q2,  [x6]
        add             x6,  x6,  x1,  lsl #1
        subs            w4,  w4,  #4
        stp             q1,  q1,  [x0]
        add             x0,  x0,  x1,  lsl #1
        stp             q0,  q0,  [x6]
        add             x6,  x6,  x1,  lsl #1
        b.gt            1b
        ret

L(ipred_h_w32_mrl):
        AARCH64_VALID_JUMP_TARGET
        add             x9,  x9,  #(1 + 2 * 32)
        add             x6,  x0,  x1
1:
        ldr             s0,  [x2],  #-4
        ldr             s1,  [x9],  #-4
        urhadd          v0.8b,   v0.8b,   v1.8b
        dup             v3.16b,  v0.b[3]
        dup             v2.16b,  v0.b[2]
        dup             v1.16b,  v0.b[1]
        dup             v0.16b,  v0.b[0]
        stp             q3,  q3,  [x0]
        add             x0,  x0,  x1,  lsl #1
        stp             q2,  q2,  [x6]
        add             x6,  x6,  x1,  lsl #1
        subs            w4,  w4,  #4
        stp             q1,  q1,  [x0]
        add             x0,  x0,  x1,  lsl #1
        stp             q0,  q0,  [x6]
        add             x6,  x6,  x1,  lsl #1
        b.gt            1b
        ret

L(ipred_h_w64):
        AARCH64_VALID_JUMP_TARGET
        add             x6,  x0,  x1
1:
        ld4r            {v0.16b, v1.16b, v2.16b, v3.16b}, [x2],  x7
        stp             q3,  q3,  [x0]
        stp             q3,  q3,  [x0, #32]
        add             x0,  x0,  x1,  lsl #1
        stp             q2,  q2,  [x6]
        stp             q2,  q2,  [x6, #32]
        add             x6,  x6,  x1,  lsl #1
        subs            w4,  w4,  #4
        stp             q1,  q1,  [x0]
        stp             q1,  q1,  [x0, #32]
        add             x0,  x0,  x1,  lsl #1
        stp             q0,  q0,  [x6]
        stp             q0,  q0,  [x6, #32]
        add             x6,  x6,  x1,  lsl #1
        b.gt            1b
        ret

L(ipred_h_w64_mrl):
        AARCH64_VALID_JUMP_TARGET
        add             x9,  x9,  #(1 + 2 * 64)
        add             x6,  x0,  x1
1:
        ldr             s0,  [x2],  #-4
        ldr             s1,  [x9],  #-4
        urhadd          v0.8b,   v0.8b,   v1.8b
        dup             v3.16b,  v0.b[3]
        dup             v2.16b,  v0.b[2]
        dup             v1.16b,  v0.b[1]
        dup             v0.16b,  v0.b[0]
        stp             q3,  q3,  [x0]
        stp             q3,  q3,  [x0, #32]
        add             x0,  x0,  x1,  lsl #1
        stp             q2,  q2,  [x6]
        stp             q2,  q2,  [x6, #32]
        add             x6,  x6,  x1,  lsl #1
        subs            w4,  w4,  #4
        stp             q1,  q1,  [x0]
        stp             q1,  q1,  [x0, #32]
        add             x0,  x0,  x1,  lsl #1
        stp             q0,  q0,  [x6]
        stp             q0,  q0,  [x6, #32]
        add             x6,  x6,  x1,  lsl #1
        b.gt            1b
        ret
endfunc

jumptable ipred_h_tbl
        .word L(ipred_h_w64) - ipred_h_tbl
        .word L(ipred_h_w32) - ipred_h_tbl
        .word L(ipred_h_w16) - ipred_h_tbl
        .word L(ipred_h_w8)  - ipred_h_tbl
        .word L(ipred_h_w4)  - ipred_h_tbl
        .word 0, 0, 0
        .word L(ipred_h_w64_mrl) - ipred_h_tbl
        .word L(ipred_h_w32_mrl) - ipred_h_tbl
        .word L(ipred_h_w16_mrl) - ipred_h_tbl
        .word L(ipred_h_w8_mrl)  - ipred_h_tbl
        .word L(ipred_h_w4_mrl)  - ipred_h_tbl
endjumptable

// void ipred_v_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                        const pixel *const topleft,
//                        const int width, const int height, const int a,
//                        const int max_width, const int max_height);
function ipred_v_8bpc_neon, export=1
        clz             w11, w3
        and             w5,  w5,  #(1 << BIT_MRL)   // preserve only MRL bit
        sub             w11, w11, #25
        movrel          x10, ipred_v_tbl
        orr             w11, w11, w5,  lsr #(BIT_MRL - 3)
        add             x2,  x2,  #1
        ldrsw           x11, [x10, x11, lsl #2]
        add             x9,  x2,  w4,  uxtw #1      // MRL cases only
        add             x6,  x0,  x1
        add             x10, x10, x11
        add             x1,  x1,  x1
        br              x10

L(ipred_v_w4):
        AARCH64_VALID_JUMP_TARGET
        ldr             s0,  [x2]
4:
        str             s0,  [x0]
        str             s0,  [x6]
        subs            w4,  w4,  #4
        str             s0,  [x0, x1]
        add             x0,  x0,  x1,  lsl #1
        str             s0,  [x6, x1]
        add             x6,  x6,  x1,  lsl #1
        b.gt            4b
        ret
L(ipred_v_w4_mrl):
        AARCH64_VALID_JUMP_TARGET
        ldr             s0,  [x2]
        ldur            s1,  [x9, #(1 + 2 * 4)]
        urhadd          v0.8b,   v0.8b,   v1.8b
        b               4b

L(ipred_v_w8):
        AARCH64_VALID_JUMP_TARGET
        ldr             d0,  [x2]
8:
        st1             {v0.8b},   [x0],  x1
        st1             {v0.8b},   [x6],  x1
        subs            w4,  w4,  #4
        st1             {v0.8b},   [x0],  x1
        st1             {v0.8b},   [x6],  x1
        b.gt            8b
        ret
L(ipred_v_w8_mrl):
        AARCH64_VALID_JUMP_TARGET
        ldr             d0,  [x2]
        ldur            d1,  [x9, #(1 + 2 * 8)]
        urhadd          v0.8b,   v0.8b,   v1.8b
        b               8b

L(ipred_v_w16):
        AARCH64_VALID_JUMP_TARGET
        ldr             q0,  [x2]
16:
        st1             {v0.16b},  [x0],  x1
        st1             {v0.16b},  [x6],  x1
        subs            w4,  w4,  #4
        st1             {v0.16b},  [x0],  x1
        st1             {v0.16b},  [x6],  x1
        b.gt            16b
        ret
L(ipred_v_w16_mrl):
        AARCH64_VALID_JUMP_TARGET
        ldr             q0,  [x2]
        ldur            q1,  [x9, #(1 + 2 * 16)]
        urhadd          v0.16b,  v0.16b,  v1.16b
        b               16b

L(ipred_v_w32):
        AARCH64_VALID_JUMP_TARGET
        ldp             q0,  q1,  [x2]
32:
        st1             {v0.16b, v1.16b}, [x0],  x1
        st1             {v0.16b, v1.16b}, [x6],  x1
        subs            w4,  w4,  #4
        st1             {v0.16b, v1.16b}, [x0],  x1
        st1             {v0.16b, v1.16b}, [x6],  x1
        b.gt            32b
        ret
L(ipred_v_w32_mrl):
        AARCH64_VALID_JUMP_TARGET
        add             x9,  x9,  #(1 + 2 * 32)
        ldp             q0,  q1,  [x2]
        ldp             q2,  q3,  [x9]
        urhadd          v0.16b,  v0.16b,  v2.16b
        urhadd          v1.16b,  v1.16b,  v3.16b
        b               32b

L(ipred_v_w64):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x2]
64:
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x0],  x1
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x6],  x1
        subs            w4,  w4,  #4
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x0],  x1
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x6],  x1
        b.gt            64b
        ret
L(ipred_v_w64_mrl):
        AARCH64_VALID_JUMP_TARGET
        add             x9,  x9,  #(1 + 2 * 64)
        ldp             q0,  q1,  [x2]
        ldp             q4,  q5,  [x9]
        ldp             q2,  q3,  [x2, #32]
        urhadd          v0.16b,  v0.16b,  v4.16b
        ldp             q6,  q7,  [x9, #32]
        urhadd          v1.16b,  v1.16b,  v5.16b
        urhadd          v2.16b,  v2.16b,  v6.16b
        urhadd          v3.16b,  v3.16b,  v7.16b
        b               64b
endfunc

jumptable ipred_v_tbl
        .word L(ipred_v_w64) - ipred_v_tbl
        .word L(ipred_v_w32) - ipred_v_tbl
        .word L(ipred_v_w16) - ipred_v_tbl
        .word L(ipred_v_w8)  - ipred_v_tbl
        .word L(ipred_v_w4)  - ipred_v_tbl
        .word 0, 0, 0
        .word L(ipred_v_w64_mrl) - ipred_v_tbl
        .word L(ipred_v_w32_mrl) - ipred_v_tbl
        .word L(ipred_v_w16_mrl) - ipred_v_tbl
        .word L(ipred_v_w8_mrl)  - ipred_v_tbl
        .word L(ipred_v_w4_mrl)  - ipred_v_tbl
endjumptable

const ibp_weights2x, align=4
        .byte 0
        .byte 192
        .byte 172, 214
        .byte 154, 180, 204, 230
        .byte 142, 156, 172, 184, 200, 214, 228, 242    // len  8
        .byte 136, 144, 152, 158, 166, 174, 180, 188    // len 16
        .byte 196, 204, 212, 218, 226, 234, 242, 248
endconst

// void ipred_dc_top_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                             const pixel *const topleft,
//                             const int width, const int height, const int a,
//                             const int max_width, const int max_height);
function ipred_dc_top_8bpc_neon, export=1
        clz             w3,  w3
        and             w5,  w5,  #(1 << BIT_IBP)   // preserve only IBP bit
        sub             w3,  w3,  #25
        movrel          x7,  ipred_dc_top_tbl
        add             w3,  w3,  w5, lsr #(BIT_IBP - 3)
        add             x2,  x2,  #1                // topleft + 1
        ldrsw           x3,  [x7, x3, lsl #2]
        lsl             x5,  x1,  #1                // 2 * stride, for writing 2, 4 rows
        add             x7,  x7,  x3
        add             x6,  x1,  x1, lsl #1        // 3 * stride, for writing 4 rows
        br              x7

L(ipred_dc_top_w4):
        AARCH64_VALID_JUMP_TARGET
        ldr             s4,  [x2]
        uaddlv          h0,  v4.8b
        rshrn           v0.8b,   v0.8h,   #2        // DC = sum(topleft[1..5] + 2) >> 2
        dup             v0.8b,   v0.b[0]
4:
        subs            w4,  w4,  #4
        str             s0,  [x0]
        str             s0,  [x0,  x1]
        str             s0,  [x0,  x5]
        str             s0,  [x0,  x6]
        add             x0,  x0,  x1,  lsl #2
        b.gt            4b
        ret
L(ipred_dc_top_w4_ibp):
        AARCH64_VALID_JUMP_TARGET
        ldr             s4,  [x2]                   // topleft[1..5]
        lsr             w8,  w4,  #2                // height >> 2
        uaddlv          h0,  v4.8b                  // sum(topleft[1..5])
        and             w9,  w8,  #-4               // (height >> 2) & -4
        rshrn           v0.8b,   v0.8h,   #2        // DC = sum(topleft[1..5] + 2) >> 2
        smaddl          x10, w9,  w1,  x0           // address to fill by DC: dst + stride * ((height >> 4) & -4)
        dup             v0.8b,   v0.b[0]            // splat DC
        sub             w4,  w4,  w9                // rows filled by DC (aligned to 4)
4:                                                  // DC fill loop, 4 rows at a time
        str             s0,  [x10]
        subs            w4,  w4,  #4
        str             s0,  [x10, x1]
        str             s0,  [x10, x5]
        str             s0,  [x10, x6]
        add             x10, x10, x1,  lsl #2
        b.gt            4b

        tbz             w8,  #0,  1f                // special case, height = 4: 1 IBP row + 3 DC rows
        uhadd           v4.8b,   v4.8b,   v0.8b     // (topleft + DC) >> 1
        urhadd          v4.8b,   v4.8b,   v0.8b     // (32 * topleft + 96 * DC + 64) >> 7
        str             s4,  [x0]
        ret
1:
        movrel          x7,  ibp_weights2x
        movi            v6.16b,  #128
        add             x7,  x7,  x8                // w_y = &dav2d_dc_ibp_weights[height >> 2]
        usubl           v3.8h,   v4.8b,   v0.8b     // topleft[1..5] - DC
        zip1            v4.16b,  v6.16b,  v4.16b    // 256 * DC + 128 (rounding)
2:
        ldr             b6,  [x7]                   // w_y[y], also zero extend to avoid dependent uxtl
        ldr             b7,  [x7,  #1]              // w_y[y + 1], widen
        add             x7,  x7,  #2
        mul             v0.8h,   v3.8h,   v6.h[0]   // (topleft[1..5] - DC) * x_y[y]
        mul             v1.8h,   v3.8h,   v7.h[0]   // (topleft[1..5] - DC) * x_y[y + 1]
        subs            w8,  w8,  #2
        subhn           v0.8b,   v4.8h,   v0.8h     // (256 * DC + 128 - (topleft[1..5] - DC) * x_y[y]) >> 8
        subhn           v1.8b,   v4.8h,   v1.8h     // (256 * DC + 128 - (topleft[1..5] - DC) * x_y[y + 1]) >> 8
        str             s0,  [x0]
        str             s1,  [x0,  x1]
        add             x0,  x0,  x5
        b.gt            2b
        ret

L(ipred_dc_top_w8):
        AARCH64_VALID_JUMP_TARGET
        ldr             d4,  [x2]
        uaddlv          h0,  v4.8b
        rshrn           v0.8b,   v0.8h,   #3        // DC = sum(topleft[1..9] + 4) >> 3
        dup             v0.8b,   v0.b[0]
8:
        subs            w4,  w4,  #4
        str             d0,  [x0]
        str             d0,  [x0,  x1]
        str             d0,  [x0,  x5]
        str             d0,  [x0,  x6]
        add             x0,  x0,  x1,  lsl #2
        b.gt            8b
        ret
L(ipred_dc_top_w8_ibp):
        AARCH64_VALID_JUMP_TARGET
        ldr             d4,  [x2]
        lsr             w8,  w4,  #2
        uaddlv          h0,  v4.8b
        and             w9,  w8,  #-4
        rshrn           v0.8b,   v0.8h,   #3        // DC = sum(topleft[1..9] + 4) >> 3
        smaddl          x10, w9,  w1,  x0
        dup             v0.8b,   v0.b[0]
        sub             w4,  w4,  w9
8:
        str             d0,  [x10]
        subs            w4,  w4,  #4
        str             d0,  [x10, x1]
        str             d0,  [x10, x5]
        str             d0,  [x10, x6]
        add             x10, x10, x1,  lsl #2
        b.gt            8b

        tbz             w8,  #0,  1f
        uhadd           v4.8b,   v4.8b,   v0.8b
        urhadd          v4.8b,   v4.8b,   v0.8b
        str             d4,  [x0]
        ret
1:
        movrel          x7,  ibp_weights2x
        movi            v6.16b,  #128
        add             x7,  x7,  x8
        usubl           v3.8h,   v4.8b,   v0.8b
        zip1            v4.16b,  v6.16b,  v4.16b
2:
        ldr             b6,  [x7]
        ldr             b7,  [x7, #1]
        add             x7,  x7,  #2
        mul             v0.8h,   v3.8h,   v6.h[0]
        mul             v1.8h,   v3.8h,   v7.h[0]
        subs            w8,  w8,  #2
        subhn           v0.8b,   v4.8h,   v0.8h
        subhn           v1.8b,   v4.8h,   v1.8h
        str             d0,  [x0]
        str             d1,  [x0,  x1]
        add             x0,  x0,  x5
        b.gt            2b
        ret

L(ipred_dc_top_w16):
        AARCH64_VALID_JUMP_TARGET
        ldr             q4,  [x2]
        uaddlv          h0,  v4.16b
        rshrn           v0.8b,   v0.8h,   #4
        dup             v0.16b,  v0.b[0]
16:
        subs            w4,  w4,  #4
        str             q0,  [x0]
        str             q0,  [x0,  x1]
        str             q0,  [x0,  x5]
        str             q0,  [x0,  x6]
        add             x0,  x0,  x1,  lsl #2
        b.gt            16b
        ret
L(ipred_dc_top_w16_ibp):
        AARCH64_VALID_JUMP_TARGET
        ldr             q4,  [x2]
        lsr             w8,  w4,  #2
        uaddlv          h0,  v4.16b
        and             w9,  w8,  #-4
        rshrn           v0.8b,   v0.8h,   #4
        smaddl          x10, w9,  w1,  x0
        dup             v0.16b,  v0.b[0]
        sub             w4,  w4,  w9
16:
        str             q0,  [x10]
        subs            w4,  w4,  #4
        str             q0,  [x10, x1]
        str             q0,  [x10, x5]
        str             q0,  [x10, x6]
        add             x10, x10, x1,  lsl #2
        b.gt            16b

        tbz             w8,  #0,  1f
        uhadd           v4.16b,  v4.16b,  v0.16b
        urhadd          v4.16b,  v4.16b,  v0.16b
        str             q4,  [x0]
        ret
1:
        movrel          x7,  ibp_weights2x
        movi            v3.16b,  #128
        add             x7,  x7,  x8
        usubl           v16.8h,  v4.8b,   v0.8b
        usubl2          v17.8h,  v4.16b,  v0.16b
        zip1            v18.16b, v3.16b,  v4.16b
        zip2            v19.16b, v3.16b,  v4.16b
        add             x6,  x0,  x1
2:
        ldr             b6,  [x7]
        ldr             b7,  [x7,  #1]
        add             x7,  x7,  #2
        mul             v0.8h,   v16.8h,  v6.h[0]
        mul             v1.8h,   v17.8h,  v6.h[0]
        mul             v2.8h,   v16.8h,  v7.h[0]
        mul             v3.8h,   v17.8h,  v7.h[0]
        subhn           v0.8b,   v18.8h,  v0.8h
        subhn           v1.8b,   v19.8h,  v1.8h
        subs            w8,  w8,  #2
        subhn           v2.8b,   v18.8h,  v2.8h
        subhn           v3.8b,   v19.8h,  v3.8h
        st1             {v0.8b, v1.8b},  [x0],  x5
        st1             {v2.8b, v3.8b},  [x6],  x5
        b.gt            2b
        ret

L(ipred_dc_top_w32):
        AARCH64_VALID_JUMP_TARGET
        ldp             q4,  q5,  [x2]
        add             x6,  x0,  x1
        uaddlv          h0,  v4.16b
        uaddlv          h1,  v5.16b
        add             v0.4h,   v0.4h,   v1.4h
        rshrn           v0.8b,   v0.8h,   #5
        dup             v0.16b,  v0.b[0]
        dup             v1.16b,  v0.b[0]
32:
        st1             {v0.16b, v1.16b}, [x0],  x5
        st1             {v0.16b, v1.16b}, [x6],  x5
        subs            w4,  w4,  #4
        st1             {v0.16b, v1.16b}, [x0],  x5
        st1             {v0.16b, v1.16b}, [x6],  x5
        b.gt            32b
        ret
L(ipred_dc_top_w32_ibp):
        AARCH64_VALID_JUMP_TARGET
        ldp             q4,  q5,  [x2]
        lsr             w8,  w4,  #2
        uaddlv          h0,  v4.16b
        uaddlv          h1,  v5.16b
        and             w9,  w8,  #-4
        add             v0.4h,   v0.4h,   v1.4h
        smaddl          x10, w9,  w1,  x0
        rshrn           v0.8b,   v0.8h,   #5
        sub             w4,  w4,  w9
        dup             v0.16b,  v0.b[0]
        dup             v1.16b,  v0.b[0]
        add             x6,  x10, x1
32:
        st1             {v0.16b, v1.16b}, [x10], x5
        st1             {v0.16b, v1.16b}, [x6],  x5
        subs            w4,  w4,  #4
        st1             {v0.16b, v1.16b}, [x10], x5
        st1             {v0.16b, v1.16b}, [x6],  x5
        b.gt            32b

        tbz             w8,  #0,  1f
        uhadd           v4.16b,  v4.16b,  v0.16b
        uhadd           v5.16b,  v5.16b,  v0.16b
        urhadd          v4.16b,  v4.16b,  v0.16b
        urhadd          v5.16b,  v5.16b,  v0.16b
        stp             q4,  q5,  [x0]
        ret
1:
        movrel          x7,  ibp_weights2x
        movi            v3.16b,  #128
        add             x7,  x7,  x8
        usubl           v16.8h,  v4.8b,   v0.8b
        usubl2          v17.8h,  v4.16b,  v0.16b
        usubl           v18.8h,  v5.8b,   v0.8b
        usubl2          v19.8h,  v5.16b,  v0.16b
        zip1            v20.16b, v3.16b,  v4.16b
        zip2            v21.16b, v3.16b,  v4.16b
        zip1            v22.16b, v3.16b,  v5.16b
        zip2            v23.16b, v3.16b,  v5.16b
2:
        ldr             b7,  [x7],  #1
        mul             v0.8h,   v16.8h,  v7.h[0]
        mul             v1.8h,   v18.8h,  v7.h[0]
        mul             v2.8h,   v17.8h,  v7.h[0]
        mul             v3.8h,   v19.8h,  v7.h[0]
        subhn           v0.8b,   v20.8h,  v0.8h
        subhn           v1.8b,   v22.8h,  v1.8h
        subhn2          v0.16b,  v21.8h,  v2.8h
        subhn2          v1.16b,  v23.8h,  v3.8h
        subs            w8,  w8,  #1
        st1             {v0.16b, v1.16b}, [x0],  x1
        b.gt            2b
        ret

L(ipred_dc_top_w64):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v4.16b, v5.16b, v6.16b, v7.16b}, [x2]
        add             x6,  x0,  x1
        uaddlv          h0,  v4.16b
        uaddlv          h1,  v5.16b
        uaddlv          h2,  v6.16b
        uaddlv          h3,  v7.16b
        add             v0.4h,   v0.4h,   v1.4h
        add             v2.4h,   v2.4h,   v3.4h
        add             v0.4h,   v0.4h,   v2.4h
        rshrn           v0.8b,   v0.8h,   #6
        dup             v0.16b,  v0.b[0]
        dup             v1.16b,  v0.b[0]
        dup             v2.16b,  v0.b[0]
        dup             v3.16b,  v0.b[0]
64:
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x0],  x5
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x6],  x5
        subs            w4,  w4,  #4
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x0],  x5
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x6],  x5
        b.gt            64b
        ret
L(ipred_dc_top_w64_ibp):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v4.16b, v5.16b, v6.16b, v7.16b}, [x2]
        lsr             w8,  w4,  #2
        uaddlv          h0,  v4.16b
        uaddlv          h1,  v5.16b
        uaddlv          h2,  v6.16b
        uaddlv          h3,  v7.16b
        add             v0.4h,   v0.4h,   v1.4h
        add             v2.4h,   v2.4h,   v3.4h
        and             w9,  w8,  #-4
        add             v0.4h,   v0.4h,   v2.4h
        sub             w4,  w4,  w9
        rshrn           v0.8b,   v0.8h,   #6
        smaddl          x10, w9,  w1,  x0
        dup             v0.16b,  v0.b[0]
        dup             v1.16b,  v0.b[0]
        dup             v2.16b,  v0.b[0]
        dup             v3.16b,  v0.b[0]
        add             x6,  x10, x1
64:
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x10], x5
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x6],  x5
        subs            w4,  w4,  #4
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x10], x5
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x6],  x5
        b.gt            64b

        tbz             w8,  #0,  1f
        uhadd           v4.16b,  v4.16b,  v0.16b
        uhadd           v5.16b,  v5.16b,  v0.16b
        uhadd           v6.16b,  v6.16b,  v0.16b
        uhadd           v7.16b,  v7.16b,  v0.16b
        urhadd          v4.16b,  v4.16b,  v0.16b
        urhadd          v5.16b,  v5.16b,  v0.16b
        urhadd          v6.16b,  v6.16b,  v0.16b
        urhadd          v7.16b,  v7.16b,  v0.16b
        st1             {v4.16b, v5.16b, v6.16b, v7.16b}, [x0]
        ret
1:
        movrel          x7,  ibp_weights2x
        movi            v3.16b,  #128
        add             x7,  x7,  x8
        usubl           v16.8h,  v4.8b,   v0.8b
        usubl2          v17.8h,  v4.16b,  v0.16b
        usubl           v18.8h,  v5.8b,   v0.8b
        usubl2          v19.8h,  v5.16b,  v0.16b
        usubl           v20.8h,  v6.8b,   v0.8b
        usubl2          v21.8h,  v6.16b,  v0.16b
        usubl           v22.8h,  v7.8b,   v0.8b
        usubl2          v23.8h,  v7.16b,  v0.16b
        zip1            v24.16b, v3.16b,  v4.16b
        zip2            v25.16b, v3.16b,  v4.16b
        zip1            v26.16b, v3.16b,  v5.16b
        zip2            v27.16b, v3.16b,  v5.16b
        zip1            v28.16b, v3.16b,  v6.16b
        zip2            v29.16b, v3.16b,  v6.16b
        zip1            v30.16b, v3.16b,  v7.16b
        zip2            v31.16b, v3.16b,  v7.16b
2:
        ldr             b7,  [x7],  #1
        mul             v0.8h,   v16.8h,  v7.h[0]
        mul             v1.8h,   v18.8h,  v7.h[0]
        mul             v2.8h,   v17.8h,  v7.h[0]
        mul             v3.8h,   v19.8h,  v7.h[0]
        subhn           v0.8b,   v24.8h,  v0.8h
        subhn           v1.8b,   v26.8h,  v1.8h
        subhn2          v0.16b,  v25.8h,  v2.8h
        subhn2          v1.16b,  v27.8h,  v3.8h
        subs            w8,  w8,  #1
        mul             v4.8h,   v20.8h,  v7.h[0]
        mul             v5.8h,   v22.8h,  v7.h[0]
        mul             v6.8h,   v21.8h,  v7.h[0]
        mul             v7.8h,   v23.8h,  v7.h[0]
        subhn           v2.8b,   v28.8h,  v4.8h
        subhn           v3.8b,   v30.8h,  v5.8h
        subhn2          v2.16b,  v29.8h,  v6.8h
        subhn2          v3.16b,  v31.8h,  v7.8h
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x0],  x1
        b.gt            2b
        ret
endfunc

jumptable ipred_dc_top_tbl
        .word L(ipred_dc_top_w64) - ipred_dc_top_tbl
        .word L(ipred_dc_top_w32) - ipred_dc_top_tbl
        .word L(ipred_dc_top_w16) - ipred_dc_top_tbl
        .word L(ipred_dc_top_w8)  - ipred_dc_top_tbl
        .word L(ipred_dc_top_w4)  - ipred_dc_top_tbl
        .word 0, 0, 0
        .word L(ipred_dc_top_w64_ibp) - ipred_dc_top_tbl
        .word L(ipred_dc_top_w32_ibp) - ipred_dc_top_tbl
        .word L(ipred_dc_top_w16_ibp) - ipred_dc_top_tbl
        .word L(ipred_dc_top_w8_ibp)  - ipred_dc_top_tbl
        .word L(ipred_dc_top_w4_ibp)  - ipred_dc_top_tbl
endjumptable

// void ipred_dc_left_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                              const pixel *const topleft,
//                              const int width, const int height, const int a,
//                              const int max_width, const int max_height);
function ipred_dc_left_8bpc_neon, export=1
        clz             w7,  w4
        clz             w3,  w3
        sub             w7,  w7,  #12               // 25 leading bits, minus table offset 5+3+5
        sub             w3,  w3,  #25
        and             w5,  w5,  #(1 << BIT_IBP)   // preserve only IBP bit
        movrel          x9,  ipred_dc_left_tbl
        add             w3,  w3,  w5,  lsr #(BIT_IBP - 3)
        ldrsw           x7,  [x9, x7, lsl #2]
        ldrsw           x3,  [x9, x3, lsl #2]
        sub             x8,  x2,  w4, uxtw
        add             x6,  x0,  x1
        lsl             x1,  x1,  #1
        add             x7,  x9,  x7
        add             x3,  x9,  x3
        br              x7

L(ipred_dc_left_h4):
        AARCH64_VALID_JUMP_TARGET
        ldr             s0,  [x8]
        uaddlv          h0,      v0.8b
        rshrn           v0.8b,   v0.8h,   #2
        dup             v0.16b,  v0.b[0]
        br              x3
L(ipred_dc_left_w4):
        AARCH64_VALID_JUMP_TARGET
1:
        str             s0,  [x0]
        str             s0,  [x6]
        subs            w4,  w4,  #4
        str             s0,  [x0, x1]
        add             x0,  x0,  x1,  lsl #1
        str             s0,  [x6, x1]
        add             x6,  x6,  x1,  lsl #1
        b.gt            1b
        ret
L(ipred_dc_left_w4_ibp):
        AARCH64_VALID_JUMP_TARGET
        mov             v4.16b,  v0.16b
        mov             v3.16b,  v0.16b
1:
        ldr             s1,  [x2, #-4]!
        uhadd           v2.8b,   v0.8b,   v1.8b     // (left + dc) / 2
        urhadd          v2.8b,   v0.8b,   v2.8b     // dst[4] = ((left + dc) / 2 + dc + 1) / 2 = (left * 32 + dc * 96 + 64) >> 7
        subs            w4,  w4,  #4
        mov             v4.b[0], v2.b[3]            // dst[3], dc...
        mov             v3.b[0], v2.b[2]            // dst[2], dc...
        str             s4,  [x0]
        mov             v4.b[0], v2.b[1]
        str             s3,  [x6]
        mov             v3.b[0], v2.b[0]
        str             s4,  [x0, x1]
        add             x0,  x0,  x1,  lsl #1
        str             s3,  [x6, x1]
        add             x6,  x6,  x1,  lsl #1
        b.gt            1b
        ret

L(ipred_dc_left_h8):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.8b},  [x8]
        uaddlv          h0,      v0.8b
        rshrn           v0.8b,   v0.8h,   #3
        dup             v0.16b,  v0.b[0]
        br              x3
L(ipred_dc_left_w8):
        AARCH64_VALID_JUMP_TARGET
1:
        st1             {v0.8b},  [x0], x1
        st1             {v0.8b},  [x6], x1
        subs            w4,  w4,  #4
        st1             {v0.8b},  [x0], x1
        st1             {v0.8b},  [x6], x1
        b.gt            1b
        ret
L(ipred_dc_left_w8_ibp):
        AARCH64_VALID_JUMP_TARGET
        movi            v7.4h,   #172
        movi            v6.8h,   #128
        orr             v7.4h,   #214, lsl #8       // w_x[2] = 2 * [86, 107],... (4x)
        mov             v18.8b,  v0.8b
        umlal           v6.8h,   v0.8b,   v7.8b     // dc * w_x[2] + 128 (rounding)
        neg             v7.8b,   v7.8b              // 256 - w_x[2]
        mov             v17.8b,  v0.8b
        mov             v16.8b,  v0.8b
1:
        ldr             s1,  [x2, #-4]!
        zip1            v1.8b,   v1.8b,   v1.8b     // left[0] (2x), left[1] (2x), ...
        umull           v2.8h,   v1.8b,   v7.8b     // left[0..3] * (256 - w_x[2])
        addhn           v2.8b,   v2.8h,   v6.8h     // dst[0..7] = (left[0..3] * (256 - w_x[2]) + dc * w_x[2] + 128) >> 8
        subs            w4,  w4,  #4
        ext             v19.8b,  v2.8b,   v0.8b,   #6   // dst[6..7], dc (6x)
        mov             v18.h[0], v2.h[2]           // dst[4..5], dc (6x)
        mov             v17.h[0], v2.h[1]           // dst[2..3], dc (6x)
        mov             v16.h[0], v2.h[0]           // dst[0..1], dc (6x)
        st1             {v19.8b}, [x0], x1
        st1             {v18.8b}, [x6], x1
        st1             {v17.8b}, [x0], x1
        st1             {v16.8b}, [x6], x1
        b.gt            1b
        ret

L(ipred_dc_left_h16):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.16b}, [x8]
        uaddlv          h0,      v0.16b
        rshrn           v0.8b,   v0.8h,   #4
        dup             v0.16b,  v0.b[0]
        br              x3
L(ipred_dc_left_w16):
        AARCH64_VALID_JUMP_TARGET
1:
        st1             {v0.16b}, [x0], x1
        st1             {v0.16b}, [x6], x1
        subs            w4,  w4,  #4
        st1             {v0.16b}, [x0], x1
        st1             {v0.16b}, [x6], x1
        b.gt            1b
        ret
L(ipred_dc_left_w16_ibp):
        AARCH64_VALID_JUMP_TARGET
        mov             w3,  #0xB49A
        movk            w3,  #0xE6CC, lsl #16
        movi            v6.8h,   #128
        dup             v7.4s,   w3                 // w_x[4] = 2 * [77, 90, 102, 115],... (4x)
        mov             v18.16b, v0.16b
        umlal           v6.8h,   v0.8b,  v7.8b      // dc * w_x[4] + 128 (rounding)
        neg             v7.16b,  v7.16b             // 256 - w_x[4]
        mov             v17.16b, v0.16b
        mov             v16.16b, v0.16b
1:
        ldr             s1,  [x2, #-4]!
        zip1            v1.8b,   v1.8b,   v1.8b
        zip1            v1.16b,  v1.16b,  v1.16b    // left[0] (4x), left[1] (4x), ...
        umull           v2.8h,   v1.8b,   v7.8b     // left[0] * (256 - w_x[4]), left[1] * (256 - w_x[4])
        umull2          v3.8h,   v1.16b,  v7.16b    // left[2] * (256 - w_x[4]), left[3] * (256 - w_x[4])
        addhn           v1.8b,   v2.8h,   v6.8h     // dst[0..7]  = (left[0..1] * (256 - w_x[4]) + dc * w_x[4] + 128) >> 8
        addhn2          v1.16b,  v3.8h,   v6.8h     // dst[8..15] = (left[2..3] * (256 - w_x[4]) + dc * w_x[4] + 128) >> 8
        subs            w4,  w4,  #4
        ext             v19.16b,  v1.16b,  v0.16b,  #12 // dst[12..15], dc (12x)
        mov             v18.s[0], v1.s[2]           // dst[8..11], dc (12x)
        mov             v17.s[0], v1.s[1]           // dst[4..7], dc (12x)
        st1             {v19.16b}, [x0], x1
        mov             v16.s[0], v1.s[0]           // dst[0..3], dc (12x)
        st1             {v18.16b}, [x6], x1
        st1             {v17.16b}, [x0], x1
        st1             {v16.16b}, [x6], x1
        b.gt            1b
        ret

L(ipred_dc_left_h32):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.16b, v1.16b}, [x8]
        uaddlv          h0,      v0.16b
        uaddlv          h1,      v1.16b
        add             v0.4h,   v0.4h,   v1.4h
        rshrn           v0.8b,   v0.8h,   #5
        dup             v0.16b,  v0.b[0]
        br              x3
L(ipred_dc_left_w32):
        AARCH64_VALID_JUMP_TARGET
        mov             v1.16b,  v0.16b
1:
        st1             {v0.16b, v1.16b}, [x0], x1
        st1             {v0.16b, v1.16b}, [x6], x1
        subs            w4,  w4,  #4
        st1             {v0.16b, v1.16b}, [x0], x1
        st1             {v0.16b, v1.16b}, [x6], x1
        b.gt            1b
        ret
L(ipred_dc_left_w32_ibp):
        AARCH64_VALID_JUMP_TARGET
        ldrel           d5,  x3,  ibp_weights2x, 8  // w_x[8] = 2 * ibp_weights
        movi            v6.8h,   #128
        sub             x2,  x2,  #4
        mov             x5,  #-4
        umlal           v6.8h,   v0.8b,   v5.8b     // dc * w_x[8] + 128 (rounding)
        neg             v5.8b,   v5.8b              // 256 - w_x[8]
1:
        ld4r            {v1.8b, v2.8b, v3.8b, v4.8b},  [x2], x5
        mov             v19.16b, v6.16b
        mov             v18.16b, v6.16b
        mov             v17.16b, v6.16b
        mov             v16.16b, v6.16b
        umlal           v19.8h,  v4.8b,   v5.8b     // dst[24..31] = left[3] * (256 - w_x[8]) + dc * w_x[8] + 128
        umlal           v18.8h,  v3.8b,   v5.8b     // dst[16..23] = left[2] * (256 - w_x[8]) + dc * w_x[8] + 128
        umlal           v17.8h,  v2.8b,   v5.8b     // dst[8..15]  = left[1] * (256 - w_x[8]) + dc * w_x[8] + 128
        umlal           v16.8h,  v1.8b,   v5.8b     // dst[0..7]   = left[0] * (256 - w_x[8]) + dc * w_x[8] + 128
        subs            w4,  w4,  #4
        uzp2            v4.16b,  v19.16b, v0.16b    // dst[24..31] >> 8, dc (8x)
        uzp2            v3.16b,  v18.16b, v0.16b    // dst[16..23] >> 8, dc (8x)
        uzp2            v2.16b,  v17.16b, v0.16b    // dst[8..15]  >> 8, dc (8x)
        uzp2            v1.16b,  v16.16b, v0.16b    // dst[0..7]   >> 8, dc (8x)
        stp             q4,  q0,  [x0]
        add             x0,  x0,  x1
        stp             q3,  q0,  [x6]
        add             x6,  x6,  x1
        stp             q2,  q0,  [x0]
        add             x0,  x0,  x1
        stp             q1,  q0,  [x6]
        add             x6,  x6,  x1
        b.gt            1b
        ret

L(ipred_dc_left_h64):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x8]
        uaddlv          h0,      v0.16b
        uaddlv          h1,      v1.16b
        uaddlv          h2,      v2.16b
        uaddlv          h3,      v3.16b
        add             v0.4h,   v0.4h,   v1.4h
        add             v2.4h,   v2.4h,   v3.4h
        add             v0.4h,   v0.4h,   v2.4h
        rshrn           v0.8b,   v0.8h,   #6
        dup             v0.16b,  v0.b[0]
        br              x3
L(ipred_dc_left_w64):
        AARCH64_VALID_JUMP_TARGET
        mov             v1.16b,  v0.16b
        mov             v2.16b,  v0.16b
        mov             v3.16b,  v0.16b
1:
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x0], x1
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x6], x1
        subs            w4,  w4,  #4
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x0], x1
        st1             {v0.16b, v1.16b, v2.16b, v3.16b}, [x6], x1
        b.gt            1b
        ret
L(ipred_dc_left_w64_ibp):
        AARCH64_VALID_JUMP_TARGET
        ldrel           q5,  x3,  ibp_weights2x, 16     // w_x[16] = 2 * ibp_weights
        sub             x2,  x2,  #2
        mov             x5,  #-2
        movi            v6.8h,   #128
        movi            v7.8h,   #128
        umlal           v6.8h,   v0.8b,   v5.8b     // dc * w_x[0..7]  + 128 (rounding)
        umlal2          v7.8h,   v0.16b,  v5.16b    // dc * w_x[8..15] + 128 (rounding)
        neg             v5.16b,  v5.16b             // 256 - w_x[16]
1:
        ld2r            {v1.16b, v2.16b}, [x2], x5
        mov             v23.16b, v7.16b
        mov             v22.16b, v6.16b
        mov             v21.16b, v7.16b
        mov             v20.16b, v6.16b
        umlal2          v23.8h,  v2.16b,  v5.16b    // dst[24..31] = left[1][8..15] * (256 - w_x[8..15]) + dc * w_x[8..15] + 128
        umlal           v22.8h,  v2.8b,   v5.8b     // dst[16..23] = left[1][0..7]  * (256 - w_x[0..7])  + dc * w_x[0..7]  + 128
        umlal2          v21.8h,  v1.16b,  v5.16b    // dst[8..15]  = left[0][8..15] * (256 - w_x[8..15]) + dc * w_x[8..15] + 128
        umlal           v20.8h,  v1.8b,   v5.8b     // dst[0..7]   = left[0][0..7]  * (256 - w_x[0..7])  + dc * w_x[0..7]  + 128
        subs            w4,  w4,  #2
        uzp2            v2.16b,  v22.16b, v23.16b   // dst[16..31] >> 8
        uzp2            v1.16b,  v20.16b, v21.16b   // dst[0..15]  >> 8
        stp             q2,  q0,  [x0]
        stp             q0,  q0,  [x0,  #32]
        add             x0,  x0,  x1
        stp             q1,  q0,  [x6]
        stp             q0,  q0,  [x6,  #32]
        add             x6,  x6,  x1
        b.gt            1b
        ret
endfunc

jumptable ipred_dc_left_tbl
        .word L(ipred_dc_left_w64) - ipred_dc_left_tbl
        .word L(ipred_dc_left_w32) - ipred_dc_left_tbl
        .word L(ipred_dc_left_w16) - ipred_dc_left_tbl
        .word L(ipred_dc_left_w8)  - ipred_dc_left_tbl
        .word L(ipred_dc_left_w4)  - ipred_dc_left_tbl
        .word 0, 0, 0
        .word L(ipred_dc_left_w64_ibp) - ipred_dc_left_tbl
        .word L(ipred_dc_left_w32_ibp) - ipred_dc_left_tbl
        .word L(ipred_dc_left_w16_ibp) - ipred_dc_left_tbl
        .word L(ipred_dc_left_w8_ibp)  - ipred_dc_left_tbl
        .word L(ipred_dc_left_w4_ibp)  - ipred_dc_left_tbl
        .word L(ipred_dc_left_h64) - ipred_dc_left_tbl
        .word L(ipred_dc_left_h32) - ipred_dc_left_tbl
        .word L(ipred_dc_left_h16) - ipred_dc_left_tbl
        .word L(ipred_dc_left_h8)  - ipred_dc_left_tbl
        .word L(ipred_dc_left_h4)  - ipred_dc_left_tbl
endjumptable

// Q15 DC reciprocals for w, h in {4, 8, 16, 32, 64}, indexed by (w | h) >> 2.
// Let n = w + h, k = floor(log2(n)) and i = (w | h) >> 2. Then:
//   recip[i] = round(2^(k + 9) / n) * 2^(6 - k)
//
// This way, DC can be calculated as:
//   DC = (sum * recip[i] + (1 << 14)) >> 15
// where sum is the sum of the top w and left h reference samples.
//
// E.g. for 4x8, recip[3] = round(4096/12) * 8 = 341 * 8 = 2728.
//
// Zero entries are unused: no supported (w, h) pair produces those indices.
const ipred_dc_recip
        .short    0, 4096, 2048, 2728, 1024, 1640, 1364, 0
        .short  512,  910,  820,    0,  682,    0,    0, 0
        .short  256,  482,  455,    0,  410,    0,    0, 0
        .short  341
endconst

// void ipred_dc_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                         const pixel *const topleft,
//                         const int width, const int height, const int a,
//                         const int max_width, const int max_height);
function ipred_dc_8bpc_neon, export=1
        // x0 = dst, x1 = stride, x2 = topleft, w3 = width, w4 = height,
        // w5 = flags (including BIT_IBP); incoming w6/w7 are unused.
        orr             w8,  w3,  w4               // width | height
        clz             w11, w3                    // leading zeros in width
        lsr             w8,  w8,  #2               // reciprocal table index
        movrel          x9,  ipred_dc_recip        // reciprocal table base
        clz             w6,  w4                    // leading zeros in height
        ldrh            w9,  [x9, x8, lsl #1]      // Q15 DC divisor reciprocal
        movrel          x13, ipred_dc_tbl          // jump table base
        sub             w6,  w6,  #25              // height entry index (0..4)
        sub             w11, w11, #20              // width entry index (5..9)
        dup             v16.4h,  w9                // Q15 reciprocal for all widths
        ldrsw           x12, [x13, x6,  lsl #2]    // height handler offset
        ldrsw           x11, [x13, x11, lsl #2]    // width handler offset
        lsl             x7,  x1,  #1               // 2 * stride
        add             x12, x13, x12              // height handler address
        add             x11, x13, x11              // width handler address
        br              x12                        // sum left edge first

        // Height handlers reduce the left edge into h0. x2 points to the
        // top-left sample; left samples precede it. x11 selects the width
        // handler, which consumes this sum after the indirect branch.
L(ipred_dc_h4):
        // 4 left samples.
        AARCH64_VALID_JUMP_TARGET
        ldr             s0,  [x2, #-4]
        uaddlv          h0,      v0.8b
        br              x11

L(ipred_dc_h8):
        // 8 left samples.
        AARCH64_VALID_JUMP_TARGET
        ldr             d0,  [x2, #-8]
        uaddlv          h0,      v0.8b
        br              x11

L(ipred_dc_h16):
        // 16 left samples.
        AARCH64_VALID_JUMP_TARGET
        ldr             q0,  [x2, #-16]
        uaddlv          h0,      v0.16b
        br              x11

L(ipred_dc_h32):
        // 32 left samples.
        AARCH64_VALID_JUMP_TARGET
        ldr             q0,  [x2, #-32]
        ldr             q1,  [x2, #-16]
        uaddlv          h0,      v0.16b
        uaddlv          h1,      v1.16b
        add             v0.4h,   v0.4h,   v1.4h
        br              x11

L(ipred_dc_h64):
        // 64 left samples.
        AARCH64_VALID_JUMP_TARGET
        ldr             q0,  [x2, #-64]
        ldr             q1,  [x2, #-48]
        ldr             q2,  [x2, #-32]
        ldr             q3,  [x2, #-16]
        uaddlv          h0,      v0.16b
        uaddlv          h1,      v1.16b
        uaddlv          h2,      v2.16b
        uaddlv          h3,      v3.16b
        add             v0.4h,   v0.4h,   v1.4h
        add             v2.4h,   v2.4h,   v3.4h
        add             v0.4h,   v0.4h,   v2.4h
        br              x11

        // Width handlers add the top edge (starting at x2+1) to h0, then
        // use SQRDMULH with the Q15 reciprocal in v16 to compute
        // DC = (sum * reciprocal + 16384) >> 15.
        // BIT_IBP selects partial filling followed by boundary interpolation.
        // Otherwise fill four rows per iteration: w4 counts remaining rows,
        // x7 = 2*stride, and widths >= 8 use x0/x6 as alternating row streams.
        //
        // This division matches dc_gen() in the C implementation.
        // The sum is at most 128*255 = 32640, so signed 16-bit math is safe.
L(ipred_dc_w4):
        // 4 top samples; replicate DC in v0 for row stores.
        AARCH64_VALID_JUMP_TARGET
        ldur            s1,  [x2, #1]
        uaddlv          h1,      v1.8b
        add             v0.4h,   v0.4h,   v1.4h

        sqrdmulh        v0.4h,   v0.4h,   v16.4h
        dup             v0.8b,   v0.b[0]           // DC for row stores and IBP
        tbnz            w5,  #BIT_IBP, L(ipred_dc_ibp_fill_w4)
        add             x8,  x1,  x7               // 3 * stride
1:
        subs            w4,  w4,  #4
        str             s0,  [x0]
        str             s0,  [x0, x1]
        str             s0,  [x0, x7]
        str             s0,  [x0, x8]
        add             x0,  x0,  x1, lsl #2
        b.gt            1b
        ret

L(ipred_dc_w8):
        // 8 top samples; replicate DC in SIMD registers for row stores.
        AARCH64_VALID_JUMP_TARGET
        ldur            d1,  [x2, #1]
        uaddlv          h1,      v1.8b
        add             v0.4h,   v0.4h,   v1.4h

        sqrdmulh        v0.4h,   v0.4h,   v16.4h
        dup             v0.8b,   v0.b[0]           // DC for filling and IBP
        tbnz            w5,  #BIT_IBP, L(ipred_dc_ibp_fill_w8)

        add             x6,  x0,  x1
        lsl             x8,  x7,  #1               // 4 * stride
1:
        str             d0,  [x0, x7]
        str             d0,  [x6, x7]
        subs            w4,  w4,  #4
        st1             {v0.8b},  [x0], x8
        st1             {v0.8b},  [x6], x8
        b.gt            1b
        ret

L(ipred_dc_w16):
        // 16 top samples; replicate DC in SIMD registers for row stores.
        AARCH64_VALID_JUMP_TARGET
        ldur            q1,  [x2, #1]
        uaddlv          h1,      v1.16b
        add             v0.4h,   v0.4h,   v1.4h

        sqrdmulh        v0.4h,   v0.4h,   v16.4h
        dup             v0.16b,  v0.b[0]           // DC for filling and IBP
        tbnz            w5,  #BIT_IBP, L(ipred_dc_ibp_fill_w16)

        add             x6,  x0,  x1
        lsl             x8,  x7,  #1               // 4 * stride
1:
        str             q0,  [x0, x7]
        str             q0,  [x6, x7]
        subs            w4,  w4,  #4
        st1             {v0.16b}, [x0], x8
        st1             {v0.16b}, [x6], x8
        b.gt            1b
        ret

L(ipred_dc_w32):
        // 32 top samples; replicate DC in SIMD registers for row stores.
        AARCH64_VALID_JUMP_TARGET
        ldur            q1,  [x2, #1]
        ldur            q2,  [x2, #17]
        uaddlv          h1,      v1.16b
        uaddlv          h2,      v2.16b
        add             v0.4h,   v0.4h,   v1.4h
        add             v0.4h,   v0.4h,   v2.4h

        sqrdmulh        v0.4h,   v0.4h,   v16.4h
        dup             v1.16b,  v0.b[0]           // second half of each row
        dup             v0.16b,  v0.b[0]           // DC for filling and IBP
        tbnz            w5,  #BIT_IBP, L(ipred_dc_ibp_fill_w32)
        add             x6,  x0,  x1
1:
        st1             {v0.16b, v1.16b}, [x0], x7
        st1             {v0.16b, v1.16b}, [x6], x7
        subs            w4,  w4,  #4
        st1             {v0.16b, v1.16b}, [x0], x7
        st1             {v0.16b, v1.16b}, [x6], x7
        b.gt            1b
        ret

L(ipred_dc_w64):
        // 64 top samples; replicate DC in SIMD registers for row stores.
        AARCH64_VALID_JUMP_TARGET
        ldur            q1,  [x2, #1]
        ldur            q2,  [x2, #17]
        ldur            q3,  [x2, #33]
        ldur            q4,  [x2, #49]
        uaddlv          h1,      v1.16b
        uaddlv          h2,      v2.16b
        uaddlv          h3,      v3.16b
        uaddlv          h4,      v4.16b
        add             v1.4h,   v1.4h,   v2.4h
        add             v3.4h,   v3.4h,   v4.4h
        add             v0.4h,   v0.4h,   v1.4h
        add             v0.4h,   v0.4h,   v3.4h

        sqrdmulh        v0.4h,   v0.4h,   v16.4h
        dup             v0.16b,  v0.b[0]           // DC for filling and IBP
        tbnz            w5,  #BIT_IBP, L(ipred_dc_ibp_fill_w64)
        add             x6,  x0,  x1
1:
        stp             q0,  q0,  [x0]
        stp             q0,  q0,  [x0, #32]
        add             x0,  x0,  x7
        subs            w4,  w4,  #4
        stp             q0,  q0,  [x6]
        stp             q0,  q0,  [x6, #32]
        add             x6,  x6,  x7
        stp             q0,  q0,  [x0]
        stp             q0,  q0,  [x0, #32]
        add             x0,  x0,  x7
        stp             q0,  q0,  [x6]
        stp             q0,  q0,  [x6, #32]
        add             x6,  x6,  x7
        b.gt            1b
        ret

        // Fill the rows below the top quarter with DC. Width = 64
        // skips the left quarter, which the left pass fills separately.
L(ipred_dc_ibp_fill_w4):
        // These fillers write plain DC, not interpolated pixels. The top
        // quarter is left for the top pass; the left pass overwrites its columns.
        // Skip the top quarter: w11 = height/4, w14 = remaining rows,
        // x6 = first row to fill. Handle 3/6 rows directly, otherwise four at a time.
        lsr             w11, w4,  #2
        sub             w14, w4,  w11
        madd            x6,  x1,  x11, x0
        cmp             w14, #6
        b.gt            4f                         // more than six rows: use four-row loop
        b.eq            6f                         // six rows: fully unrolled fill
        str             s0,  [x6]
        str             s0,  [x6, x1]
        str             s0,  [x6, x7]
        b               L(ipred_dc_ibp)            // DC fill complete; interpolate boundaries
6:
        add             x11, x6,  x1
        lsl             x8,  x7,  #1               // 4 * stride
        str             s0,  [x6]
        str             s0,  [x11]
        str             s0,  [x6,  x7]
        str             s0,  [x11, x7]
        str             s0,  [x6,  x8]
        str             s0,  [x11, x8]
        b               L(ipred_dc_ibp)            // DC fill complete; interpolate boundaries
4:
        add             x8,  x1,  x7               // 3 * stride
1:
        str             s0,  [x6]
        str             s0,  [x6, x1]
        subs            w14, w14, #4
        str             s0,  [x6, x7]
        str             s0,  [x6, x8]
        add             x6,  x6,  x1, lsl #2
        b.gt            1b                         // more rows to fill
        b               L(ipred_dc_ibp)            // DC fill complete; interpolate boundaries

L(ipred_dc_ibp_fill_w8):
        // Skip the top quarter: w11 = height/4, w14 = remaining rows,
        // x6 = first row to fill. Handle 3/6 rows directly, otherwise four at a time.
        lsr             w11, w4,  #2
        sub             w14, w4,  w11
        madd            x6,  x1,  x11, x0
        cmp             w14, #6
        b.gt            4f                         // more than six rows: use four-row loop
        b.eq            6f                         // six rows: fully unrolled fill
        str             d0,  [x6]
        str             d0,  [x6, x1]
        str             d0,  [x6, x7]
        b               L(ipred_dc_ibp)            // DC fill complete; interpolate boundaries
6:
        add             x11, x6,  x1
        lsl             x8,  x7,  #1               // 4 * stride
        str             d0,  [x6]
        str             d0,  [x11]
        str             d0,  [x6,  x7]
        str             d0,  [x11, x7]
        str             d0,  [x6,  x8]
        str             d0,  [x11, x8]
        b               L(ipred_dc_ibp)            // DC fill complete; interpolate boundaries
4:
        add             x11, x6,  x1
        lsl             x8,  x7,  #1               // 4 * stride
1:
        str             d0,  [x6,  x7]
        str             d0,  [x11, x7]
        subs            w14, w14, #4
        st1             {v0.8b},  [x6],  x8
        st1             {v0.8b},  [x11], x8
        b.gt            1b                         // more rows to fill
        b               L(ipred_dc_ibp)            // DC fill complete; interpolate boundaries

L(ipred_dc_ibp_fill_w16):
        // Skip the top quarter: w11 = height/4, w14 = remaining rows,
        // x6 = first row to fill. Handle 3/6 rows directly, otherwise four at a time.
        lsr             w11, w4,  #2
        sub             w14, w4,  w11
        madd            x6,  x1,  x11, x0
        cmp             w14, #6
        b.gt            4f                         // more than six rows: use four-row loop
        b.eq            6f                         // six rows: fully unrolled fill
        str             q0,  [x6]
        str             q0,  [x6, x1]
        str             q0,  [x6, x7]
        b               L(ipred_dc_ibp)            // DC fill complete; interpolate boundaries
6:
        add             x11, x6,  x1
        lsl             x8,  x7,  #1               // 4 * stride
        str             q0,  [x6]
        str             q0,  [x11]
        str             q0,  [x6,  x7]
        str             q0,  [x11, x7]
        str             q0,  [x6,  x8]
        str             q0,  [x11, x8]
        b               L(ipred_dc_ibp)            // DC fill complete; interpolate boundaries
4:
        add             x11, x6,  x1
        lsl             x8,  x7,  #1               // 4 * stride
1:
        str             q0,  [x6,  x7]
        str             q0,  [x11, x7]
        subs            w14, w14, #4
        st1             {v0.16b}, [x6],  x8
        st1             {v0.16b}, [x11], x8
        b.gt            1b                         // more rows to fill
        b               L(ipred_dc_ibp)            // DC fill complete; interpolate boundaries

L(ipred_dc_ibp_fill_w32):
        // Fill below the top quarter: handle 3/6 rows directly, otherwise
        // four at a time. w14 counts rows; x6/x11 are alternating rows.
        lsr             w11, w4,  #2
        sub             w14, w4,  w11
        madd            x6,  x1,  x11, x0
        cmp             w14, #6
        b.gt            4f                         // more than six rows: use four-row loop
        b.eq            6f                         // six rows: fully unrolled fill
        add             x11, x6,  x1
        add             x8,  x6,  x7
        stp             q0,  q1,  [x6]
        stp             q0,  q1,  [x11]
        stp             q0,  q1,  [x8]
        b               L(ipred_dc_ibp)
6:
        add             x11, x6,  x1
        st1             {v0.16b, v1.16b}, [x6],  x7
        st1             {v0.16b, v1.16b}, [x11], x7
        st1             {v0.16b, v1.16b}, [x6],  x7
        st1             {v0.16b, v1.16b}, [x11], x7
        stp             q0,  q1,  [x6]
        stp             q0,  q1,  [x11]
        b               L(ipred_dc_ibp)
4:
        add             x11, x6,  x1
1:
        st1             {v0.16b, v1.16b}, [x6],  x7
        st1             {v0.16b, v1.16b}, [x11], x7
        subs            w14, w14, #4
        st1             {v0.16b, v1.16b}, [x6],  x7
        st1             {v0.16b, v1.16b}, [x11], x7
        b.gt            1b                         // more rows to fill
        b               L(ipred_dc_ibp)            // DC fill complete; interpolate boundaries

L(ipred_dc_ibp_fill_w64):
        // Fill columns 16..63 using two independent row pointers (x6/x11).
        // Three rows are special-cased; all other fill heights are even.
        lsr             w8,  w4,  #2               // top rows = height / 4
        add             x6,  x0,  #16
        sub             w14, w4,  w4, lsr #2       // fill rows = height - height / 4
        madd            x6,  x1,  x8,  x6          // first fill row, column 16
        cmp             w14, #3
        add             x11, x6,  x1
        mov             v1.16b,  v0.16b
        mov             v2.16b,  v0.16b
        b.eq            2f                         // three rows: fully unrolled fill
1:
        subs            w14, w14, #2
        st1             {v0.16b, v1.16b, v2.16b}, [x6],  x7
        st1             {v0.16b, v1.16b, v2.16b}, [x11], x7
        b.gt            1b                         // more rows to fill
        b               L(ipred_dc_ibp)            // DC fill complete; interpolate boundaries
2:
        st1             {v0.16b, v1.16b, v2.16b}, [x6],  x7
        st1             {v0.16b, v1.16b, v2.16b}, [x11], x7
        st1             {v0.16b, v1.16b, v2.16b}, [x6],  x7

L(ipred_dc_ibp):
        // Overlay the top and left IBP quarters with the rounded blend
        // (edge * (256 - weight) + dc * weight + 128) >> 8.
        // Top spans up to 24 pixels use the equivalent numerator
        // (top << 8) + 128 + (dc - top) * weight, caching the row invariants.
        // Full 32/64-pixel spans compute dc * weight + 128 per row instead.
        // The top pass starts at column zero except for 32x64, where it starts at 8.
        // For narrower blocks with width < height, the left pass overwrites
        // the overlapping columns after the full-width top stores.
        lsr             w14, w4,  #2               // number of rows
        add             x15, x2,  #1               // first top sample
        mov             x6,  x0                    // row cursor; preserve x0 for the left pass
        movrel          x7,  ibp_weights2x
        add             x7,  x7,  x14

        cmp             w3,  #32
        b.gt            L(ipred_dc_ibp_top_64)     // 64 top pixels to blend
        b.eq            L(ipred_dc_ibp_top_32)     // 32-wide block; check height there
        cmp             w3,  #8
        b.gt            L(ipred_dc_ibp_top_16)     // 16 top pixels to blend
        b.eq            L(ipred_dc_ibp_top_8)      // otherwise fall through to width 4

L(ipred_dc_ibp_top_4):
        // Cache dc-edge in v4 and (edge << 8) + 128 in v2; only four lanes are used.
        // x7 advances through row weights; x6 advances by stride, w14 counts rows.
        ldr             s3,  [x15]                 // v3.b[0..3] = four top samples
        movi            v17.8b,  #128              // 128 in each byte for ZIP rounding bias
        usubl           v4.8h,   v0.8b,   v3.8b    // dc - top, widened to 16 bits
        zip1            v2.8b,   v17.8b,  v3.8b    // (top << 8) + 128
2:
        ldr             b1,  [x7], #1              // v1.h[0] = zero-extended row weight
        subs            w14, w14, #1
        mul             v3.4h,   v4.4h,   v1.h[0]  // (dc - top) * row weight
        addhn           v3.8b,   v3.8h,   v2.8h    // add top and rounding, take high byte
        str             s3,  [x6]
        add             x6,  x6,  x1
        b.gt            2b                         // more top-quarter rows
        b               L(ipred_dc_ibp_left)       // top rows complete; interpolate left columns

L(ipred_dc_ibp_top_8):
        // v4 = dc-edge; v2 = (edge << 8)+128, cached across rows.
        // x7 advances through row weights; x6 advances by stride, w14 counts rows.
        ldr             d3,  [x15]                 // v3.b[0..7] = eight top samples
        movi            v17.16b, #128              // 128 in each byte for ZIP rounding bias
        usubl           v4.8h,   v0.8b,   v3.8b    // dc - top, widened to 16 bits
        zip1            v2.16b,  v17.16b, v3.16b   // (top << 8) + 128
2:
        ldr             b1,  [x7], #1              // v1.h[0] = zero-extended row weight
        subs            w14, w14, #1
        mul             v3.8h,   v4.8h,   v1.h[0]  // (dc - top) * row weight
        addhn           v3.8b,   v3.8h,   v2.8h
        st1             {v3.8b}, [x6], x1
        b.gt            2b                         // more top-quarter rows
        b               L(ipred_dc_ibp_left)       // top rows complete; interpolate left columns

L(ipred_dc_ibp_top_16):
        // v6/v5 = dc-edge; v2/v16 = (edge << 8)+128, cached across rows.
        // x7 advances through row weights; x6 advances by stride, w14 counts rows.
        ldr             q3,  [x15]                 // v3 = top samples 0..15
        movi            v17.16b, #128              // 128 in each byte for ZIP rounding bias
        // Precompute dc - top and top * 256 + 128 for both halves.
        usubl           v6.8h,   v0.8b,   v3.8b
        usubl2          v5.8h,   v0.16b,  v3.16b
        zip1            v2.16b,  v17.16b, v3.16b
        zip2            v16.16b, v17.16b, v3.16b
2:
        ldr             b1,  [x7], #1              // v1.h[0] = zero-extended row weight
        subs            w14, w14, #1
        mul             v3.8h,   v6.8h,   v1.h[0]  // (dc - top) * row weight
        mul             v4.8h,   v5.8h,   v1.h[0]
        addhn           v3.8b,   v3.8h,   v2.8h    // (top*256 + difference*weight + 128) >> 8
        addhn           v4.8b,   v4.8h,   v16.8h
        st1             {v3.8b, v4.8b}, [x6], x1
        b.gt            2b                         // more top-quarter rows
        b               L(ipred_dc_ibp_left)       // top rows complete; interpolate left columns

L(ipred_dc_ibp_top_24):
        // Skip the left eight columns of a 32x64 block. Cache dc-top
        // in v2-v4 and (top << 8) + 128 in v23-v25.
        ldr             d19, [x15, #8]             // top samples 8..15
        ldr             q20, [x15, #16]            // top samples 16..31
        movi            v31.16b, #128
        add             x6,  x6,  #8               // first destination column is 8
        usubl           v2.8h,   v0.8b,   v19.8b
        usubl           v3.8h,   v0.8b,   v20.8b
        usubl2          v4.8h,   v0.16b,  v20.16b
        zip1            v23.16b, v31.16b, v19.16b
        zip1            v24.16b, v31.16b, v20.16b
        zip2            v25.16b, v31.16b, v20.16b
1:
        ldr             b1,  [x7], #1              // v1.h[0] = zero-extended row weight
        subs            w14, w14, #1
        mul             v19.8h,  v2.8h,   v1.h[0]
        mul             v20.8h,  v3.8h,   v1.h[0]
        mul             v21.8h,  v4.8h,   v1.h[0]
        addhn           v19.8b,  v23.8h,  v19.8h
        addhn           v20.8b,  v24.8h,  v20.8h
        addhn           v21.8b,  v25.8h,  v21.8h
        str             d19, [x6]
        stp             d20, d21, [x6, #8]
        add             x6,  x6,  x1
        b.gt            1b                         // more top-quarter rows
        b               L(ipred_dc_ibp_left)       // top rows complete; interpolate left columns

L(ipred_dc_ibp_top_32):
        // Cache 32 top samples; compute dc*weight+128 scalarly in w9.
        // v1 = 256-weight, v2 = dc * weight + 128; independent narrowing pairs
        // assemble the output vectors for one post-indexed row store.
        // This way less setup is needed and less live registers than the smaller cases.
        cmp             w3,  w4
        b.lt            L(ipred_dc_ibp_top_24)     // 32x64: blend the rightmost 24 pixels
        ldp             q3,  q4,  [x15]            // v3 = top[0..15], v4 = top[16..31]
        umov            w5,  v0.b[0]               // scalar DC for row interpolation
        mov             w10, #128                  // rounding bias
1:
        ldrb            w9,  [x7], #1              // w9 = current row weight; advance x7
        subs            w14, w14, #1
        neg             w8,  w9                    // low byte = 256 - row weight
        madd            w9,  w5,  w9,  w10         // w9 = dc * row weight + 128
        dup             v1.16b,  w8                // inverse row weight in each byte
        umull           v5.8h,   v3.8b,   v1.8b
        umull2          v6.8h,   v3.16b,  v1.16b
        dup             v2.8h,   w9                // dc * row weight + 128 in each halfword
        umull           v7.8h,   v4.8b,   v1.8b
        addhn           v19.8b,  v2.8h,   v5.8h
        umull2          v16.8h,  v4.16b,  v1.16b
        addhn2          v19.16b, v2.8h,   v6.8h
        addhn           v20.8b,  v2.8h,   v7.8h
        addhn2          v20.16b, v2.8h,   v16.8h
        st1             {v19.16b, v20.16b}, [x6], x1
        b.gt            1b                         // more top-quarter rows
        b               L(ipred_dc_ibp_left)       // top rows complete; interpolate left columns

L(ipred_dc_ibp_top_64):
        // Cache 64 top samples; compute dc*weight+128 scalarly in w9.
        // v1 = 256-weight, v2 = dc * weight + 128; independent narrowing pairs
        // assemble the output vectors for one post-indexed row store.
        ldp             q3,  q4,  [x15]            // v3 = top[0..15], v4 = top[16..31]
        ldp             q5,  q6,  [x15, #32]       // v5 = top[32..47], v6 = top[48..63]
        umov            w5,  v0.b[0]               // scalar DC for row interpolation
        mov             w10, #128                  // rounding bias
1:
        ldrb            w9,  [x7], #1              // w9 = current row weight; advance x7
        subs            w14, w14, #1
        neg             w8,  w9                    // low byte = 256 - row weight
        madd            w9,  w5,  w9,  w10         // w9 = dc * row weight + 128
        dup             v1.16b,  w8                // inverse row weight in each byte
        dup             v2.8h,   w9                // dc * row weight + 128 in each halfword
        umull           v7.8h,   v3.8b,   v1.8b
        umull2          v16.8h,  v3.16b,  v1.16b
        addhn           v19.8b,  v2.8h,   v7.8h
        umull           v7.8h,   v4.8b,   v1.8b
        addhn2          v19.16b, v2.8h,   v16.8h
        umull2          v16.8h,  v4.16b,  v1.16b
        addhn           v20.8b,  v2.8h,   v7.8h
        umull           v7.8h,   v5.8b,   v1.8b
        addhn2          v20.16b, v2.8h,   v16.8h
        umull2          v16.8h,  v5.16b,  v1.16b
        addhn           v21.8b,  v2.8h,   v7.8h
        umull           v7.8h,   v6.8b,   v1.8b
        addhn2          v21.16b, v2.8h,   v16.8h
        umull2          v16.8h,  v6.16b,  v1.16b
        addhn           v22.8b,  v2.8h,   v7.8h
        addhn2          v22.16b, v2.8h,   v16.8h
        st1             {v19.16b, v20.16b, v21.16b, v22.16b}, [x6], x1
        b.gt            1b                         // more top-quarter rows

L(ipred_dc_ibp_left):
        // Left quarter. Rows already handled by the top quarter are skipped
        // when width >= height.
        lsr             w14, w4,  #2
        lsr             w15, w3,  #2
        cmp             w3,  w4
        csel            w6,  w14, wzr, ge          // y_start
        sub             w14, w4,  w6               // number of rows
        movrel          x7,  ibp_weights2x
        madd            x0,  x1,  x6,  x0
        sub             x3,  x2,  x6
        add             x7,  x7,  x15

        // Select the left-quarter width, largest first.
        // x7 addresses column weights; w14 counts rows still to blend.
        cmp             w15, #8
        b.gt            L(ipred_dc_ibp_left_16)    // 16 is the only width greater than 8
        b.eq            L(ipred_dc_ibp_left_8)     // 8 left columns
        cmp             w15, #2
        b.gt            L(ipred_dc_ibp_left_4)     // 4 is the only remaining width greater than 2
        b.eq            L(ipred_dc_ibp_left_2)     // two columns; otherwise fall through to one

L(ipred_dc_ibp_left_1):
        // One column: scalar interpolation with fixed weight w8 and DC w5.
        // x3 walks backward through left samples; x0 walks down destination rows.
        // Handle three rows directly; otherwise process two rows per iteration.
        umov            w5,  v0.b[0]               // dc
        cmp             w14, #3
        ldrb            w8,  [x7]                  // fixed weight for the single left column
        mov             w10, #128
        b.eq            2f                         // three rows: fully unrolled interpolation
1:
        ldurb           w9,  [x3, #-1]             // left sample for the first row
        ldrb            w12, [x3, #-2]!            // left sample for the second row
        sub             w11, w5,  w9               // dc - left
        sub             w13, w5,  w12
        madd            w11, w11, w8,  w10         // (dc - left) * weight + 128
        madd            w13, w13, w8,  w10
        subs            w14, w14, #2
        // Only the low byte is stored, so logical shift also handles
        // negative differences correctly modulo 256.
        add             w9,  w9,  w11, lsr #8      // left + rounded weighted difference
        add             w12, w12, w13, lsr #8
        strb            w9,  [x0]
        strb            w12, [x0, x1]
        add             x0,  x0,  x1, lsl #1
        b.gt            1b                         // more rows in the left quarter
        ret
2:
        ldurb           w9,  [x3, #-1]             // left sample for the first row
        ldurb           w12, [x3, #-2]             // left sample for the second row
        ldurb           w15, [x3, #-3]             // left sample for the third row
        sub             w11, w5,  w9
        sub             w13, w5,  w12
        sub             w6,  w5,  w15
        madd            w11, w11, w8,  w10
        madd            w13, w13, w8,  w10
        madd            w6,  w6,  w8,  w10
        lsl             x7,  x1,  #1
        add             w9,  w9,  w11, lsr #8
        add             w12, w12, w13, lsr #8
        add             w15, w15, w6,  lsr #8
        strb            w9,  [x0]
        strb            w12, [x0, x1]
        strb            w15, [x0, x7]
        ret

L(ipred_dc_ibp_left_2):
        // The vector left paths use (left*(256-weight) + dc*weight + 128) >> 8.
        // Unlike the top pass, weights vary by column, not by row.
        // In the 2/4/8-column paths, v2 = dc * weight + 128 and v3 = weight - 256.
        // Active weight bytes have bit 7 set: SXTL treats it as -128, not +128.
        // Load adjacent left samples together; the highest address is the first row.
        ldr             h1,  [x7]                  // column weights
        movi            v2.8h,   #128
        cmp             w14, #3
        sxtl            v3.8h,   v1.8b             // (weight & 127) - 128 = weight - 256
        umlal           v2.8h,   v0.8b,   v1.8b    // dc * column weight + 128
        b.eq            2f                         // three rows; otherwise an even row count
1:
        ldr             h4,  [x3, #-2]!            // two samples, in reverse row order
        subs            w14, w14, #2
        uxtl            v4.8h,   v4.8b
        mul             v5.8h,   v3.8h,   v4.h[1]  // (left * (weight - 256))
        mul             v6.8h,   v3.8h,   v4.h[0]
        subhn           v5.8b,   v2.8h,   v5.8h    // (dc * weight + 128) - (left * (weight - 256)) = left * (256 - weight) + dc * weight + 128
        subhn           v6.8b,   v2.8h,   v6.8h
        str             h5,  [x0]
        str             h6,  [x0, x1]
        add             x0,  x0,  x1, lsl #1
        b.gt            1b                         // more rows in the left quarter
        ret
2:
        ldur            s4,  [x3, #-3]             // three samples plus the unused byte at x3
        lsl             x8,  x1,  #1
        uxtl            v4.8h,   v4.8b
        mul             v5.8h,   v3.8h,   v4.h[2]
        mul             v6.8h,   v3.8h,   v4.h[1]
        mul             v7.8h,   v3.8h,   v4.h[0]
        subhn           v5.8b,   v2.8h,   v5.8h
        subhn           v6.8b,   v2.8h,   v6.8h
        subhn           v7.8b,   v2.8h,   v7.8h
        str             h5,  [x0]
        str             h6,  [x0, x1]
        str             h7,  [x0, x8]
        ret

L(ipred_dc_ibp_left_4):
        // Blend 4 columns per row, two rows at a time or three directly.
        ldr             s1,  [x7]                  // column weights
        movi            v2.8h,   #128
        cmp             w14, #3
        sxtl            v3.8h,   v1.8b
        umlal           v2.8h,   v0.8b,   v1.8b
        b.eq            2f                         // three rows: fully unrolled interpolation
1:
        ldr             h4,  [x3, #-2]!
        subs            w14, w14, #2
        uxtl            v4.8h,   v4.8b
        mul             v5.8h,   v3.8h,   v4.h[1]  // (left * (weight - 256))
        mul             v6.8h,   v3.8h,   v4.h[0]
        subhn           v5.8b,   v2.8h,   v5.8h    // (dc * weight + 128) - (left * (weight - 256)) = left * (256 - weight) + dc * weight + 128
        subhn           v6.8b,   v2.8h,   v6.8h
        str             s5,  [x0]
        str             s6,  [x0, x1]
        add             x0,  x0,  x1, lsl #1
        b.gt            1b                         // more rows in the left quarter
        ret
2:
        ldur            s4,  [x3, #-3]
        lsl             x8,  x1,  #1
        uxtl            v4.8h,   v4.8b
        mul             v5.8h,   v3.8h,   v4.h[2]
        mul             v6.8h,   v3.8h,   v4.h[1]
        mul             v7.8h,   v3.8h,   v4.h[0]
        subhn           v5.8b,   v2.8h,   v5.8h
        subhn           v6.8b,   v2.8h,   v6.8h
        subhn           v7.8b,   v2.8h,   v7.8h
        str             s5,  [x0]
        str             s6,  [x0, x1]
        str             s7,  [x0, x8]
        ret

L(ipred_dc_ibp_left_8):
        // Blend 8 columns per row, two rows at a time or three directly.
        ldr             d1,  [x7]                  // column weights
        movi            v2.8h,   #128
        cmp             w14, #3
        sxtl            v3.8h,   v1.8b
        umlal           v2.8h,   v0.8b,   v1.8b
        b.eq            2f                         // three rows: fully unrolled interpolation
1:
        ldr             h4,  [x3, #-2]!
        subs            w14, w14, #2
        uxtl            v4.8h,   v4.8b
        mul             v5.8h,   v3.8h,   v4.h[1]
        mul             v6.8h,   v3.8h,   v4.h[0]
        subhn           v5.8b,   v2.8h,   v5.8h
        subhn           v6.8b,   v2.8h,   v6.8h
        str             d5,  [x0]
        str             d6,  [x0, x1]
        add             x0,  x0,  x1, lsl #1
        b.gt            1b                         // more rows in the left quarter
        ret
2:
        ldur            s4,  [x3, #-3]
        lsl             x8,  x1,  #1
        uxtl            v4.8h,   v4.8b
        mul             v5.8h,   v3.8h,   v4.h[2]
        mul             v6.8h,   v3.8h,   v4.h[1]
        mul             v7.8h,   v3.8h,   v4.h[0]
        subhn           v5.8b,   v2.8h,   v5.8h
        subhn           v6.8b,   v2.8h,   v6.8h
        subhn           v7.8b,   v2.8h,   v7.8h
        str             d5,  [x0]
        str             d6,  [x0, x1]
        str             d7,  [x0, x8]
        ret

L(ipred_dc_ibp_left_16):
        // Blend 16 columns using two independent eight-pixel halves.
        // Active weights are >= 128, so sign-extending gives weight - 256.
        // v2/v3 = dc * weight + 128; v17/v18 = weight - 256.
        // b4 supplies the row's left sample for both by-lane multiplies.
        ldr             q1,  [x7]                  // weights for all 16 left columns
        movi            v2.8h,   #128
        movi            v3.8h,   #128
        umlal           v2.8h,   v0.8b,   v1.8b    // dc * column weight + 128
        umlal2          v3.8h,   v0.16b,  v1.16b   // same for columns 8..15
        sxtl            v17.8h,  v1.8b             // weight - 256 for columns 0..7
        sxtl2           v18.8h,  v1.16b            // weight - 256 for columns 8..15
1:
        ldr             b4,  [x3, #-1]!            // v4.h[0] = zero-extended left sample
        subs            w14, w14, #1
        mul             v5.8h,   v17.8h,  v4.h[0]
        mul             v6.8h,   v18.8h,  v4.h[0]
        subhn           v5.8b,   v2.8h,   v5.8h
        subhn           v6.8b,   v3.8h,   v6.8h
        st1             {v5.8b, v6.8b},  [x0],  x1
        b.gt            1b                         // more rows in the left quarter
        ret
endfunc

jumptable ipred_dc_tbl
        .word L(ipred_dc_h64) - ipred_dc_tbl
        .word L(ipred_dc_h32) - ipred_dc_tbl
        .word L(ipred_dc_h16) - ipred_dc_tbl
        .word L(ipred_dc_h8)  - ipred_dc_tbl
        .word L(ipred_dc_h4)  - ipred_dc_tbl
        .word L(ipred_dc_w64) - ipred_dc_tbl
        .word L(ipred_dc_w32) - ipred_dc_tbl
        .word L(ipred_dc_w16) - ipred_dc_tbl
        .word L(ipred_dc_w8)  - ipred_dc_tbl
        .word L(ipred_dc_w4)  - ipred_dc_tbl
endjumptable

// void ipred_paeth_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                            const pixel *const topleft,
//                            const int width, const int height, const int a,
//                            const int max_width, const int max_height);
function ipred_paeth_8bpc_neon, export=1
        ld1r            {v4.16b},  [x2]
        add             x8,  x2,  #1
        sub             x2,  x2,  #4
        cmp             w3,  #8
        b.gt            160f
        add             x6,  x0,  x1
        b.eq            80f

40:     // width = 4
        ld1r            {v5.4s},  [x8]
        lsl             x1,  x1,  #1
        usubl           v6.8h,   v5.8b,   v4.8b   // top - topleft
4:
        ldr             s0,  [x2],  #-4
        zip1            v0.8b,   v0.8b,   v0.8b
        zip1            v0.8h,   v0.8h,   v0.8h

        uaddw           v16.8h,  v6.8h,   v0.8b
        uaddw2          v17.8h,  v6.8h,   v0.16b
        sqxtun          v16.8b,  v16.8h           // base
        sqxtun2         v16.16b, v17.8h

        uabd            v20.16b, v5.16b,  v16.16b // tdiff
        uabd            v22.16b, v4.16b,  v16.16b // tldiff
        uabd            v16.16b, v0.16b,  v16.16b // ldiff

        umin            v18.16b, v20.16b, v22.16b // min(tdiff, tldiff)
        cmhs            v20.16b, v22.16b, v20.16b // tldiff >= tdiff
        cmhs            v16.16b, v18.16b, v16.16b // min(tdiff, tldiff) >= ldiff

        bsl             v20.16b, v5.16b,  v4.16b  // tdiff <= tldiff ? top : topleft
        subs            w4,  w4,  #4
        bit             v20.16b, v0.16b,  v16.16b // ldiff <= min ? left : ...

        st1             {v20.s}[3], [x0], x1
        st1             {v20.s}[2], [x6], x1
        st1             {v20.s}[1], [x0], x1
        st1             {v20.s}[0], [x6], x1
        b.gt            4b
        ret

80:     // width = 8
        ld1r            {v5.2d},  [x8]
        mov             x7,  #-4
        usubl           v6.8h,   v5.8b,   v4.8b   // top - topleft
        lsl             x1,  x1,  #1
8:
        ld4r            {v0.8b, v1.8b, v2.8b, v3.8b},  [x2], x7

        uaddw           v16.8h,  v6.8h,   v0.8b
        uaddw           v18.8h,  v6.8h,   v2.8b
        uaddw           v17.8h,  v6.8h,   v1.8b
        uaddw           v19.8h,  v6.8h,   v3.8b
        sqxtun          v16.8b,  v16.8h           // base
        sqxtun          v18.8b,  v18.8h
        sqxtun2         v16.16b, v17.8h
        sqxtun2         v18.16b, v19.8h

        zip1            v0.2d,   v0.2d,   v1.2d
        zip1            v2.2d,   v2.2d,   v3.2d
        uabd            v21.16b, v5.16b,  v18.16b // tdiff
        uabd            v20.16b, v5.16b,  v16.16b
        uabd            v23.16b, v4.16b,  v18.16b // tldiff
        uabd            v22.16b, v4.16b,  v16.16b
        uabd            v17.16b, v2.16b,  v18.16b // ldiff
        uabd            v16.16b, v0.16b,  v16.16b

        umin            v19.16b, v21.16b, v23.16b // min(tdiff, tldiff)
        umin            v18.16b, v20.16b, v22.16b
        subs            w4,  w4,  #4
        cmhs            v21.16b, v23.16b, v21.16b // tldiff >= tdiff
        cmhs            v20.16b, v22.16b, v20.16b
        cmhs            v17.16b, v19.16b, v17.16b // min(tdiff, tldiff) >= ldiff
        cmhs            v16.16b, v18.16b, v16.16b

        bsl             v21.16b, v5.16b,  v4.16b  // tdiff <= tldiff ? top : topleft
        bsl             v20.16b, v5.16b,  v4.16b
        bit             v21.16b, v2.16b,  v17.16b // ldiff <= min ? left : ...
        bit             v20.16b, v0.16b,  v16.16b

        st1             {v21.d}[1], [x0], x1
        st1             {v21.8b},   [x6], x1
        st1             {v20.d}[1], [x0], x1
        st1             {v20.8b},   [x6], x1
        b.gt            8b
        ret

160:    // width >= 16
        ldr             q5,  [x8],  #16
        mov             x7,  #-4
        mov             w9,  w3
1:
        ld4r            {v0.16b, v1.16b, v2.16b, v3.16b},  [x2], x7
        mov             x5,  x0
        add             x10, x0,  x1,  lsl #1
2:
        usubl           v6.8h,   v5.8b,   v4.8b   // top - topleft
        usubl2          v7.8h,   v5.16b,  v4.16b

        uaddw           v30.8h,  v6.8h,   v3.8b
        uaddw           v28.8h,  v6.8h,   v2.8b
        uaddw           v26.8h,  v6.8h,   v1.8b
        uaddw           v24.8h,  v6.8h,   v0.8b
        sqxtun          v19.8b,  v30.8h           // base
        sqxtun          v18.8b,  v28.8h
        uaddw           v31.8h,  v7.8h,   v3.8b
        uaddw           v29.8h,  v7.8h,   v2.8b
        sqxtun          v17.8b,  v26.8h
        sqxtun          v16.8b,  v24.8h
        uaddw           v27.8h,  v7.8h,   v1.8b
        uaddw           v25.8h,  v7.8h,   v0.8b
        sqxtun2         v19.16b, v31.8h
        sqxtun2         v18.16b, v29.8h
        sqxtun2         v17.16b, v27.8h
        sqxtun2         v16.16b, v25.8h

        uabd            v27.16b, v4.16b,  v19.16b // tldiff
        uabd            v23.16b, v5.16b,  v19.16b // tdiff
        uabd            v26.16b, v4.16b,  v18.16b
        uabd            v22.16b, v5.16b,  v18.16b
        uabd            v25.16b, v4.16b,  v17.16b
        uabd            v21.16b, v5.16b,  v17.16b
        uabd            v24.16b, v4.16b,  v16.16b
        uabd            v20.16b, v5.16b,  v16.16b

        umin            v31.16b, v27.16b, v23.16b // min(tdiff, tldiff)
        uabd            v19.16b, v3.16b,  v19.16b // ldiff
        cmhs            v23.16b, v27.16b, v23.16b // tldiff >= tdiff
        umin            v30.16b, v26.16b, v22.16b
        uabd            v18.16b, v2.16b,  v18.16b
        cmhs            v22.16b, v26.16b, v22.16b
        umin            v29.16b, v25.16b, v21.16b
        uabd            v17.16b, v1.16b,  v17.16b
        cmhs            v21.16b, v25.16b, v21.16b
        umin            v28.16b, v24.16b, v20.16b
        uabd            v16.16b, v0.16b,  v16.16b
        cmhs            v20.16b, v24.16b, v20.16b

        cmhs            v19.16b, v31.16b, v19.16b // min(tdiff, tldiff) >= ldiff
        bsl             v23.16b, v5.16b,  v4.16b  // tdiff <= tldiff ? top : topleft
        cmhs            v18.16b, v30.16b, v18.16b
        bsl             v22.16b, v5.16b,  v4.16b
        cmhs            v17.16b, v29.16b, v17.16b
        bsl             v21.16b, v5.16b,  v4.16b
        cmhs            v16.16b, v28.16b, v16.16b
        bsl             v20.16b, v5.16b,  v4.16b
        subs            w3,  w3,  #16
        bit             v23.16b, v3.16b,  v19.16b // ldiff <= min ? left : ...
        bit             v22.16b, v2.16b,  v18.16b
        bit             v21.16b, v1.16b,  v17.16b
        bit             v20.16b, v0.16b,  v16.16b

        str             q23, [x5]
        str             q22, [x5,  x1]
        add             x5,  x5,  #16
        str             q21, [x10]
        str             q20, [x10, x1]
        add             x10, x10, #16
        b.le            8f
        ldr             q5,  [x8],  #16
        b               2b
8:
        sub             w4,  w4,  #4
        cbz             w4,  9f
        // End of horizontal loop, move pointers to next four rows
        sub             x8,  x8,  x9
        mov             w3,  w9
        // Load the top row as early as possible
        ldr             q5,  [x8],  #16
        add             x0,  x0,  x1,  lsl #2
        b               1b
9:
        ret
endfunc

// void ipred_smooth_h_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                               const pixel *const topleft,
//                               const int width, const int height, const int a,
//                               const int max_width, const int max_height);
function ipred_smooth_h_8bpc_neon, export=1
        mul             w13, w3,  w4            // n_pel = width * height
        clz             w6,  w3
        mov             x11, #0x0201            // ramp = bytes 01 02
        add             w12, w3,  #1
        movi            v28.8h,  #128           // rounding constant for addhn
        movrel          x14, X(sm_weights)
        sub             w6,  w6,  #24           // to128 = clz(width) - 24, turns 1,2,3,... into 128 / width-scaled coefficients
        movk            x11, #0x0403, lsl #16   // ramp = bytes 01 02 03 04
        mov             w10, #16
        cmp             w13, #512
        cset            w9,  gt
        movk            x11, #0x0605, lsl #32   // ramp = bytes 01 02 03 04 05 06
        add             x12, x12, x2
        cmp             w13, #63
        movk            x11, #0x0807, lsl #48   // ramp = bytes 01 02 03 04 05 06 07 08
        cinc            w9,  w9,  gt            // scale = (n_pel >= 64) + (n_pel > 512)
        ld1r            {v2.16b},  [x12]        // broadcast right = topleft[width + 1]
        add             x14, x14, x9, lsl #6    // weights = sm_weights[scale]
        lsl             x11, x11, x6            // scale ramp bytes into 128 / width units
        lsl             w10, w10, w6            // 16 << to128, for advancing 16 pixels, width >= 16 only
        cmp             w3,  #8
        b.gt            160f
        b.eq            80f

40:     // width = 4
        dup             v18.2s,  w11
        movi            v29.8b,  #1
        movi            v27.16b, #2
        ld1r            {v31.2s},  [x14]            // broadcast 4 horizontal weights
        add             x6,  x0,  x1                // x6 = dst + stride (row 1 when storing 2 rows interleaved)
        lsl             x1,  x1,  #1                // x1 = 2 * stride, store rows 0,2 via x0 and 1,3 via x6
        add             v27.16b, v27.16b, v29.16b
        usubw           v0.8h,   v28.8h,  v18.8b    // coeff = 128 - [1..4] * 128 / width
        uzp1            v29.4s,  v27.4s,  v29.4s    // table indices to pack 4 scalar left values
        add             v0.8h,   v0.8h,   v0.8h     // coeff scaled up for addhn rounding
        ushll           v31.8h,  v31.8b,  #2        // weights[x] * 4, so addhn(..., 128) gives ((x * weight + 32) >> 6)

4:      // process 4 rows
        ldr             s4,  [x2, #-4]!             // load left samples topleft[-1,-2,-3,-4] backwards

        tbl             v4.16b,  {v4.16b},  v29.16b // expand 4 left bytes into 4 packed rows

        usubl           v5.8h,   v4.8b,   v2.8b
        usubl2          v6.8h,   v4.16b,  v2.16b    // diff = left - right for 4 rows

        mul             v16.8h,  v0.8h,   v5.8h
        mul             v18.8h,  v0.8h,   v6.8h     // mul = diff * coeff
        addhn           v16.8b,  v16.8h,  v28.8h
        addhn2          v16.16b, v18.8h,  v28.8h    // ((diff * coeff + 128) >> 8)

        add             v16.16b, v16.16b, v2.16b    // pred = right + ((diff * coeff + 128) >> 8)

        usubl           v24.8h,  v4.8b,   v16.8b
        usubl2          v25.8h,  v4.16b,  v16.16b   // left - pred

        subs            w4,  w4,  #4
        mul             v24.8h,  v24.8h,  v31.8h
        mul             v25.8h,  v25.8h,  v31.8h
        addhn           v24.8b,  v24.8h,  v28.8h
        addhn2          v24.16b, v25.8h,  v28.8h    // ((left - pred) * weight + 32) >> 6

        add             v24.16b, v24.16b, v16.16b   // dst = pred + ((left - pred) * weight + 32) >> 6

        st1             {v24.s}[0],  [x0],  x1
        st1             {v24.s}[1],  [x6],  x1
        st1             {v24.s}[2],  [x0],  x1
        st1             {v24.s}[3],  [x6],  x1
        b.gt            4b
        ret

80:     // width = 8
        fmov            d18, x11
        ldr             d31, [x14]                  // load 8 horizontal weights
        add             x6,  x0,  x1
        lsl             x1,  x1,  #1
        usubw           v0.8h,   v28.8h,  v18.8b    // coeff = 128 - [1..8] * 128 / width
        movi            v29.8b,  #1
        movi            v27.16b, #2
        add             v0.8h,   v0.8h,   v0.8h
        add             v27.16b, v27.16b, v29.16b
        ushll           v31.8h,  v31.8b,  #2        // weights[x] * 4 for rounded >> 6 via addhn

8:      // process 4 rows
        ldr             s4,  [x2, #-4]!

        usubl           v3.8h,   v4.8b,   v2.8b     // diff = left - right for 4 rows

        mul             v16.8h,  v0.8h,   v3.h[3]
        mul             v18.8h,  v0.8h,   v3.h[1]
        mul             v17.8h,  v0.8h,   v3.h[2]
        mul             v19.8h,  v0.8h,   v3.h[0]   // mul = diff * coeff
        addhn           v16.8b,  v16.8h,  v28.8h
        addhn           v18.8b,  v18.8h,  v28.8h
        addhn2          v16.16b, v17.8h,  v28.8h
        addhn2          v18.16b, v19.8h,  v28.8h    // preds for rows 3,2 and 1,0

        tbl             v7.16b,  {v4.16b},  v27.16b
        tbl             v6.16b,  {v4.16b},  v29.16b // duplicate left for two rows

        add             v16.16b, v16.16b, v2.16b    // pred rows 3,2
        add             v18.16b, v18.16b, v2.16b    // pred rows 1,0

        usubl           v20.8h,  v7.8b,   v16.8b
        usubl2          v21.8h,  v7.16b,  v16.16b
        usubl           v22.8h,  v6.8b,   v18.8b
        usubl2          v23.8h,  v6.16b,  v18.16b   // left - pred for each row

        subs            w4,  w4,  #4
        mul             v20.8h,  v20.8h,  v31.8h
        mul             v22.8h,  v22.8h,  v31.8h
        mul             v21.8h,  v21.8h,  v31.8h
        mul             v23.8h,  v23.8h,  v31.8h
        addhn           v20.8b,  v20.8h,  v28.8h
        addhn           v22.8b,  v22.8h,  v28.8h
        addhn2          v20.16b, v21.8h,  v28.8h
        addhn2          v22.16b, v23.8h,  v28.8h    // weighted correction toward left

        add             v20.16b, v20.16b, v16.16b   // final rows 3,2
        add             v22.16b, v22.16b, v18.16b   // final rows 1,0

        st1             {v20.8b},   [x0],  x1
        st1             {v20.d}[1], [x6],  x1
        st1             {v22.8b},   [x0],  x1
        st1             {v22.d}[1], [x6],  x1
        b.gt            8b
        ret

160:    // width >= 16
        fmov            d18, x11
        ldr             q31, [x14], #16             // load 16 horizontal weights for this 16-pixel block
        dup             v29.8h,  w10                // step corresponding to 16 pixels in the horizontal ramp
        mov             x12, x2                     // reset left-pointer for this strip
        usubw           v0.8h,   v28.8h,  v18.8b    // coeffs for x = 0..7   : 128 - [1..8] * 128 / width
        mov             w7,  w4                     // remaining rows
        add             v0.8h,   v0.8h,   v0.8h
        lsl             x11, x1,  #1                // 2 * stride for paired-row stores
        sub             v1.8h,   v0.8h,   v29.8h    // coeffs for x = 8..15 : (v0 - 16) * (128 / width)
        ushll           v30.8h,  v31.8b,  #2        // weights[0..7]  * 4
        mov             x5,  x0                     // row 0,2 store pointer
        ushll2          v31.8h,  v31.16b, #2        // weights[8..15] * 4, last 2 weights are zeros!
        add             x6,  x0,  x1                // row 1,3 store pointer

16:     // process 4 rows for the 1st 16-pixel stripe
        ldr             s4,  [x12, #-4]!

        usubl           v3.8h,   v4.8b,   v2.8b     // diff = left - right for 4 rows
        ld4r            {v4.16b, v5.16b, v6.16b, v7.16b}, [x12] // broadcast left samples with load

        // Build pred for columns 0..15 of row 3,2.
        mul             v16.8h,  v0.8h,   v3.h[3]
        mul             v17.8h,  v0.8h,   v3.h[2]
        mul             v20.8h,  v1.8h,   v3.h[3]
        mul             v21.8h,  v1.8h,   v3.h[2]
        addhn           v16.8b,  v16.8h,  v28.8h
        addhn           v17.8b,  v17.8h,  v28.8h
        addhn2          v16.16b, v20.8h,  v28.8h
        addhn2          v17.16b, v21.8h,  v28.8h

        // Same for row 1,0.
        mul             v18.8h,  v0.8h,   v3.h[1]
        mul             v19.8h,  v0.8h,   v3.h[0]
        mul             v22.8h,  v1.8h,   v3.h[1]
        mul             v23.8h,  v1.8h,   v3.h[0]
        addhn           v18.8b,  v18.8h,  v28.8h
        addhn           v19.8b,  v19.8h,  v28.8h
        addhn2          v18.16b, v22.8h,  v28.8h
        addhn2          v19.16b, v23.8h,  v28.8h

        add             v16.16b, v16.16b, v2.16b    // pred row 3
        add             v17.16b, v17.16b, v2.16b    // pred row 2
        add             v18.16b, v18.16b, v2.16b    // pred row 1
        add             v19.16b, v19.16b, v2.16b    // pred row 0

        usubl           v20.8h,  v7.8b,   v16.8b
        usubl           v21.8h,  v6.8b,   v17.8b
        usubl           v22.8h,  v5.8b,   v18.8b
        usubl           v23.8h,  v4.8b,   v19.8b
        usubl2          v24.8h,  v7.16b,  v16.16b
        usubl2          v25.8h,  v6.16b,  v17.16b
        usubl2          v26.8h,  v5.16b,  v18.16b
        usubl2          v27.8h,  v4.16b,  v19.16b   // left - pred for rows 3,2,1,0

        subs            w7,  w7,  #4
        mul             v20.8h,  v20.8h,  v30.8h
        mul             v21.8h,  v21.8h,  v30.8h
        mul             v24.8h,  v24.8h,  v31.8h
        mul             v25.8h,  v25.8h,  v31.8h
        addhn           v20.8b,  v20.8h,  v28.8h
        addhn           v21.8b,  v21.8h,  v28.8h
        addhn2          v20.16b, v24.8h,  v28.8h
        addhn2          v21.16b, v25.8h,  v28.8h

        mul             v22.8h,  v22.8h,  v30.8h
        mul             v23.8h,  v23.8h,  v30.8h
        mul             v26.8h,  v26.8h,  v31.8h
        mul             v27.8h,  v27.8h,  v31.8h
        addhn           v22.8b,  v22.8h,  v28.8h
        addhn           v23.8b,  v23.8h,  v28.8h
        addhn2          v22.16b, v26.8h,  v28.8h
        addhn2          v23.16b, v27.8h,  v28.8h    // weighted correction over 16 columns

        add             v20.16b, v20.16b, v16.16b   // final row 3
        add             v21.16b, v21.16b, v17.16b   // final row 2
        st1             {v20.16b}, [x5],  x11
        add             v22.16b, v22.16b, v18.16b   // final row 1
        st1             {v21.16b}, [x6],  x11
        add             v23.16b, v23.16b, v19.16b   // final row 0
        st1             {v22.16b}, [x5],  x11
        st1             {v23.16b}, [x6],  x11
        b.gt            16b

        subs            w3,  w3,  #16               // check for additional stripes
        b.le            1f

        // At this point the horizontal weights are zero, continue with a simpler loop.
        add             v29.8h,  v29.8h,  v29.8h    // advance amount for next 16-pixel block (32 * (128 / width))
161:
        mov             x12, x2                     // reset left-pointer for this block
        add             x0,  x0,  #16               // advance dst by 16 pixels
        sub             v0.8h,   v0.8h,   v29.8h    // advance horizontal ramp by 16 pixels
        mov             w7,  w4                     // remaining rows
        sub             v1.8h,   v1.8h,   v29.8h    // advance horizontal ramp by 16 pixels
        mov             x5,  x0                     // row 0,2 store pointer
        add             x6,  x0,  x1                // row 1,3 store pointer
32:     // process 4 rows for current 16-pixel stripe
        ldr             s4,  [x12, #-4]!

        usubl           v3.8h,   v4.8b,   v2.8b     // diff = left - right for 4 rows

        // Build pred for columns 0..15 of row 3,2.
        mul             v16.8h,  v0.8h,   v3.h[3]
        mul             v17.8h,  v0.8h,   v3.h[2]
        mul             v20.8h,  v1.8h,   v3.h[3]
        mul             v21.8h,  v1.8h,   v3.h[2]
        addhn           v16.8b,  v16.8h,  v28.8h
        addhn           v17.8b,  v17.8h,  v28.8h
        addhn2          v16.16b, v20.8h,  v28.8h
        addhn2          v17.16b, v21.8h,  v28.8h

        // Same for row 1,0.
        mul             v18.8h,  v0.8h,   v3.h[1]
        mul             v19.8h,  v0.8h,   v3.h[0]
        mul             v22.8h,  v1.8h,   v3.h[1]
        mul             v23.8h,  v1.8h,   v3.h[0]
        subs            w7,  w7,  #4
        addhn           v18.8b,  v18.8h,  v28.8h
        addhn           v19.8b,  v19.8h,  v28.8h
        addhn2          v18.16b, v22.8h,  v28.8h
        addhn2          v19.16b, v23.8h,  v28.8h

        add             v16.16b, v16.16b, v2.16b    // pred row 3
        add             v17.16b, v17.16b, v2.16b    // pred row 2
        add             v18.16b, v18.16b, v2.16b    // pred row 1
        add             v19.16b, v19.16b, v2.16b    // pred row 0

        st1             {v16.16b}, [x5],  x11
        st1             {v17.16b}, [x6],  x11
        st1             {v18.16b}, [x5],  x11
        st1             {v19.16b}, [x6],  x11
        b.gt            32b

        sub             w3,  w3,  #16               // next 16-column stripe
        cbnz            w3,  161b
1:
        ret
endfunc

// void ipred_smooth_v_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                               const pixel *const topleft,
//                               const int width, const int height, const int a,
//                               const int max_width, const int max_height);
function ipred_smooth_v_8bpc_neon, export=1
        clz             w6,  w4
        mov             w11, #0x0201            // ramp = bytes 01 02
        mul             w13, w3,  w4            // n_pel = width * height
        add             w12, w4,  #1
        movi            v7.8h,   #128           // rounding constant for addhn
        sub             w6,  w6,  #24           // to128 = clz(height) - 24 = converts row 1,2,3,... into 128 / height units
        mov             w10, #8
        movk            w11, #0x0403, lsl #16   // ramp = bytes 01 02 03 04
        sub             x12, x2,  x12           // &topleft[-(height + 1)]
        lsl             w11, w11, w6            // [1..4] scaled into 128 / height units
        movrel          x14, X(sm_weights)
        fmov            s1,  w11
        ld1r            {v2.16b},  [x12]        // broadcast bottom = topleft[-(height + 1)]
        cmp             w13, #512
        cset            w9,  gt
        lsl             w10, w10, w6            // 8 << to128 = for advancing 4 rows
        cmp             w13, #63
        usubw           v0.8h,   v7.8h,   v1.8b // coeff = 128 - [1..4] * 128 / height, vertical coeffs for the first 4 rows
        cinc            w9,  w9,  gt            // scale = (n_pel >= 64) + (n_pel > 512)
        dup             v5.8h,   w10            // decrement amount for moving to the next 4 rows
        add             v0.8h,   v0.8h,   v0.8h // coeff scaled up for addhn rounding
        add             x2,  x2,  #1
        add             x14, x14, x9,  lsl #6   // weights = sm_weights[scale]
        cmp             w3,  #8
        b.gt            160f
        b.eq            80f

40:     // width = 4
        ld1r            {v3.4s},  [x2]              // load and replicate top 4 samples topleft[1..4] ("above" values)
        zip1            v22.8h,  v0.8h,   v0.8h     // duplicate row coeffs: [r0,r0,r1,r1,r2,r2,r3,r3]
        mov             v18.16b, v7.16b
        mov             v19.16b, v7.16b
        usubl           v4.8h,   v3.8b,   v2.8b     // above - bottom (same for all rows)
        zip1            v6.4s,   v22.4s,  v22.4s    // row coeffs for rows 0,1 packed as 32-bit chunks
        zip2            v22.4s,  v22.4s,  v22.4s    // row coeffs for rows 2,3 packed as 32-bit chunks
        add             x6,  x0,  x1                // x6 = dst + stride (row 1 when storing 2 rows interleaved)
        lsl             x1,  x1,  #1                // x1 = 2 * stride, store rows 0,2 via x0 and 1,3 via x6
        mla             v18.8h,  v4.8h,   v6.8h
        mla             v19.8h,  v4.8h,   v22.8h    // 1st pred-bottom term = ((above - bottom) * off + rnd
        mul             v5.8h,   v4.8h,   v5.8h     // decrement to compute next pred-bottom term
        b               42f                         // skip the pred-bottom term update for 1st iteration

41:     // process 4 rows - only 1 or 2 iterations: scale(w9) can only be 0 or 1!
        sub             v18.8h,  v18.8h,  v5.8h
        sub             v19.8h,  v19.8h,  v5.8h     // next pred-bottom term, only from 2nd iteration
42:
        ldr             s1,  [x14], #4              // load weights[y..y+3], one byte per row

        uzp2            v16.16b, v18.16b, v19.16b   // packed pred-bottom term for 4 rows, ((above - bottom) * off + rnd) >> log2(height)
        ushll           v1.8h,   v1.8b,   #2        // weights[y..y+3] * 4 for rounded >> 6 via addhn
        add             v16.16b, v16.16b, v2.16b    // pred = bottom + interpolated(above - bottom)
        zip1            v23.8h,  v1.8h,   v1.8h     // duplicate each row weight to match packed lanes

        zip1            v1.4s,   v23.4s,  v23.4s    // row weights for rows 0,1 packed as 32-bit chunks
        zip2            v23.4s,  v23.4s,  v23.4s    // row weights for rows 2,3 packed as 32-bit chunks

        usubl           v20.8h,  v3.8b,   v16.8b
        usubl2          v21.8h,  v3.16b,  v16.16b   // above - pred

        subs            w9,  w9,  #1                // limited iterations when vertical weights are non-zero
        mul             v20.8h,  v20.8h,  v1.8h
        mul             v21.8h,  v21.8h,  v23.8h
        addhn           v20.8b,  v20.8h,  v7.8h
        addhn2          v20.16b, v21.8h,  v7.8h     // ((above - pred) * w_ver + 32) >> 6

        sub             w4,  w4,  #4
        add             v20.16b, v20.16b, v16.16b   // dst = pred + correction toward above

        st1             {v20.s}[0], [x0],  x1
        st1             {v20.s}[1], [x6],  x1
        st1             {v20.s}[2], [x0],  x1
        st1             {v20.s}[3], [x6],  x1
        b.ge            41b
        cbz             w4,  43f

44:     // process last rows, 4 per iteration where the vertical weights are zero
        sub             v18.8h,  v18.8h,  v5.8h
        sub             v19.8h,  v19.8h,  v5.8h     // next pred-bottom term
        uzp2            v20.16b, v18.16b, v19.16b   // packed pred-bottom term for 4 rows, ((above - bottom) * off + rnd) >> log2(height)
        add             v20.16b, v20.16b, v2.16b    // pred = bottom + interpolated(above - bottom)

        subs            w4,  w4,  #4
        st1             {v20.s}[0], [x0],  x1
        st1             {v20.s}[1], [x6],  x1
        st1             {v20.s}[2], [x0],  x1
        st1             {v20.s}[3], [x6],  x1
        b.gt            44b
43:
        ret

80:     // width = 8
        ld1r            {v3.2d},  [x2]              // load and replicate the top 8 samples topleft[1..8]
        add             x6,  x0,  x1
        lsl             x1,  x1,  #1
        usubl           v4.8h,   v3.8b,   v2.8b     // above - bottom, 8 columns

        mov             v16.16b, v7.16b
        mov             v17.16b, v7.16b
        mov             v18.16b, v7.16b
        mov             v19.16b, v7.16b
        mla             v16.8h,  v4.8h,   v0.h[0]
        mla             v17.8h,  v4.8h,   v0.h[1]
        mla             v18.8h,  v4.8h,   v0.h[2]
        mla             v19.8h,  v4.8h,   v0.h[3]   // 1st pred-bottom term = ((above - bottom) * off + rnd
        mul             v5.8h,   v4.8h,   v5.8h     // decrement to compute next pred-bottom term
        b               82f

81:     // process 4 rows - only 1 or 2 iterations: scale(w9) can only be 0 or 1!
        sub             v16.8h,  v16.8h,  v5.8h
        sub             v17.8h,  v17.8h,  v5.8h
        sub             v18.8h,  v18.8h,  v5.8h
        sub             v19.8h,  v19.8h,  v5.8h     // next pred-bottom term, only from 2nd iteration
82:
        ldr             s1,  [x14], #4              // weights for these 4 rows

        uzp2            v25.16b, v16.16b, v17.16b   // packed pred-bottom term for rows 0,1
        uzp2            v26.16b, v18.16b, v19.16b   // packed pred-bottom term for rows 2,3
        ushll           v1.8h,   v1.8b,   #2        // weights * 4 for rounded >> 6 via addhn

        add             v25.16b, v25.16b, v2.16b    // pred rows 0,1
        add             v26.16b, v26.16b, v2.16b    // pred rows 2,3

        usubl           v20.8h,  v3.8b,   v25.8b
        usubl2          v21.8h,  v3.16b,  v25.16b
        usubl           v22.8h,  v3.8b,   v26.8b
        usubl2          v23.8h,  v3.16b,  v26.16b   // above - pred for each row pair

        mul             v20.8h,  v20.8h,  v1.h[0]
        mul             v22.8h,  v22.8h,  v1.h[2]
        mul             v21.8h,  v21.8h,  v1.h[1]
        mul             v23.8h,  v23.8h,  v1.h[3]   // (above - pred) * w_ver
        subs            w9,  w9,  #1                // limited iterations when vertical weights are non-zero
        addhn           v20.8b,  v20.8h,  v7.8h
        addhn           v22.8b,  v22.8h,  v7.8h
        addhn2          v20.16b, v21.8h,  v7.8h
        addhn2          v22.16b, v23.8h,  v7.8h     // ((above - pred) * w_ver + 32) >> 6

        sub             w4,  w4,  #4
        add             v20.16b, v20.16b, v25.16b   // final rows 0,1
        add             v22.16b, v22.16b, v26.16b   // final rows 2,3

        st1             {v20.8b},   [x0],  x1
        st1             {v20.d}[1], [x6],  x1
        st1             {v22.8b},   [x0],  x1
        st1             {v22.d}[1], [x6],  x1
        b.ge            81b
        cbz             w4,  83f

84:     // process last rows, 4 per iteration where the vertical weights are zero
        sub             v16.8h,  v16.8h,  v5.8h
        sub             v17.8h,  v17.8h,  v5.8h
        sub             v18.8h,  v18.8h,  v5.8h
        sub             v19.8h,  v19.8h,  v5.8h     // next pred-bottom term

        uzp2            v20.16b, v16.16b, v17.16b   // packed pred-bottom term for rows 0,1
        uzp2            v22.16b, v18.16b, v19.16b   // packed pred-bottom term for rows 2,3

        add             v20.16b, v20.16b, v2.16b    // pred rows 0,1
        add             v22.16b, v22.16b, v2.16b    // pred rows 2,3

        subs            w4,  w4,  #4
        st1             {v20.8b},   [x0],  x1
        st1             {v20.d}[1], [x6],  x1
        st1             {v22.8b},   [x0],  x1
        st1             {v22.d}[1], [x6],  x1
        b.gt            84b
83:
        ret

160:    // width >= 16
        stp             d8,  d9,  [sp, #-0x20]!
        stp             d10, d11, [sp, #0x10]
        lsl             x11, x1,  #1                // 2 * stride for paired-row stores
165:
        ldr             q3,  [x2],  #16             // load 16 top samples for this 16-pixel stripe
        mov             x7,  x14                    // restart row-weight pointer for this stripe
        lsl             w10, w9,  #1                // maximum 1st loop iterations: scale(w9) * 2
        mov             w8,  w4                     // row counter for this stripe
        mov             x5,  x0
        add             x6,  x0,  x1
        cmp             w4,  #4
        csel            w10, w10, w9, ne            // limit 1st loop iterations to 1 for Nx4 case
        usubl           v4.8h,   v3.8b,   v2.8b     // above[0..7]  - bottom
        usubl2          v6.8h,   v3.16b,  v2.16b    // above[8..15] - bottom

        mov             v8.16b,  v7.16b
        mov             v9.16b,  v7.16b
        mla             v8.8h,   v4.8h,   v0.h[0]
        mla             v9.8h,   v6.8h,   v0.h[0]   // 1st pred-bottom for row 0 = ((above - bottom) * off + rnd
        mov             v10.16b, v7.16b
        mov             v11.16b, v7.16b
        mla             v10.8h,  v4.8h,   v0.h[1]
        mla             v11.8h,  v6.8h,   v0.h[1]   // 1st pred-bottom for row 1
        mov             v28.16b, v7.16b
        mov             v29.16b, v7.16b
        mla             v28.8h,  v4.8h,   v0.h[2]
        mla             v29.8h,  v6.8h,   v0.h[2]   // 1st pred-bottom for row 2
        mov             v30.16b, v7.16b
        mov             v31.16b, v7.16b
        mla             v30.8h,  v4.8h,   v0.h[3]
        mla             v31.8h,  v6.8h,   v0.h[3]   // 1st pred-bottom for row 3
        mul             v4.8h,   v4.8h,   v5.8h
        mul             v6.8h,   v6.8h,   v5.8h     // decrement to compute next pred-bottom term
        b               162f

161:    // process 4 rows for the current 16-pixel stripe
        sub             v8.8h,   v8.8h,   v4.8h
        sub             v9.8h,   v9.8h,   v6.8h
        sub             v10.8h,  v10.8h,  v4.8h
        sub             v11.8h,  v11.8h,  v6.8h
        sub             v28.8h,  v28.8h,  v4.8h
        sub             v29.8h,  v29.8h,  v6.8h
        sub             v30.8h,  v30.8h,  v4.8h
        sub             v31.8h,  v31.8h,  v6.8h     // next pred-bottom term, only from 2nd iteration
162:
        ldr             s1,  [x7],  #4              // weights[y..y+3]

        uzp2            v16.16b, v8.16b,  v9.16b    // pred-bottom for rows 0
        uzp2            v17.16b, v10.16b, v11.16b   // pred-bottom for rows 1
        uzp2            v18.16b, v28.16b, v29.16b   // pred-bottom for rows 2
        uzp2            v19.16b, v30.16b, v31.16b   // pred-bottom for rows 3
        ushll           v1.8h,   v1.8b,   #2        // weights * 4

        add             v16.16b, v16.16b, v2.16b    // pred row 0
        add             v17.16b, v17.16b, v2.16b    // pred row 1
        add             v18.16b, v18.16b, v2.16b    // pred row 2
        add             v19.16b, v19.16b, v2.16b    // pred row 3

        // Second stage: move each pred toward the top-row sample using weights[y].
        usubl           v20.8h,  v3.8b,   v16.8b
        usubl           v21.8h,  v3.8b,   v17.8b
        usubl           v22.8h,  v3.8b,   v18.8b
        usubl           v23.8h,  v3.8b,   v19.8b
        usubl2          v24.8h,  v3.16b,  v16.16b
        usubl2          v25.8h,  v3.16b,  v17.16b
        usubl2          v26.8h,  v3.16b,  v18.16b
        usubl2          v27.8h,  v3.16b,  v19.16b   // above - pred for rows 0..3

        mul             v20.8h,  v20.8h,  v1.h[0]
        mul             v21.8h,  v21.8h,  v1.h[1]
        mul             v24.8h,  v24.8h,  v1.h[0]
        mul             v25.8h,  v25.8h,  v1.h[1]
        subs            w10, w10, #1                // limited iterations when vertical weights are non-zero
        addhn           v20.8b,  v20.8h,  v7.8h
        addhn           v21.8b,  v21.8h,  v7.8h
        addhn2          v20.16b, v24.8h,  v7.8h
        addhn2          v21.16b, v25.8h,  v7.8h     // correction for rows 0,1

        mul             v22.8h,  v22.8h,  v1.h[2]
        mul             v23.8h,  v23.8h,  v1.h[3]
        mul             v26.8h,  v26.8h,  v1.h[2]
        mul             v27.8h,  v27.8h,  v1.h[3]
        addhn           v22.8b,  v22.8h,  v7.8h
        addhn           v23.8b,  v23.8h,  v7.8h
        addhn2          v22.16b, v26.8h,  v7.8h
        addhn2          v23.16b, v27.8h,  v7.8h     // correction for rows 2,3

        sub             w8,  w8,  #4
        add             v20.16b, v20.16b, v16.16b   // final row 0
        add             v21.16b, v21.16b, v17.16b   // final row 1
        st1             {v20.16b}, [x5],  x11
        add             v22.16b, v22.16b, v18.16b   // final row 2
        st1             {v21.16b}, [x6],  x11
        add             v23.16b, v23.16b, v19.16b   // final row 3
        st1             {v22.16b}, [x5],  x11
        st1             {v23.16b}, [x6],  x11
        b.gt            161b
        cbz             w8,  163f

164:    // process last rows, 4 per iteration for the current 16-pixel stripe
        sub             v8.8h,   v8.8h,   v4.8h
        sub             v9.8h,   v9.8h,   v6.8h
        sub             v10.8h,  v10.8h,  v4.8h
        sub             v11.8h,  v11.8h,  v6.8h
        sub             v28.8h,  v28.8h,  v4.8h
        sub             v29.8h,  v29.8h,  v6.8h
        sub             v30.8h,  v30.8h,  v4.8h
        sub             v31.8h,  v31.8h,  v6.8h     // next pred-bottom term

        uzp2            v16.16b, v8.16b,  v9.16b    // pred-bottom for rows 0
        uzp2            v17.16b, v10.16b, v11.16b   // pred-bottom for rows 1
        uzp2            v18.16b, v28.16b, v29.16b   // pred-bottom for rows 2
        uzp2            v19.16b, v30.16b, v31.16b   // pred-bottom for rows 3

        subs            w8,  w8,  #4
        add             v16.16b, v16.16b, v2.16b    // pred row 0
        add             v17.16b, v17.16b, v2.16b    // pred row 1
        add             v18.16b, v18.16b, v2.16b    // pred row 2
        add             v19.16b, v19.16b, v2.16b    // pred row 3

        st1             {v16.16b}, [x5],  x11
        st1             {v17.16b}, [x6],  x11
        st1             {v18.16b}, [x5],  x11
        st1             {v19.16b}, [x6],  x11
        b.gt            164b
163:
        sub             w3,  w3,  #16               // next 16-pixel stripe
        add             x0,  x0,  #16               // advance dst base by 16 columns
        cbnz            w3,  165b
        ldp             d10, d11, [sp, #0x10]
        ldp             d8,  d9,  [sp], #0x20
        ret
endfunc

// void ipred_smooth_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                             const pixel *const topleft,
//                             const int width, const int height, const int a,
//                             const int max_width, const int max_height);
function ipred_smooth_8bpc_neon, export=1
        add             x8,  x2,  w3,  uxtw
        clz             w12, w3
        clz             w10, w4
        sub             x5,  x2,  w4,  uxtw
        sub             w12, w12, #24           // w128 = clz(width)  - 24 = converts 1,2,3,... into 128 / width units for addhn
        sub             w10, w10, #24           // h128 = clz(height) - 24 = converts 1,2,3,... into 128 / height units for addhn
        mul             w7,  w3,  w4            // n_pel = width * height
        add             x8,  x8,  #1
        sub             x5,  x5,  #1
        ld1r            {v0.16b},  [x8]         // right = topleft[width + 1], broadcast
        cmp             w7,  #512
        cset            w6,  gt                 // partial scale: (n_pel > 512)
        mov             w11, #0x0201
        ld1r            {v5.16b},  [x5]         // bottom = topleft[-(height + 1)], broadcast
        movrel          x13, X(sm_weights)
        movk            w11, #0x0403, lsl #16
        cmp             w7,  #63
        movi            v24.8h,   #128          // rounding for addhn to do: >> log2(height/width)
        lsl             w9,  w11, w10           // [1..4] << h128 packed in a scalar
        cinc            w6,  w6,  gt            // scale = (n_pel >= 64) + (n_pel > 512)
        fmov            s7,  w9                 // off_ver decrement step(s), encoded for vector extraction
        add             x13, x13, x6,  lsl #6   // weights = dav2d_sm_weights[scale]
        cmp             w3,  #8
        b.gt            160f
        movi            v29.8b,  #1
        movi            v18.16b, #2             // helper constants for TBLs
        b.eq            80f

40:     // width = 4
        ext             v17.16b, v29.16b, v29.16b, #8
        add             v19.16b, v29.16b, v18.16b
        lsl             w9,  w11, w12               // pack [1,2,3,4] << w128
        add             x8,  x2,  #1
        add             v20.16b, v17.16b, v18.16b
        uzp1            v28.4s,  v19.4s,  v29.4s    // pattern for off_hor = [3,2,1,0]
        dup             v2.4s,   w9
        ld1r            {v6.4s},   [x8]             // above[0..3], broadcast into all 4 rows
        uzp1            v29.4s,  v17.4s,  v20.4s    // pattern for weights[x] = [0,1,2,3]
        usubw           v2.8h,   v24.8h,  v2.8b     // off_hor = width - 1 - x, scaled for >> bwl2
        tbl             v7.16b,  {v7.16b},  v29.16b // off_ver decrement per row from packed [1..4] << h128
        ld1r            {v30.4s},  [x13]            // weights[x] for x = 0..3, broadcast
        usubl           v31.8h,  v6.8b,   v5.8b     // (above - bottom)
        usubw           v27.8h,  v24.8h,  v7.8b     // initial off_ver = height - 1 - y, scaled for >> bhl2
        add             v31.8h,  v31.8h,  v31.8h    // pre-scale so addhn performs rounded shift later
        add             v2.8h,   v2.8h,   v2.8h     // same for horizontal term
        usubw2          v1.8h,   v24.8h,  v7.16b    // upper half of off_ver for rows 2..3
        dup             v7.4s,   v7.s[3]            // per-iteration decrement of off_ver (4 rows)
        ushll           v30.8h,  v30.8b,  #2        // weights[x] << 2, so addhn gives ((... * w + 32) >> 6)
        add             x6,  x0,  x1                // dst for row + 1
        lsl             x1,  x1,  #1                // stride *= 2 because loop writes 2 rows at a time pairwise
4:
        ldr             s22, [x2, #-4]!             // load 4 left samples: left[y+0..y+3]
        ldr             s4,  [x13], #4              // load vertical weights: weights[y+0..y+3]

        tbl             v22.16b, {v22.16b}, v28.16b // expand left values to match x lanes
        tbl             v4.16b,  {v4.16b},  v29.16b // expand weights[y] to all x lanes

        usubl           v3.8h,   v22.8b,  v0.8b     // diff_hor = left - right

        mul             v16.8h,  v31.8h,  v27.8h    // vertical product for rows 0..1
        usubl2          v23.8h,  v22.16b, v0.16b
        mul             v17.8h,  v2.8h,   v3.8h     // horizontal product for rows 0..1
        mul             v18.8h,  v31.8h,  v1.8h     // vertical product for rows 2..3
        addhn           v20.8b,  v16.8h,  v24.8h    // rounded >> bhl2 result
        mul             v19.8h,  v2.8h,   v23.8h    // horizontal product for rows 2..3
        addhn           v21.8b,  v17.8h,  v24.8h    // rounded >> bwl2 result
        addhn2          v20.16b, v18.8h,  v24.8h
        addhn2          v21.16b, v19.8h,  v24.8h

        usubw           v27.8h,  v27.8h,  v7.8b     // off_ver -= rows_processed
        usubw2          v1.8h,   v1.8h,   v7.16b

        ushll           v26.8h,  v4.8b,   #2        // w_ver = weights[y] << 2
        ushll2          v4.8h,   v4.16b,  #2

        add             v20.16b, v20.16b, v5.16b    // pred_ver = bottom + ((above - bottom) * off_ver + rnd_ver) >> bhl2
        add             v21.16b, v21.16b, v0.16b    // pred_hor = right  + ((left  - right ) * off_hor + rnd_hor) >> bwl2

        usubl           v16.8h,  v6.8b,   v20.8b    // above - pred_ver
        usubl           v17.8h,  v22.8b,  v21.8b    // left  - pred_hor
        usubl2          v18.8h,  v6.16b,  v20.16b

        mul             v16.8h,  v16.8h,  v26.8h    // vertical correction
        usubl2          v19.8h,  v22.16b, v21.16b
        mul             v17.8h,  v17.8h,  v30.8h    // horizontal correction
        mul             v18.8h,  v18.8h,  v4.8h
        addhn           v16.8b,  v16.8h,  v24.8h    // rounded >> 6
        mul             v19.8h,  v19.8h,  v30.8h
        addhn           v17.8b,  v17.8h,  v24.8h
        subs            w4,  w4,  #4                // processed 4 rows
        addhn2          v16.16b, v18.8h,  v24.8h
        addhn2          v17.16b, v19.8h,  v24.8h

        add             v16.16b, v16.16b, v20.16b   // corrected pred_ver += ((above - pred_ver) * w_ver + 32) >> 6
        add             v17.16b, v17.16b, v21.16b   // corrected pred_hor += ((left  - pred_hor) * weights[x] + 32) >> 6

        urhadd          v16.16b, v16.16b, v17.16b   // final average: (pred_ver + pred_hor + 1) >> 1

        st1             {v16.s}[0], [x0],  x1       // store 4 rows of 4 pixels
        st1             {v16.s}[1], [x6],  x1
        st1             {v16.s}[2], [x0],  x1
        st1             {v16.s}[3], [x6],  x1
        b.gt            4b
        ret

80:     // width = 8
        ldur            d6, [x2, #1]                // above[0..7]
        movk            x11, #0x0605, lsl #32
        ldr             d30, [x13]                  // weights[x] for x = 0..7
        movk            x11, #0x0807, lsl #48
        usubl           v31.8h,  v6.8b,   v5.8b     // (above - bottom)
        lsl             x8,  x11, x12               // packed [1..8] << w128
        add             x6,  x0,  x1
        fmov            d2,  x8
        usubw           v1.8h,   v24.8h,  v7.8b     // off_ver = height - 1 - y, scaled for >> bhl2
        usubw           v2.8h,   v24.8h,  v2.8b     // off_hor = width  - 1 - x, scaled for >> bwl2
        add             v31.8h,  v31.8h,  v31.8h
        add             v2.8h,   v2.8h,   v2.8h
        dup             v7.8b,   v7.b[3]            // decrement off_ver by 4 rows per loop
        add             v28.16b, v18.16b, v29.16b   // shuffle helper
        dup             v6.2d,   v6.d[0]            // duplicate above row for 2-row pair processing
        ushll           v30.8h,  v30.8b,  #2        // weights[x] << 2
        lsl             x1,  x1,  #1
8:
        ldr             s25, [x2, #-4]!             // left[y+0..y+3]
        ldr             s4,  [x13], #4              // weights[y+0..y+3]

        mul             v16.8h,  v31.8h,  v1.h[0]   // 1st stage vertical prediction for four rows, using off_ver of each row
        usubl           v3.8h,   v25.8b,  v0.8b     // diff_hor = left - right
        mul             v17.8h,  v31.8h,  v1.h[2]
        mul             v18.8h,  v31.8h,  v1.h[1]
        addhn           v16.8b,  v16.8h,  v24.8h
        mul             v19.8h,  v31.8h,  v1.h[3]
        addhn           v17.8b,  v17.8h,  v24.8h
        addhn2          v16.16b, v18.8h,  v24.8h

        mul             v20.8h,  v2.8h,   v3.h[3]   // 1st stage horizontal prediction for four rows
        addhn2          v17.16b, v19.8h,  v24.8h
        mul             v21.8h,  v2.8h,   v3.h[1]
        mul             v22.8h,  v2.8h,   v3.h[2]
        addhn           v20.8b,  v20.8h,  v24.8h
        mul             v23.8h,  v2.8h,   v3.h[0]
        addhn           v21.8b,  v21.8h,  v24.8h
        addhn2          v20.16b, v22.8h,  v24.8h
        addhn2          v21.16b, v23.8h,  v24.8h

        usubw           v1.8h,   v1.8h,   v7.8b     // advance off_ver by 4 rows
        ushll           v4.8h,   v4.8b,   #2        // w_ver = weights[y] << 2

        add             v16.16b, v16.16b, v5.16b    // pred_ver = bottom + ...
        add             v17.16b, v17.16b, v5.16b
        add             v18.16b, v20.16b, v0.16b    // pred_hor = right + ...
        add             v19.16b, v21.16b, v0.16b

        tbl             v3.16b,  {v25.16b}, v28.16b // reorder left values so each row matches x lanes
        tbl             v25.16b, {v25.16b}, v29.16b

        usubl           v20.8h,  v6.8b,   v16.8b    // 2nd stage weighted correction toward above / left
        usubl           v21.8h,  v6.8b,   v17.8b
        usubl2          v22.8h,  v6.16b,  v16.16b
        usubl2          v23.8h,  v6.16b,  v17.16b
        usubl           v26.8h,  v3.8b,   v18.8b
        usubl           v27.8h,  v25.8b,  v19.8b
        usubl2          v3.8h,   v3.16b,  v18.16b

        mul             v20.8h,  v20.8h,  v4.h[0]   // vertical weight = weights[y]
        usubl2          v25.8h,  v25.16b, v19.16b
        mul             v21.8h,  v21.8h,  v4.h[2]
        mul             v22.8h,  v22.8h,  v4.h[1]
        addhn           v20.8b,  v20.8h,  v24.8h
        mul             v23.8h,  v23.8h,  v4.h[3]
        addhn           v21.8b,  v21.8h,  v24.8h
        addhn2          v20.16b, v22.8h,  v24.8h
        mul             v26.8h,  v26.8h,  v30.8h    // horizontal weight = weights[x]
        addhn2          v21.16b, v23.8h,  v24.8h
        mul             v27.8h,  v27.8h,  v30.8h
        mul             v3.8h,   v3.8h,   v30.8h
        addhn           v26.8b,  v26.8h,  v24.8h
        mul             v25.8h,  v25.8h,  v30.8h
        addhn           v27.8b,  v27.8h,  v24.8h
        addhn2          v26.16b, v3.8h,   v24.8h
        addhn2          v27.16b, v25.8h,  v24.8h

        subs            w4,  w4,  #4
        add             v20.16b, v20.16b, v16.16b   // corrected pred_ver rows 0,2
        add             v21.16b, v21.16b, v17.16b   // corrected pred_ver rows 1,3
        add             v26.16b, v26.16b, v18.16b   // corrected pred_hor rows 0,2
        add             v27.16b, v27.16b, v19.16b   // corrected pred_hor rows 1,3

        urhadd          v26.16b, v26.16b, v20.16b   // final average
        urhadd          v27.16b, v27.16b, v21.16b

        st1             {v26.8b},   [x0],  x1
        st1             {v26.d}[1], [x6],  x1
        st1             {v27.8b},   [x0],  x1
        st1             {v27.d}[1], [x6],  x1
        b.gt            8b
        ret

160:    // width >= 16, 16 columns per outer iteration, 2 rows per inner iteration
        movk            x11, #0x0605, lsl #32
        stp             d8,  d9,  [sp, #-0x20]!
        movk            x11, #0x0807, lsl #48
        stp             d10, d11, [sp, #0x10]
        lsl             x8,  x11, x12               // packed [1..8] << w128
        add             x2,  x2, #1                 // point x2 at above[0]
        fmov            d8,  x8
        usubw           v2.8h,   v24.8h,  v7.8b     // off_ver = height - 1 - y, scaled for >> bhl2
        dup             v7.8b,   v7.b[1]            // decrement of off_ver per 2-row iteration
        dup             v10.8b,  v8.b[7]            // scalar step corresponding to 8 x-positions
        usubw           v8.8h,   v24.8h,  v8.8b     // off_hor for x = 0..7
        usubw           v9.8h,   v8.8h,   v10.8b    // off_hor for x = 8..15
        add             v8.8h,   v8.8h,   v8.8h
        add             v9.8h,   v9.8h,   v9.8h
        ushll           v10.8h,  v10.8b,  #2        // horizontal decrement per next 16-column chunk
        mov             w8,  #0                     // current x offset
161:
        mov             x5,  x13                    // restart vertical weights pointer for each x block
        ldr             q6,  [x2,  x8]              // above[x .. x+15]
        sub             x11, x2, #1                 // x11 for left samples backward from topleft[-1]
        ldr             q29, [x13, x8]              // weights[x .. x+15]
        mov             w7,  w4                     // remaining rows
        usubl           v30.8h,  v6.8b,   v5.8b     // above[0..7]  - bottom
        usubl2          v31.8h,  v6.16b,  v5.16b    // above[8..15] - bottom
        mov             x6,  x0                     // dst row pointer for this 16-column block
        add             v30.8h,  v30.8h,  v30.8h
        add             v31.8h,  v31.8h,  v31.8h
        mov             v1.16b,  v2.16b             // current off_ver
        ushll           v28.8h,  v29.8b,  #2        // weights[x+0..x+7]  << 2
        ushll2          v29.8h,  v29.16b, #2        // weights[x+8..x+15] << 2
16:
        ldr             h26, [x11, #-2]!            // left[y], left[y+1]
        ldr             h4,  [x5], #2               // weights[y], weights[y+1]

        mul             v16.8h,  v30.8h,  v1.h[0]   // vertical term, row 0, cols 0..7
        usubl           v3.8h,   v26.8b,  v0.8b     // diff_hor = left - right for row 0
        mul             v17.8h,  v30.8h,  v1.h[1]   // vertical term, row 1, cols 0..7
        mul             v18.8h,  v31.8h,  v1.h[0]   // vertical term, row 0, cols 8..15
        addhn           v16.8b,  v16.8h,  v24.8h
        mul             v19.8h,  v31.8h,  v1.h[1]   // vertical term, row 1, cols 8..15
        addhn           v17.8b,  v17.8h,  v24.8h
        addhn2          v16.16b, v18.8h,  v24.8h

        mul             v20.8h,  v8.8h,   v3.h[1]   // horizontal term, row 1, cols 0..7
        addhn2          v17.16b, v19.8h,  v24.8h
        mul             v21.8h,  v8.8h,   v3.h[0]   // horizontal term, row 0, cols 0..7
        mul             v22.8h,  v9.8h,   v3.h[1]   // horizontal term, row 1, cols 8..15
        addhn           v20.8b,  v20.8h,  v24.8h
        mul             v23.8h,  v9.8h,   v3.h[0]   // horizontal term, row 0, cols 8..15
        addhn           v21.8b,  v21.8h,  v24.8h
        addhn2          v20.16b, v22.8h,  v24.8h
        addhn2          v21.16b, v23.8h,  v24.8h

        ld2r            {v26.16b, v27.16b}, [x11]   // replicate left[y] and left[y + 1] across columns
        usubw           v1.8h,   v1.8h,   v7.8b     // advance off_ver by 2 rows
        ushll           v4.8h,   v4.8b,   #2        // w_ver = weights[y], weights[y + 1] << 2

        add             v16.16b, v16.16b, v5.16b    // pred_ver row 0
        add             v17.16b, v17.16b, v5.16b    // pred_ver row 1
        add             v18.16b, v20.16b, v0.16b    // pred_hor row 1
        add             v19.16b, v21.16b, v0.16b    // pred_hor row 0

        usubl           v20.8h,  v6.8b,   v16.8b    // 2nd stage weighted correction toward above / left
        usubl           v21.8h,  v6.8b,   v17.8b
        usubl2          v22.8h,  v6.16b,  v16.16b
        usubl2          v23.8h,  v6.16b,  v17.16b
        usubl           v3.8h,   v27.8b,  v18.8b
        usubl           v25.8h,  v26.8b,  v19.8b
        usubl2          v27.8h,  v27.16b, v18.16b

        mul             v20.8h,  v20.8h,  v4.h[0]   // apply weights[y]
        usubl2          v26.8h,  v26.16b, v19.16b
        mul             v21.8h,  v21.8h,  v4.h[1]
        mul             v22.8h,  v22.8h,  v4.h[0]
        addhn           v20.8b,  v20.8h,  v24.8h
        mul             v23.8h,  v23.8h,  v4.h[1]
        addhn           v21.8b,  v21.8h,  v24.8h
        addhn2          v20.16b, v22.8h,  v24.8h
        mul             v3.8h,   v3.8h,   v28.8h    // apply weights[x+0..x+7]
        addhn2          v21.16b, v23.8h,  v24.8h
        mul             v25.8h,  v25.8h,  v28.8h
        mul             v27.8h,  v27.8h,  v29.8h    // apply weights[x+8..x+15]
        addhn           v3.8b,   v3.8h,   v24.8h
        mul             v26.8h,  v26.8h,  v29.8h
        addhn           v25.8b,  v25.8h,  v24.8h
        addhn2          v3.16b,  v27.8h,  v24.8h
        addhn2          v25.16b, v26.8h,  v24.8h

        subs            w7,  w7,  #2                // processed 2 rows
        add             v3.16b,  v3.16b,  v18.16b   // corrected pred_hor row 1
        add             v25.16b, v25.16b, v19.16b   // corrected pred_hor row 0
        add             v20.16b, v20.16b, v16.16b   // corrected pred_ver row 0
        add             v21.16b, v21.16b, v17.16b   // corrected pred_ver row 1

        urhadd          v3.16b,  v3.16b,  v20.16b   // final row 0,1 average
        urhadd          v25.16b, v25.16b, v21.16b

        str             q3,  [x6]
        str             q25, [x6, x1]
        add             x6,  x6,  x1,  lsl #1
        b.gt            16b

        sub             w3,  w3,  #16
        add             w8,  w8,  #16               // dst pointer += 16 bytes
        add             x0,  x0,  #16               // dst pointer += 16 bytes
        sub             v8.8h,   v8.8h,   v10.8h    // off_hor for next block, cols 0..7
        sub             v9.8h,   v9.8h,   v10.8h    // off_hor for next block, cols 8..15
        cbnz            w3,  161b

        ldp             d10, d11, [sp, #0x10]
        ldp             d8,  d9,  [sp], #0x20
        ret
endfunc

// void pal_pred_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                         const pixel *const pal, const uint8_t *idx,
//                         const int w, const int h);
function pal_pred_8bpc_neon, export=1
        ld1             {v0.8b}, [x2]
        clz             w9,  w4
        movrel          x6,  pal_pred_tbl
        sub             w9,  w9,  #25
        movi            v31.16b, #7
        ldrsw           x9,  [x6, x9, lsl #2]
        add             x2,  x0,  x1
        add             x6,  x6,  x9
        lsl             x1,  x1,  #1
        br              x6
40:
        AARCH64_VALID_JUMP_TARGET
4:
        ld1             {v1.8b}, [x3], #8
        subs            w5,  w5,  #4
        ushr            v3.8b,   v1.8b,   #4
        and             v2.8b,   v1.8b,   v31.8b
        zip1            v1.16b,  v2.16b,  v3.16b
        tbl             v1.16b, {v0.16b}, v1.16b
        st1             {v1.s}[0], [x0], x1
        st1             {v1.s}[1], [x2], x1
        st1             {v1.s}[2], [x0], x1
        st1             {v1.s}[3], [x2], x1
        b.gt            4b
        ret
80:
        AARCH64_VALID_JUMP_TARGET
8:
        ld1             {v1.16b}, [x3], #16
        ushr            v4.16b,  v1.16b,  #4
        and             v3.16b,  v1.16b,  v31.16b
        subs            w5,  w5,  #4
        zip1            v1.16b,  v3.16b,  v4.16b
        zip2            v2.16b,  v3.16b,  v4.16b
        tbl             v1.16b, {v0.16b}, v1.16b
        tbl             v2.16b, {v0.16b}, v2.16b
        st1             {v1.8b},   [x0], x1
        st1             {v1.d}[1], [x2], x1
        st1             {v2.8b},   [x0], x1
        st1             {v2.d}[1], [x2], x1
        b.gt            8b
        ret
160:
        AARCH64_VALID_JUMP_TARGET
16:
        ld1             {v16.16b, v17.16b}, [x3], #32
        and             v20.16b, v16.16b, v31.16b
        ushr            v21.16b, v16.16b, #4
        and             v22.16b, v17.16b, v31.16b
        ushr            v23.16b, v17.16b, #4
        subs            w5,  w5,  #4
        tbl             v16.16b, {v0.16b}, v20.16b
        tbl             v17.16b, {v0.16b}, v21.16b
        tbl             v18.16b, {v0.16b}, v22.16b
        tbl             v19.16b, {v0.16b}, v23.16b
        zip2            v21.16b, v16.16b, v17.16b
        st2             {v16.8b, v17.8b}, [x0], x1
        zip2            v23.16b, v18.16b, v19.16b
        st1             {v21.16b}, [x2], x1
        st2             {v18.8b, v19.8b}, [x0], x1
        st1             {v23.16b}, [x2], x1
        b.gt            16b
        ret
320:
        AARCH64_VALID_JUMP_TARGET
32:
        ld1             {v16.16b, v17.16b, v18.16b, v19.16b}, [x3], #64
        ushr            v21.16b, v16.16b, #4
        and             v20.16b, v16.16b, v31.16b
        ushr            v23.16b, v17.16b, #4
        and             v22.16b, v17.16b, v31.16b
        ushr            v25.16b, v18.16b, #4
        and             v24.16b, v18.16b, v31.16b
        ushr            v27.16b, v19.16b, #4
        and             v26.16b, v19.16b, v31.16b
        subs            w5,  w5,  #4
        tbl             v16.16b, {v0.16b}, v20.16b
        tbl             v17.16b, {v0.16b}, v21.16b
        tbl             v18.16b, {v0.16b}, v22.16b
        tbl             v19.16b, {v0.16b}, v23.16b
        tbl             v20.16b, {v0.16b}, v24.16b
        tbl             v21.16b, {v0.16b}, v25.16b
        st2             {v16.16b, v17.16b}, [x0], x1
        tbl             v22.16b, {v0.16b}, v26.16b
        st2             {v18.16b, v19.16b}, [x2], x1
        tbl             v23.16b, {v0.16b}, v27.16b
        st2             {v20.16b, v21.16b}, [x0], x1
        st2             {v22.16b, v23.16b}, [x2], x1
        b.gt            32b
        ret
640:
        AARCH64_VALID_JUMP_TARGET
        add             x4,  x0,  #32
        add             x6,  x2,  #32
64:
        ld1             {v16.16b, v17.16b, v18.16b, v19.16b}, [x3], #64
        ushr            v21.16b, v16.16b, #4
        and             v20.16b, v16.16b, v31.16b
        ushr            v23.16b, v17.16b, #4
        and             v22.16b, v17.16b, v31.16b
        ushr            v25.16b, v18.16b, #4
        and             v24.16b, v18.16b, v31.16b
        ushr            v27.16b, v19.16b, #4
        and             v26.16b, v19.16b, v31.16b
        subs            w5,  w5,  #2
        tbl             v20.16b, {v0.16b}, v20.16b
        tbl             v21.16b, {v0.16b}, v21.16b
        tbl             v22.16b, {v0.16b}, v22.16b
        tbl             v23.16b, {v0.16b}, v23.16b
        tbl             v24.16b, {v0.16b}, v24.16b
        tbl             v25.16b, {v0.16b}, v25.16b
        st2             {v20.16b, v21.16b}, [x0], x1
        tbl             v26.16b, {v0.16b}, v26.16b
        st2             {v22.16b, v23.16b}, [x4], x1
        tbl             v27.16b, {v0.16b}, v27.16b
        st2             {v24.16b, v25.16b}, [x2], x1
        st2             {v26.16b, v27.16b}, [x6], x1
        b.gt            64b
        ret
endfunc

jumptable pal_pred_tbl
        .word 640b - pal_pred_tbl
        .word 320b - pal_pred_tbl
        .word 160b - pal_pred_tbl
        .word 80b  - pal_pred_tbl
        .word 40b  - pal_pred_tbl
endjumptable

// void ipred_cfl_128_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                              const pixel *const topleft,
//                              const int width, const int height,
//                              const int16_t *ac, const int alpha);
function ipred_cfl_128_8bpc_neon, export=1
        clz             w9,  w3
        movrel          x7,  ipred_cfl_128_tbl
        sub             w9,  w9,  #26
        ldrsw           x9,  [x7, w9, uxtw #2]
        movi            v0.8h,   #128 // dc
        dup             v1.8h,   w6   // alpha
        add             x7,  x7,  x9
        add             x6,  x0,  x1
        lsl             x1,  x1,  #1
        br              x7
L(ipred_cfl_splat_w4):
        AARCH64_VALID_JUMP_TARGET
1:
        ld1             {v2.8h, v3.8h}, [x5], #32
        mul             v2.8h,   v2.8h,   v1.8h  // diff = ac * alpha
        mul             v3.8h,   v3.8h,   v1.8h
        cmlt            v4.8h,   v2.8h,   #0     // sign
        cmlt            v5.8h,   v3.8h,   #0
        add             v2.8h,   v2.8h,   v4.8h  // diff + sign
        add             v3.8h,   v3.8h,   v5.8h
        srshr           v2.8h,   v2.8h,   #6     // (diff + sign + 32) >> 6 = apply_sign()
        srshr           v3.8h,   v3.8h,   #6
        add             v2.8h,   v2.8h,   v0.8h  // dc + apply_sign()
        add             v3.8h,   v3.8h,   v0.8h
        sqxtun          v2.8b,   v2.8h           // iclip_pixel(dc + apply_sign())
        sqxtun          v3.8b,   v3.8h
        st1             {v2.s}[0],  [x0], x1
        st1             {v2.s}[1],  [x6], x1
        subs            w4,  w4,  #4
        st1             {v3.s}[0],  [x0], x1
        st1             {v3.s}[1],  [x6], x1
        b.gt            1b
        ret
L(ipred_cfl_splat_w8):
        AARCH64_VALID_JUMP_TARGET
1:
        ld1             {v2.8h, v3.8h, v4.8h, v5.8h}, [x5], #64
        mul             v2.8h,   v2.8h,   v1.8h  // diff = ac * alpha
        mul             v3.8h,   v3.8h,   v1.8h
        mul             v4.8h,   v4.8h,   v1.8h
        mul             v5.8h,   v5.8h,   v1.8h
        cmlt            v16.8h,  v2.8h,   #0     // sign
        cmlt            v17.8h,  v3.8h,   #0
        cmlt            v18.8h,  v4.8h,   #0
        cmlt            v19.8h,  v5.8h,   #0
        add             v2.8h,   v2.8h,   v16.8h // diff + sign
        add             v3.8h,   v3.8h,   v17.8h
        add             v4.8h,   v4.8h,   v18.8h
        add             v5.8h,   v5.8h,   v19.8h
        srshr           v2.8h,   v2.8h,   #6     // (diff + sign + 32) >> 6 = apply_sign()
        srshr           v3.8h,   v3.8h,   #6
        srshr           v4.8h,   v4.8h,   #6
        srshr           v5.8h,   v5.8h,   #6
        add             v2.8h,   v2.8h,   v0.8h  // dc + apply_sign()
        add             v3.8h,   v3.8h,   v0.8h
        add             v4.8h,   v4.8h,   v0.8h
        add             v5.8h,   v5.8h,   v0.8h
        sqxtun          v2.8b,   v2.8h           // iclip_pixel(dc + apply_sign())
        sqxtun          v3.8b,   v3.8h
        sqxtun          v4.8b,   v4.8h
        sqxtun          v5.8b,   v5.8h
        st1             {v2.8b},  [x0], x1
        st1             {v3.8b},  [x6], x1
        subs            w4,  w4,  #4
        st1             {v4.8b},  [x0], x1
        st1             {v5.8b},  [x6], x1
        b.gt            1b
        ret
L(ipred_cfl_splat_w16):
        AARCH64_VALID_JUMP_TARGET
        add             x7,  x5,  w3, uxtw #1
        sub             x1,  x1,  w3, uxtw
        mov             w9,  w3
1:
        ld1             {v2.8h, v3.8h}, [x5], #32
        ld1             {v4.8h, v5.8h}, [x7], #32
        mul             v2.8h,   v2.8h,   v1.8h  // diff = ac * alpha
        mul             v3.8h,   v3.8h,   v1.8h
        mul             v4.8h,   v4.8h,   v1.8h
        mul             v5.8h,   v5.8h,   v1.8h
        cmlt            v16.8h,  v2.8h,   #0     // sign
        cmlt            v17.8h,  v3.8h,   #0
        cmlt            v18.8h,  v4.8h,   #0
        cmlt            v19.8h,  v5.8h,   #0
        add             v2.8h,   v2.8h,   v16.8h // diff + sign
        add             v3.8h,   v3.8h,   v17.8h
        add             v4.8h,   v4.8h,   v18.8h
        add             v5.8h,   v5.8h,   v19.8h
        srshr           v2.8h,   v2.8h,   #6     // (diff + sign + 32) >> 6 = apply_sign()
        srshr           v3.8h,   v3.8h,   #6
        srshr           v4.8h,   v4.8h,   #6
        srshr           v5.8h,   v5.8h,   #6
        add             v2.8h,   v2.8h,   v0.8h  // dc + apply_sign()
        add             v3.8h,   v3.8h,   v0.8h
        add             v4.8h,   v4.8h,   v0.8h
        add             v5.8h,   v5.8h,   v0.8h
        sqxtun          v2.8b,   v2.8h           // iclip_pixel(dc + apply_sign())
        sqxtun          v3.8b,   v3.8h
        sqxtun          v4.8b,   v4.8h
        sqxtun          v5.8b,   v5.8h
        subs            w3,  w3,  #16
        st1             {v2.8b, v3.8b},  [x0], #16
        st1             {v4.8b, v5.8b},  [x6], #16
        b.gt            1b
        subs            w4,  w4,  #2
        add             x5,  x5,  w9, uxtw #1
        add             x7,  x7,  w9, uxtw #1
        add             x0,  x0,  x1
        add             x6,  x6,  x1
        mov             w3,  w9
        b.gt            1b
        ret
endfunc

jumptable ipred_cfl_128_tbl
ipred_cfl_splat_tbl:
        .word L(ipred_cfl_splat_w16) - ipred_cfl_128_tbl
        .word L(ipred_cfl_splat_w16) - ipred_cfl_128_tbl
        .word L(ipred_cfl_splat_w8)  - ipred_cfl_128_tbl
        .word L(ipred_cfl_splat_w4)  - ipred_cfl_128_tbl
endjumptable

// void ipred_cfl_top_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                              const pixel *const topleft,
//                              const int width, const int height,
//                              const int16_t *ac, const int alpha);
function ipred_cfl_top_8bpc_neon, export=1
        clz             w9,  w3
        movrel          x7,  ipred_cfl_top_tbl
        sub             w9,  w9,  #26
        ldrsw           x9,  [x7, w9, uxtw #2]
        dup             v1.8h,   w6   // alpha
        add             x2,  x2,  #1
        add             x7,  x7,  x9
        add             x6,  x0,  x1
        lsl             x1,  x1,  #1
        br              x7
4:
        AARCH64_VALID_JUMP_TARGET
        ld1r            {v0.2s},  [x2]
        uaddlv          h0,      v0.8b
        urshr           v0.4h,   v0.4h,   #3
        dup             v0.8h,   v0.h[0]
        b               L(ipred_cfl_splat_w4)
8:
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.8b},  [x2]
        uaddlv          h0,      v0.8b
        urshr           v0.4h,   v0.4h,   #3
        dup             v0.8h,   v0.h[0]
        b               L(ipred_cfl_splat_w8)
16:
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.16b}, [x2]
        uaddlv          h0,      v0.16b
        urshr           v0.4h,   v0.4h,   #4
        dup             v0.8h,   v0.h[0]
        b               L(ipred_cfl_splat_w16)
32:
        AARCH64_VALID_JUMP_TARGET
        ld1             {v2.16b, v3.16b}, [x2]
        uaddlv          h2,      v2.16b
        uaddlv          h3,      v3.16b
        add             v2.4h,   v2.4h,   v3.4h
        urshr           v2.4h,   v2.4h,   #5
        dup             v0.8h,   v2.h[0]
        b               L(ipred_cfl_splat_w16)
endfunc

jumptable ipred_cfl_top_tbl
        .word 32b - ipred_cfl_top_tbl
        .word 16b - ipred_cfl_top_tbl
        .word 8b  - ipred_cfl_top_tbl
        .word 4b  - ipred_cfl_top_tbl
endjumptable

// void ipred_cfl_left_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                               const pixel *const topleft,
//                               const int width, const int height,
//                               const int16_t *ac, const int alpha);
function ipred_cfl_left_8bpc_neon, export=1
        sub             x2,  x2,  w4, uxtw
        clz             w9,  w3
        clz             w8,  w4
        movrel          x10, ipred_cfl_splat_tbl
        movrel          x7,  ipred_cfl_left_tbl
        sub             w9,  w9,  #26
        sub             w8,  w8,  #26
        ldrsw           x9,  [x10, w9, uxtw #2]
        ldrsw           x8,  [x7,  w8, uxtw #2]
        dup             v1.8h,   w6   // alpha
        add             x9,  x10, x9
        add             x7,  x7,  x8
        add             x6,  x0,  x1
        lsl             x1,  x1,  #1
        br              x7

L(ipred_cfl_left_h4):
        AARCH64_VALID_JUMP_TARGET
        ld1r            {v0.2s},  [x2]
        uaddlv          h0,      v0.8b
        urshr           v0.4h,   v0.4h,   #3
        dup             v0.8h,   v0.h[0]
        br              x9

L(ipred_cfl_left_h8):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.8b},  [x2]
        uaddlv          h0,      v0.8b
        urshr           v0.4h,   v0.4h,   #3
        dup             v0.8h,   v0.h[0]
        br              x9

L(ipred_cfl_left_h16):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.16b}, [x2]
        uaddlv          h0,      v0.16b
        urshr           v0.4h,   v0.4h,   #4
        dup             v0.8h,   v0.h[0]
        br              x9

L(ipred_cfl_left_h32):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v2.16b, v3.16b}, [x2]
        uaddlv          h2,      v2.16b
        uaddlv          h3,      v3.16b
        add             v2.4h,   v2.4h,   v3.4h
        urshr           v2.4h,   v2.4h,   #5
        dup             v0.8h,   v2.h[0]
        br              x9
endfunc

jumptable ipred_cfl_left_tbl
        .word L(ipred_cfl_left_h32) - ipred_cfl_left_tbl
        .word L(ipred_cfl_left_h16) - ipred_cfl_left_tbl
        .word L(ipred_cfl_left_h8)  - ipred_cfl_left_tbl
        .word L(ipred_cfl_left_h4)  - ipred_cfl_left_tbl
endjumptable

// void ipred_cfl_8bpc_neon(pixel *dst, const ptrdiff_t stride,
//                          const pixel *const topleft,
//                          const int width, const int height,
//                          const int16_t *ac, const int alpha);
function ipred_cfl_8bpc_neon, export=1
        sub             x2,  x2,  w4, uxtw
        add             w8,  w3,  w4             // width + height
        dup             v1.8h,   w6              // alpha
        clz             w9,  w3
        clz             w6,  w4
        dup             v16.8h, w8               // width + height
        movrel          x7,  ipred_cfl_tbl
        rbit            w8,  w8                  // rbit(width + height)
        sub             w9,  w9,  #22            // 26 leading bits, minus table offset 4
        sub             w6,  w6,  #26
        clz             w8,  w8                  // ctz(width + height)
        ldrsw           x9,  [x7, w9, uxtw #2]
        ldrsw           x6,  [x7, w6, uxtw #2]
        neg             w8,  w8                  // -ctz(width + height)
        add             x9,  x7,  x9
        add             x7,  x7,  x6
        ushr            v16.8h,  v16.8h,  #1     // (width + height) >> 1
        dup             v17.8h,  w8              // -ctz(width + height)
        add             x6,  x0,  x1
        lsl             x1,  x1,  #1
        br              x7

L(ipred_cfl_h4):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.s}[0],  [x2], #4
        ins             v0.s[1], wzr
        add             x2,  x2,  #1
        uaddlv          h0,      v0.8b
        br              x9
L(ipred_cfl_w4):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v2.s}[0],  [x2]
        ins             v2.s[1], wzr
        add             v0.4h,   v0.4h,   v16.4h
        uaddlv          h2,      v2.8b
        cmp             w4,  #4
        add             v0.4h,   v0.4h,   v2.4h
        ushl            v0.4h,   v0.4h,   v17.4h
        b.eq            1f
        // h = 8/16
        mov             w16, #(0x3334/2)
        movk            w16, #(0x5556/2), lsl #16
        add             w17, w4,  w4  // w17 = 2*h = 16 or 32
        lsr             w16, w16, w17
        dup             v16.4h,  w16
        sqdmulh         v0.4h,   v0.4h,   v16.4h
1:
        dup             v0.8h,   v0.h[0]
        b               L(ipred_cfl_splat_w4)

L(ipred_cfl_h8):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.8b},  [x2], #8
        uaddlv          h0,      v0.8b
        add             x2,  x2,  #1
        br              x9
L(ipred_cfl_w8):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v2.8b},  [x2]
        add             v0.4h,   v0.4h,   v16.4h
        uaddlv          h2,      v2.8b
        cmp             w4,  #8
        add             v0.4h,   v0.4h,   v2.4h
        ushl            v0.4h,   v0.4h,   v17.4h
        b.eq            1f
        // h = 4/16/32
        cmp             w4,  #32
        mov             w16, #(0x3334/2)
        mov             w17, #(0x5556/2)
        csel            w16, w16, w17, eq
        dup             v16.4h,  w16
        sqdmulh         v0.4h,   v0.4h,   v16.4h
1:
        dup             v0.8h,   v0.h[0]
        b               L(ipred_cfl_splat_w8)

L(ipred_cfl_h16):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v0.16b}, [x2], #16
        uaddlv          h0,      v0.16b
        add             x2,  x2,  #1
        br              x9
L(ipred_cfl_w16):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v2.16b}, [x2]
        add             v0.4h,   v0.4h,   v16.4h
        uaddlv          h2,      v2.16b
        cmp             w4,  #16
        add             v0.4h,   v0.4h,   v2.4h
        ushl            v0.4h,   v0.4h,   v17.4h
        b.eq            1f
        // h = 4/8/32
        cmp             w4,  #4
        mov             w16, #(0x3334/2)
        mov             w17, #(0x5556/2)
        csel            w16, w16, w17, eq
        dup             v16.4h,  w16
        sqdmulh         v0.4h,   v0.4h,   v16.4h
1:
        dup             v0.8h,   v0.h[0]
        b               L(ipred_cfl_splat_w16)

L(ipred_cfl_h32):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v2.16b, v3.16b}, [x2], #32
        uaddlv          h2,      v2.16b
        uaddlv          h3,      v3.16b
        add             x2,  x2,  #1
        add             v0.4h,   v2.4h,   v3.4h
        br              x9
L(ipred_cfl_w32):
        AARCH64_VALID_JUMP_TARGET
        ld1             {v2.16b, v3.16b}, [x2]
        add             v0.4h,   v0.4h,   v16.4h
        uaddlv          h2,      v2.16b
        uaddlv          h3,      v3.16b
        cmp             w4,  #32
        add             v0.4h,   v0.4h,   v2.4h
        add             v0.4h,   v0.4h,   v3.4h
        ushl            v0.4h,   v0.4h,   v17.4h
        b.eq            1f
        // h = 8/16
        mov             w16, #(0x5556/2)
        movk            w16, #(0x3334/2), lsl #16
        add             w17, w4,  w4  // w17 = 2*h = 16 or 32
        lsr             w16, w16, w17
        dup             v16.4h,  w16
        sqdmulh         v0.4h,   v0.4h,   v16.4h
1:
        dup             v0.8h,   v0.h[0]
        b               L(ipred_cfl_splat_w16)
endfunc

jumptable ipred_cfl_tbl
        .word L(ipred_cfl_h32) - ipred_cfl_tbl
        .word L(ipred_cfl_h16) - ipred_cfl_tbl
        .word L(ipred_cfl_h8)  - ipred_cfl_tbl
        .word L(ipred_cfl_h4)  - ipred_cfl_tbl
        .word L(ipred_cfl_w32) - ipred_cfl_tbl
        .word L(ipred_cfl_w16) - ipred_cfl_tbl
        .word L(ipred_cfl_w8)  - ipred_cfl_tbl
        .word L(ipred_cfl_w4)  - ipred_cfl_tbl
endjumptable

// void cfl_ac_420_8bpc_neon(int16_t *const ac, const pixel *const ypx,
//                           const ptrdiff_t stride, const int w_pad,
//                           const int h_pad, const int cw, const int ch);
function ipred_cfl_ac_420_8bpc_neon, export=1
        clz             w8,  w5
        lsl             w4,  w4,  #2
        movrel          x7,  ipred_cfl_ac_420_tbl
        sub             w8,  w8,  #27
        ldrsw           x8,  [x7, w8, uxtw #2]
        movi            v16.8h,  #0
        movi            v17.8h,  #0
        movi            v18.8h,  #0
        movi            v19.8h,  #0
        add             x7,  x7,  x8
        sub             w8,  w6,  w4         // height - h_pad
        rbit            w9,  w5              // rbit(width)
        rbit            w10, w6              // rbit(height)
        clz             w9,  w9              // ctz(width)
        clz             w10, w10             // ctz(height)
        add             w9,  w9,  w10        // log2sz
        add             x10, x1,  x2
        dup             v31.4s,  w9
        lsl             x2,  x2,  #1
        neg             v31.4s,  v31.4s      // -log2sz
        br              x7

L(ipred_cfl_ac_420_w4):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and subsample input
        ld1             {v0.8b},   [x1],  x2
        ld1             {v1.8b},   [x10], x2
        ld1             {v0.d}[1], [x1],  x2
        ld1             {v1.d}[1], [x10], x2
        uaddlp          v0.8h,   v0.16b
        uaddlp          v1.8h,   v1.16b
        add             v0.8h,   v0.8h,   v1.8h
        shl             v0.8h,   v0.8h,   #1
        subs            w8,  w8,  #2
        st1             {v0.8h}, [x0], #16
        add             v16.8h,  v16.8h,  v0.8h
        b.gt            1b
        trn2            v1.2d,   v0.2d,   v0.2d
        trn2            v0.2d,   v0.2d,   v0.2d
L(ipred_cfl_ac_420_w4_hpad):
        cbz             w4,  3f
2:      // Vertical padding (h_pad > 0)
        subs            w4,  w4,  #4
        st1             {v0.8h, v1.8h}, [x0], #32
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        b.gt            2b
3:
        // Aggregate the sums
        add             v0.8h,   v16.8h,  v17.8h
        uaddlv          s0,  v0.8h                // sum
        sub             x0,  x0,  w6, uxtw #3
        urshl           v4.2s,   v0.2s,   v31.2s  // (sum + (1 << (log2sz - 1))) >>= log2sz
        dup             v4.8h,   v4.h[0]
6:      // Subtract dc from ac
        ld1             {v0.8h, v1.8h}, [x0]
        subs            w6,  w6,  #4
        sub             v0.8h,   v0.8h,   v4.8h
        sub             v1.8h,   v1.8h,   v4.8h
        st1             {v0.8h, v1.8h}, [x0], #32
        b.gt            6b
        ret

L(ipred_cfl_ac_420_w8):
        AARCH64_VALID_JUMP_TARGET
        cbnz            w3,  L(ipred_cfl_ac_420_w8_wpad)
1:      // Copy and subsample input, without padding
        ld1             {v0.16b}, [x1],  x2
        ld1             {v1.16b}, [x10], x2
        ld1             {v2.16b}, [x1],  x2
        uaddlp          v0.8h,   v0.16b
        ld1             {v3.16b}, [x10], x2
        uaddlp          v1.8h,   v1.16b
        uaddlp          v2.8h,   v2.16b
        uaddlp          v3.8h,   v3.16b
        add             v0.8h,   v0.8h,   v1.8h
        add             v2.8h,   v2.8h,   v3.8h
        shl             v0.8h,   v0.8h,   #1
        shl             v1.8h,   v2.8h,   #1
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h}, [x0], #32
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        b.gt            1b
        mov             v0.16b,  v1.16b
        b               L(ipred_cfl_ac_420_w8_hpad)

L(ipred_cfl_ac_420_w8_wpad):
1:      // Copy and subsample input, padding 4
        ld1             {v0.8b},   [x1],  x2
        ld1             {v1.8b},   [x10], x2
        ld1             {v0.d}[1], [x1],  x2
        ld1             {v1.d}[1], [x10], x2
        uaddlp          v0.8h,   v0.16b
        uaddlp          v1.8h,   v1.16b
        add             v0.8h,   v0.8h,   v1.8h
        shl             v0.8h,   v0.8h,   #1
        dup             v1.4h,   v0.h[3]
        dup             v3.4h,   v0.h[7]
        trn2            v2.2d,   v0.2d,   v0.2d
        subs            w8,  w8,  #2
        st1             {v0.4h, v1.4h, v2.4h, v3.4h}, [x0], #32
        add             v16.4h,  v16.4h,  v0.4h
        add             v17.4h,  v17.4h,  v1.4h
        add             v18.4h,  v18.4h,  v2.4h
        add             v19.4h,  v19.4h,  v3.4h
        b.gt            1b
        trn1            v0.2d,   v2.2d,   v3.2d
        trn1            v1.2d,   v2.2d,   v3.2d

L(ipred_cfl_ac_420_w8_hpad):
        cbz             w4,  3f
2:      // Vertical padding (h_pad > 0)
        subs            w4,  w4,  #4
        st1             {v0.8h, v1.8h}, [x0], #32
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        st1             {v0.8h, v1.8h}, [x0], #32
        add             v18.8h,  v18.8h,  v0.8h
        add             v19.8h,  v19.8h,  v1.8h
        b.gt            2b
3:

L(ipred_cfl_ac_420_w8_calc_subtract_dc):
        // Aggregate the sums
        add             v0.8h,   v16.8h,  v17.8h
        add             v2.8h,   v18.8h,  v19.8h
        uaddlp          v0.4s,   v0.8h
        uaddlp          v2.4s,   v2.8h
        add             v0.4s,   v0.4s,   v2.4s
        addv            s0,  v0.4s                // sum
        sub             x0,  x0,  w6, uxtw #4
        urshl           v4.2s,   v0.2s,   v31.2s  // (sum + (1 << (log2sz - 1))) >>= log2sz
        dup             v4.8h,   v4.h[0]
L(ipred_cfl_ac_420_w8_subtract_dc):
6:      // Subtract dc from ac
        ld1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0]
        subs            w6,  w6,  #4
        sub             v0.8h,   v0.8h,   v4.8h
        sub             v1.8h,   v1.8h,   v4.8h
        sub             v2.8h,   v2.8h,   v4.8h
        sub             v3.8h,   v3.8h,   v4.8h
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        b.gt            6b
        ret

L(ipred_cfl_ac_420_w16):
        AARCH64_VALID_JUMP_TARGET
        movrel          x7,  ipred_cfl_ac_420_w16_tbl
        ldrsw           x3,  [x7, w3, uxtw #2]
        add             x7,  x7,  x3
        br              x7

L(ipred_cfl_ac_420_w16_wpad0):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and subsample input, without padding
        ld1             {v0.16b, v1.16b}, [x1],  x2
        ld1             {v2.16b, v3.16b}, [x10], x2
        uaddlp          v0.8h,   v0.16b
        ld1             {v4.16b, v5.16b}, [x1],  x2
        uaddlp          v1.8h,   v1.16b
        ld1             {v6.16b, v7.16b}, [x10], x2
        uaddlp          v2.8h,   v2.16b
        uaddlp          v3.8h,   v3.16b
        uaddlp          v4.8h,   v4.16b
        uaddlp          v5.8h,   v5.16b
        uaddlp          v6.8h,   v6.16b
        uaddlp          v7.8h,   v7.16b
        add             v0.8h,   v0.8h,   v2.8h
        add             v1.8h,   v1.8h,   v3.8h
        add             v4.8h,   v4.8h,   v6.8h
        add             v5.8h,   v5.8h,   v7.8h
        shl             v0.8h,   v0.8h,   #1
        shl             v1.8h,   v1.8h,   #1
        shl             v2.8h,   v4.8h,   #1
        shl             v3.8h,   v5.8h,   #1
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            1b
        mov             v0.16b,  v2.16b
        mov             v1.16b,  v3.16b
        b               L(ipred_cfl_ac_420_w16_hpad)

L(ipred_cfl_ac_420_w16_wpad1):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and subsample input, padding 4
        ldr             d1,  [x1,  #16]
        ld1             {v0.16b}, [x1],  x2
        ldr             d3,  [x10, #16]
        ld1             {v2.16b}, [x10], x2
        uaddlp          v1.4h,   v1.8b
        ldr             d5,  [x1,  #16]
        uaddlp          v0.8h,   v0.16b
        ld1             {v4.16b}, [x1],  x2
        uaddlp          v3.4h,   v3.8b
        ldr             d7,  [x10, #16]
        uaddlp          v2.8h,   v2.16b
        ld1             {v6.16b}, [x10], x2
        uaddlp          v5.4h,   v5.8b
        uaddlp          v4.8h,   v4.16b
        uaddlp          v7.4h,   v7.8b
        uaddlp          v6.8h,   v6.16b
        add             v1.4h,   v1.4h,   v3.4h
        add             v0.8h,   v0.8h,   v2.8h
        add             v5.4h,   v5.4h,   v7.4h
        add             v4.8h,   v4.8h,   v6.8h
        shl             v1.4h,   v1.4h,   #1
        shl             v0.8h,   v0.8h,   #1
        shl             v3.4h,   v5.4h,   #1
        shl             v2.8h,   v4.8h,   #1
        dup             v4.4h,   v1.h[3]
        dup             v5.4h,   v3.h[3]
        trn1            v1.2d,   v1.2d,   v4.2d
        trn1            v3.2d,   v3.2d,   v5.2d
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            1b
        mov             v0.16b,  v2.16b
        mov             v1.16b,  v3.16b
        b               L(ipred_cfl_ac_420_w16_hpad)

L(ipred_cfl_ac_420_w16_wpad2):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and subsample input, padding 8
        ld1             {v0.16b}, [x1],  x2
        ld1             {v2.16b}, [x10], x2
        ld1             {v4.16b}, [x1],  x2
        uaddlp          v0.8h,   v0.16b
        ld1             {v6.16b}, [x10], x2
        uaddlp          v2.8h,   v2.16b
        uaddlp          v4.8h,   v4.16b
        uaddlp          v6.8h,   v6.16b
        add             v0.8h,   v0.8h,   v2.8h
        add             v4.8h,   v4.8h,   v6.8h
        shl             v0.8h,   v0.8h,   #1
        shl             v2.8h,   v4.8h,   #1
        dup             v1.8h,   v0.h[7]
        dup             v3.8h,   v2.h[7]
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            1b
        mov             v0.16b,  v2.16b
        mov             v1.16b,  v3.16b
        b               L(ipred_cfl_ac_420_w16_hpad)

L(ipred_cfl_ac_420_w16_wpad3):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and subsample input, padding 12
        ld1             {v0.8b}, [x1],  x2
        ld1             {v2.8b}, [x10], x2
        ld1             {v4.8b}, [x1],  x2
        uaddlp          v0.4h,   v0.8b
        ld1             {v6.8b}, [x10], x2
        uaddlp          v2.4h,   v2.8b
        uaddlp          v4.4h,   v4.8b
        uaddlp          v6.4h,   v6.8b
        add             v0.4h,   v0.4h,   v2.4h
        add             v4.4h,   v4.4h,   v6.4h
        shl             v0.4h,   v0.4h,   #1
        shl             v2.4h,   v4.4h,   #1
        dup             v1.8h,   v0.h[3]
        dup             v3.8h,   v2.h[3]
        trn1            v0.2d,   v0.2d,   v1.2d
        trn1            v2.2d,   v2.2d,   v3.2d
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            1b
        mov             v0.16b,  v2.16b
        mov             v1.16b,  v3.16b

L(ipred_cfl_ac_420_w16_hpad):
        cbz             w4,  3f
2:      // Vertical padding (h_pad > 0)
        subs            w4,  w4,  #4
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            2b
3:

        // Double the height and reuse the w8 summing/subtracting
        lsl             w6,  w6,  #1
        b               L(ipred_cfl_ac_420_w8_calc_subtract_dc)
endfunc

jumptable ipred_cfl_ac_420_tbl
        .word L(ipred_cfl_ac_420_w16) - ipred_cfl_ac_420_tbl
        .word L(ipred_cfl_ac_420_w8)  - ipred_cfl_ac_420_tbl
        .word L(ipred_cfl_ac_420_w4)  - ipred_cfl_ac_420_tbl
endjumptable

jumptable ipred_cfl_ac_420_w16_tbl
        .word L(ipred_cfl_ac_420_w16_wpad0) - ipred_cfl_ac_420_w16_tbl
        .word L(ipred_cfl_ac_420_w16_wpad1) - ipred_cfl_ac_420_w16_tbl
        .word L(ipred_cfl_ac_420_w16_wpad2) - ipred_cfl_ac_420_w16_tbl
        .word L(ipred_cfl_ac_420_w16_wpad3) - ipred_cfl_ac_420_w16_tbl
endjumptable

// void cfl_ac_422_8bpc_neon(int16_t *const ac, const pixel *const ypx,
//                           const ptrdiff_t stride, const int w_pad,
//                           const int h_pad, const int cw, const int ch);
function ipred_cfl_ac_422_8bpc_neon, export=1
        clz             w8,  w5
        lsl             w4,  w4,  #2
        movrel          x7,  ipred_cfl_ac_422_tbl
        sub             w8,  w8,  #27
        ldrsw           x8,  [x7, w8, uxtw #2]
        movi            v16.8h,  #0
        movi            v17.8h,  #0
        movi            v18.8h,  #0
        movi            v19.8h,  #0
        add             x7,  x7,  x8
        sub             w8,  w6,  w4         // height - h_pad
        rbit            w9,  w5              // rbit(width)
        rbit            w10, w6              // rbit(height)
        clz             w9,  w9              // ctz(width)
        clz             w10, w10             // ctz(height)
        add             w9,  w9,  w10        // log2sz
        add             x10, x1,  x2
        dup             v31.4s,  w9
        lsl             x2,  x2,  #1
        neg             v31.4s,  v31.4s      // -log2sz
        br              x7

L(ipred_cfl_ac_422_w4):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and subsample input
        ld1             {v0.8b},   [x1],  x2
        ld1             {v0.d}[1], [x10], x2
        ld1             {v1.8b},   [x1],  x2
        ld1             {v1.d}[1], [x10], x2
        uaddlp          v0.8h,   v0.16b
        uaddlp          v1.8h,   v1.16b
        shl             v0.8h,   v0.8h,   #2
        shl             v1.8h,   v1.8h,   #2
        subs            w8,  w8,  #4
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        st1             {v0.8h, v1.8h}, [x0], #32
        b.gt            1b
        trn2            v0.2d,   v1.2d,   v1.2d
        trn2            v1.2d,   v1.2d,   v1.2d
        b               L(ipred_cfl_ac_420_w4_hpad)

L(ipred_cfl_ac_422_w8):
        AARCH64_VALID_JUMP_TARGET
        cbnz            w3,  L(ipred_cfl_ac_422_w8_wpad)
1:      // Copy and subsample input, without padding
        ld1             {v0.16b}, [x1],  x2
        ld1             {v1.16b}, [x10], x2
        ld1             {v2.16b}, [x1],  x2
        uaddlp          v0.8h,   v0.16b
        ld1             {v3.16b}, [x10], x2
        uaddlp          v1.8h,   v1.16b
        uaddlp          v2.8h,   v2.16b
        uaddlp          v3.8h,   v3.16b
        shl             v0.8h,   v0.8h,   #2
        shl             v1.8h,   v1.8h,   #2
        shl             v2.8h,   v2.8h,   #2
        shl             v3.8h,   v3.8h,   #2
        subs            w8,  w8,  #4
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            1b
        mov             v0.16b,  v3.16b
        mov             v1.16b,  v3.16b
        b               L(ipred_cfl_ac_420_w8_hpad)

L(ipred_cfl_ac_422_w8_wpad):
1:      // Copy and subsample input, padding 4
        ld1             {v0.8b},   [x1],  x2
        ld1             {v0.d}[1], [x10], x2
        ld1             {v2.8b},   [x1],  x2
        ld1             {v2.d}[1], [x10], x2
        uaddlp          v0.8h,   v0.16b
        uaddlp          v2.8h,   v2.16b
        shl             v0.8h,   v0.8h,   #2
        shl             v2.8h,   v2.8h,   #2
        dup             v4.4h,   v0.h[3]
        dup             v5.8h,   v0.h[7]
        dup             v6.4h,   v2.h[3]
        dup             v7.8h,   v2.h[7]
        trn2            v1.2d,   v0.2d,   v5.2d
        trn1            v0.2d,   v0.2d,   v4.2d
        trn2            v3.2d,   v2.2d,   v7.2d
        trn1            v2.2d,   v2.2d,   v6.2d
        subs            w8,  w8,  #4
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            1b
        mov             v0.16b,  v3.16b
        mov             v1.16b,  v3.16b
        b               L(ipred_cfl_ac_420_w8_hpad)

L(ipred_cfl_ac_422_w16):
        AARCH64_VALID_JUMP_TARGET
        movrel          x7,  ipred_cfl_ac_422_w16_tbl
        ldrsw           x3,  [x7, w3, uxtw #2]
        add             x7,  x7,  x3
        br              x7

L(ipred_cfl_ac_422_w16_wpad0):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and subsample input, without padding
        ld1             {v0.16b, v1.16b}, [x1],  x2
        ld1             {v2.16b, v3.16b}, [x10], x2
        uaddlp          v0.8h,   v0.16b
        uaddlp          v1.8h,   v1.16b
        uaddlp          v2.8h,   v2.16b
        uaddlp          v3.8h,   v3.16b
        shl             v0.8h,   v0.8h,   #2
        shl             v1.8h,   v1.8h,   #2
        shl             v2.8h,   v2.8h,   #2
        shl             v3.8h,   v3.8h,   #2
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            1b
        mov             v0.16b,  v2.16b
        mov             v1.16b,  v3.16b
        b               L(ipred_cfl_ac_420_w16_hpad)

L(ipred_cfl_ac_422_w16_wpad1):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and subsample input, padding 4
        ldr             d1,  [x1,  #16]
        ld1             {v0.16b}, [x1],  x2
        ldr             d3,  [x10, #16]
        ld1             {v2.16b}, [x10], x2
        uaddlp          v1.4h,   v1.8b
        uaddlp          v0.8h,   v0.16b
        uaddlp          v3.4h,   v3.8b
        uaddlp          v2.8h,   v2.16b
        shl             v1.4h,   v1.4h,   #2
        shl             v0.8h,   v0.8h,   #2
        shl             v3.4h,   v3.4h,   #2
        shl             v2.8h,   v2.8h,   #2
        dup             v4.4h,   v1.h[3]
        dup             v5.4h,   v3.h[3]
        trn1            v1.2d,   v1.2d,   v4.2d
        trn1            v3.2d,   v3.2d,   v5.2d
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            1b
        mov             v0.16b,  v2.16b
        mov             v1.16b,  v3.16b
        b               L(ipred_cfl_ac_420_w16_hpad)

L(ipred_cfl_ac_422_w16_wpad2):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and subsample input, padding 8
        ld1             {v0.16b}, [x1],  x2
        ld1             {v2.16b}, [x10], x2
        uaddlp          v0.8h,   v0.16b
        uaddlp          v2.8h,   v2.16b
        shl             v0.8h,   v0.8h,   #2
        shl             v2.8h,   v2.8h,   #2
        dup             v1.8h,   v0.h[7]
        dup             v3.8h,   v2.h[7]
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            1b
        mov             v0.16b,  v2.16b
        mov             v1.16b,  v3.16b
        b               L(ipred_cfl_ac_420_w16_hpad)

L(ipred_cfl_ac_422_w16_wpad3):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and subsample input, padding 12
        ld1             {v0.8b}, [x1],  x2
        ld1             {v2.8b}, [x10], x2
        uaddlp          v0.4h,   v0.8b
        uaddlp          v2.4h,   v2.8b
        shl             v0.4h,   v0.4h,   #2
        shl             v2.4h,   v2.4h,   #2
        dup             v1.8h,   v0.h[3]
        dup             v3.8h,   v2.h[3]
        trn1            v0.2d,   v0.2d,   v1.2d
        trn1            v2.2d,   v2.2d,   v3.2d
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            1b
        mov             v0.16b,  v2.16b
        mov             v1.16b,  v3.16b
        b               L(ipred_cfl_ac_420_w16_hpad)
endfunc

jumptable ipred_cfl_ac_422_tbl
        .word L(ipred_cfl_ac_422_w16) - ipred_cfl_ac_422_tbl
        .word L(ipred_cfl_ac_422_w8) - ipred_cfl_ac_422_tbl
        .word L(ipred_cfl_ac_422_w4) - ipred_cfl_ac_422_tbl
endjumptable

jumptable ipred_cfl_ac_422_w16_tbl
        .word L(ipred_cfl_ac_422_w16_wpad0) - ipred_cfl_ac_422_w16_tbl
        .word L(ipred_cfl_ac_422_w16_wpad1) - ipred_cfl_ac_422_w16_tbl
        .word L(ipred_cfl_ac_422_w16_wpad2) - ipred_cfl_ac_422_w16_tbl
        .word L(ipred_cfl_ac_422_w16_wpad3) - ipred_cfl_ac_422_w16_tbl
endjumptable

// void cfl_ac_444_8bpc_neon(int16_t *const ac, const pixel *const ypx,
//                           const ptrdiff_t stride, const int w_pad,
//                           const int h_pad, const int cw, const int ch);
function ipred_cfl_ac_444_8bpc_neon, export=1
        clz             w8,  w5
        lsl             w4,  w4,  #2
        movrel          x7,  ipred_cfl_ac_444_tbl
        sub             w8,  w8,  #26
        ldrsw           x8,  [x7, w8, uxtw #2]
        movi            v16.8h,  #0
        movi            v17.8h,  #0
        movi            v18.8h,  #0
        movi            v19.8h,  #0
        add             x7,  x7,  x8
        sub             w8,  w6,  w4         // height - h_pad
        rbit            w9,  w5              // rbit(width)
        rbit            w10, w6              // rbit(height)
        clz             w9,  w9              // ctz(width)
        clz             w10, w10             // ctz(height)
        add             w9,  w9,  w10        // log2sz
        add             x10, x1,  x2
        dup             v31.4s,  w9
        lsl             x2,  x2,  #1
        neg             v31.4s,  v31.4s      // -log2sz
        br              x7

L(ipred_cfl_ac_444_w4):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and expand input
        ld1             {v0.s}[0], [x1],  x2
        ld1             {v0.s}[1], [x10], x2
        ld1             {v1.s}[0], [x1],  x2
        ld1             {v1.s}[1], [x10], x2
        ushll           v0.8h,   v0.8b,   #3
        ushll           v1.8h,   v1.8b,   #3
        subs            w8,  w8,  #4
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        st1             {v0.8h, v1.8h}, [x0], #32
        b.gt            1b
        trn2            v0.2d,   v1.2d,   v1.2d
        trn2            v1.2d,   v1.2d,   v1.2d
        b               L(ipred_cfl_ac_420_w4_hpad)

L(ipred_cfl_ac_444_w8):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and expand input
        ld1             {v0.8b}, [x1],  x2
        ld1             {v1.8b}, [x10], x2
        ld1             {v2.8b}, [x1],  x2
        ushll           v0.8h,   v0.8b,   #3
        ld1             {v3.8b}, [x10], x2
        ushll           v1.8h,   v1.8b,   #3
        ushll           v2.8h,   v2.8b,   #3
        ushll           v3.8h,   v3.8b,   #3
        subs            w8,  w8,  #4
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        b.gt            1b
        mov             v0.16b,  v3.16b
        mov             v1.16b,  v3.16b
        b               L(ipred_cfl_ac_420_w8_hpad)

L(ipred_cfl_ac_444_w16):
        AARCH64_VALID_JUMP_TARGET
        cbnz            w3,  L(ipred_cfl_ac_444_w16_wpad)
1:      // Copy and expand input, without padding
        ld1             {v0.16b}, [x1],  x2
        ld1             {v2.16b}, [x10], x2
        ld1             {v4.16b}, [x1],  x2
        ushll2          v1.8h,   v0.16b,  #3
        ushll           v0.8h,   v0.8b,   #3
        ld1             {v6.16b}, [x10], x2
        ushll2          v3.8h,   v2.16b,  #3
        ushll           v2.8h,   v2.8b,   #3
        ushll2          v5.8h,   v4.16b,  #3
        ushll           v4.8h,   v4.8b,   #3
        ushll2          v7.8h,   v6.16b,  #3
        ushll           v6.8h,   v6.8b,   #3
        subs            w8,  w8,  #4
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        st1             {v4.8h, v5.8h, v6.8h, v7.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v4.8h
        add             v17.8h,  v17.8h,  v5.8h
        add             v18.8h,  v18.8h,  v6.8h
        add             v19.8h,  v19.8h,  v7.8h
        b.gt            1b
        mov             v0.16b,  v6.16b
        mov             v1.16b,  v7.16b
        mov             v2.16b,  v6.16b
        mov             v3.16b,  v7.16b
        b               L(ipred_cfl_ac_420_w16_hpad)

L(ipred_cfl_ac_444_w16_wpad):
1:      // Copy and expand input, padding 8
        ld1             {v0.8b}, [x1],  x2
        ld1             {v2.8b}, [x10], x2
        ld1             {v4.8b}, [x1],  x2
        ld1             {v6.8b}, [x10], x2
        ushll           v0.8h,   v0.8b,   #3
        ushll           v2.8h,   v2.8b,   #3
        ushll           v4.8h,   v4.8b,   #3
        ushll           v6.8h,   v6.8b,   #3
        dup             v1.8h,   v0.h[7]
        dup             v3.8h,   v2.h[7]
        dup             v5.8h,   v4.h[7]
        dup             v7.8h,   v6.h[7]
        subs            w8,  w8,  #4
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        st1             {v4.8h, v5.8h, v6.8h, v7.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v4.8h
        add             v17.8h,  v17.8h,  v5.8h
        add             v18.8h,  v18.8h,  v6.8h
        add             v19.8h,  v19.8h,  v7.8h
        b.gt            1b
        mov             v0.16b,  v6.16b
        mov             v1.16b,  v7.16b
        mov             v2.16b,  v6.16b
        mov             v3.16b,  v7.16b
        b               L(ipred_cfl_ac_420_w16_hpad)

L(ipred_cfl_ac_444_w32):
        AARCH64_VALID_JUMP_TARGET
        movrel          x7,  ipred_cfl_ac_444_w32_tbl
        lsr             w3,  w3,  #1
        ldrsw           x3,  [x7, w3, uxtw #2]
        add             x7,  x7,  x3
        br              x7

L(ipred_cfl_ac_444_w32_wpad0):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and expand input, without padding
        ld1             {v2.16b, v3.16b}, [x1],  x2
        ld1             {v6.16b, v7.16b}, [x10], x2
        ushll           v0.8h,   v2.8b,   #3
        ushll2          v1.8h,   v2.16b,  #3
        ushll           v2.8h,   v3.8b,   #3
        ushll2          v3.8h,   v3.16b,  #3
        ushll           v4.8h,   v6.8b,   #3
        ushll2          v5.8h,   v6.16b,  #3
        ushll           v6.8h,   v7.8b,   #3
        ushll2          v7.8h,   v7.16b,  #3
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        st1             {v4.8h, v5.8h, v6.8h, v7.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v4.8h
        add             v17.8h,  v17.8h,  v5.8h
        add             v18.8h,  v18.8h,  v6.8h
        add             v19.8h,  v19.8h,  v7.8h
        b.gt            1b
        b               L(ipred_cfl_ac_444_w32_hpad)

L(ipred_cfl_ac_444_w32_wpad2):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and expand input, padding 8
        ldr             d2,  [x1,  #16]
        ld1             {v1.16b}, [x1],  x2
        ldr             d6,  [x10, #16]
        ld1             {v5.16b}, [x10], x2
        ushll           v2.8h,   v2.8b,   #3
        ushll           v0.8h,   v1.8b,   #3
        ushll2          v1.8h,   v1.16b,  #3
        ushll           v6.8h,   v6.8b,   #3
        ushll           v4.8h,   v5.8b,   #3
        ushll2          v5.8h,   v5.16b,  #3
        dup             v3.8h,   v2.h[7]
        dup             v7.8h,   v6.h[7]
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        st1             {v4.8h, v5.8h, v6.8h, v7.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v4.8h
        add             v17.8h,  v17.8h,  v5.8h
        add             v18.8h,  v18.8h,  v6.8h
        add             v19.8h,  v19.8h,  v7.8h
        b.gt            1b
        b               L(ipred_cfl_ac_444_w32_hpad)

L(ipred_cfl_ac_444_w32_wpad4):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and expand input, padding 16
        ld1             {v1.16b}, [x1],  x2
        ld1             {v5.16b}, [x10], x2
        ushll           v0.8h,   v1.8b,   #3
        ushll2          v1.8h,   v1.16b,  #3
        ushll           v4.8h,   v5.8b,   #3
        ushll2          v5.8h,   v5.16b,  #3
        dup             v2.8h,   v1.h[7]
        dup             v3.8h,   v1.h[7]
        dup             v6.8h,   v5.h[7]
        dup             v7.8h,   v5.h[7]
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        st1             {v4.8h, v5.8h, v6.8h, v7.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v4.8h
        add             v17.8h,  v17.8h,  v5.8h
        add             v18.8h,  v18.8h,  v6.8h
        add             v19.8h,  v19.8h,  v7.8h
        b.gt            1b
        b               L(ipred_cfl_ac_444_w32_hpad)

L(ipred_cfl_ac_444_w32_wpad6):
        AARCH64_VALID_JUMP_TARGET
1:      // Copy and expand input, padding 24
        ld1             {v0.8b}, [x1],  x2
        ld1             {v4.8b}, [x10], x2
        ushll           v0.8h,   v0.8b,   #3
        ushll           v4.8h,   v4.8b,   #3
        dup             v1.8h,   v0.h[7]
        dup             v2.8h,   v0.h[7]
        dup             v3.8h,   v0.h[7]
        dup             v5.8h,   v4.h[7]
        dup             v6.8h,   v4.h[7]
        dup             v7.8h,   v4.h[7]
        subs            w8,  w8,  #2
        st1             {v0.8h, v1.8h, v2.8h, v3.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v0.8h
        add             v17.8h,  v17.8h,  v1.8h
        add             v18.8h,  v18.8h,  v2.8h
        add             v19.8h,  v19.8h,  v3.8h
        st1             {v4.8h, v5.8h, v6.8h, v7.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v4.8h
        add             v17.8h,  v17.8h,  v5.8h
        add             v18.8h,  v18.8h,  v6.8h
        add             v19.8h,  v19.8h,  v7.8h
        b.gt            1b

L(ipred_cfl_ac_444_w32_hpad):
        cbz             w4,  3f
2:      // Vertical padding (h_pad > 0)
        subs            w4,  w4,  #2
        st1             {v4.8h, v5.8h, v6.8h, v7.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v4.8h
        add             v17.8h,  v17.8h,  v5.8h
        add             v18.8h,  v18.8h,  v6.8h
        add             v19.8h,  v19.8h,  v7.8h
        st1             {v4.8h, v5.8h, v6.8h, v7.8h}, [x0], #64
        add             v16.8h,  v16.8h,  v4.8h
        add             v17.8h,  v17.8h,  v5.8h
        add             v18.8h,  v18.8h,  v6.8h
        add             v19.8h,  v19.8h,  v7.8h
        b.gt            2b
3:

        // Quadruple the height and reuse the w8 subtracting
        lsl             w6,  w6,  #2
        // Aggregate the sums, with wider intermediates earlier than in
        // ipred_cfl_ac_420_w8_calc_subtract_dc.
        uaddlp          v0.4s,   v16.8h
        uaddlp          v1.4s,   v17.8h
        uaddlp          v2.4s,   v18.8h
        uaddlp          v3.4s,   v19.8h
        add             v0.4s,   v0.4s,   v1.4s
        add             v2.4s,   v2.4s,   v3.4s
        add             v0.4s,   v0.4s,   v2.4s
        addv            s0,  v0.4s                // sum
        sub             x0,  x0,  w6, uxtw #4
        urshl           v4.2s,   v0.2s,   v31.2s  // (sum + (1 << (log2sz - 1))) >>= log2sz
        dup             v4.8h,   v4.h[0]
        b               L(ipred_cfl_ac_420_w8_subtract_dc)
endfunc

jumptable ipred_cfl_ac_444_tbl
        .word L(ipred_cfl_ac_444_w32) - ipred_cfl_ac_444_tbl
        .word L(ipred_cfl_ac_444_w16) - ipred_cfl_ac_444_tbl
        .word L(ipred_cfl_ac_444_w8)  - ipred_cfl_ac_444_tbl
        .word L(ipred_cfl_ac_444_w4)  - ipred_cfl_ac_444_tbl
endjumptable

jumptable ipred_cfl_ac_444_w32_tbl
        .word L(ipred_cfl_ac_444_w32_wpad0) - ipred_cfl_ac_444_w32_tbl
        .word L(ipred_cfl_ac_444_w32_wpad2) - ipred_cfl_ac_444_w32_tbl
        .word L(ipred_cfl_ac_444_w32_wpad4) - ipred_cfl_ac_444_w32_tbl
        .word L(ipred_cfl_ac_444_w32_wpad6) - ipred_cfl_ac_444_w32_tbl
endjumptable
