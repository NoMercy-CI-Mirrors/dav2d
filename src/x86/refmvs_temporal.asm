; Copyright © 2026, VideoLAN and dav2d authors
; Copyright © 2026, Two Orioles, LLC
; All rights reserved.
;
; Redistribution and use in source and binary forms, with or without
; modification, are permitted provided that the following conditions are met:
;
; 1. Redistributions of source code must retain the above copyright notice, this
;    list of conditions and the following disclaimer.
;
; 2. Redistributions in binary form must reproduce the above copyright notice,
;    this list of conditions and the following disclaimer in the documentation
;    and/or other materials provided with the distribution.
;
; THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
; ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
; WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
; DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR
; ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
; (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
; ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
; (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
; SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

%include "config.asm"
%include "ext/x86/x86inc.asm"

SECTION_RODATA 32

pd_div_mult: dd    0, 16384, 8192, 5461, 4096, 3276, 2730, 2340
             dd 2048,  1820, 1638, 1489, 1365, 1260, 1170, 1092
             dd 1024,   963,  910,  862,  819,  780,  744,  712
             dd  682,   655,  630,  606,  585,  564,  546,  528

msk_A: times 2 db  0, -1, -1, -1
       times 2 db  8, -1, -1, -1
       times 2 db  4, -1, -1, -1
       times 2 db 12, -1, -1, -1
msk_B: times 2 db  2, -1, -1, -1
       times 2 db 10, -1, -1, -1
       times 2 db  6, -1, -1, -1
       times 2 db 14, -1, -1, -1
msk_C: db 0, 0, 2, 2, 4, 4, 6, 6, 8, 8, 10, 10, 12, 12, 14, 14

pw_div: dw 16384, 8192, 85 << 6, 4096
pb_0to7: db 0, 1, 2, 3, 4, 5, 6, 7
pb_02460246: db 0, 2, 4, 6, 0, 2, 4, 6
pb_13571357: db 1, 3, 5, 7, 1, 3, 5, 7
pb_3b5d7f9x: db 3, 11, 5, 13, 7, 15, 9, -1
pb_082a4c6e: db 0, 8, 2, 10, 4, 12, 6, 14
pb_06012345: db 0, 6, 0, 1, 2, 3, 4, 5
pb_23456717: db 2, 3, 4, 5, 6, 7, 1, 7
pb_04060123: db 0, 4, 0, 6, 0, 1, 2, 3
pb_7x0_m1: times 7 db 0
           db -1

pd_32768: dd 32768
pw_m32768: times 2 dw -32768
pw_mv_invalid: dw 0x2000, 0
pb_2: times 4 db 2
pb_128: times 4 db 0x80
pb_2_3: times 2 db 2, 3
pb_6_7: times 2 db 6, 7
pw_8: times 2 dw 8
pw_2047: times 2 dw 2047
pw_m2047: times 2 dw -2047
pd_m128: dd -128
pd_1: dd 1
pd_8: dd 8
pd_16: dd 16
pd_31: dd 31
pd_128: dd 128
pd_255: dd 255
pd_2047: dd 2047
pd_8192: dd 8192
pd_0x7fff: dd 0x7fff

; the -1 is a magical value required to detect sum_n=0
pw_neg_idiv_plus_32768: dw -1, -32768, 0, 10923, 16384, 19661

pb_shr: times 2 db 0
pb_shl: db 1, 2, 3, 4, 5, 6, 7, 7

SECTION .text

%define m(x) mangle(private_prefix %+ _ %+ x %+ SUFFIX)

INIT_YMM avx2
cglobal tip_projection, 4, 10, 10, 32 * 4, rp, stride, col_start8, col_end8, \
                                           h8, tmvp_sample_step, tip_delta
    vpbroadcastd             m6, tip_deltam
    vpbroadcastb            xm8, xm6
    pmaddwd                  m0, m6, [pd_div_mult+0*32]
    pmaddwd                  m1, m6, [pd_div_mult+1*32]
    pmaddwd                  m2, m6, [pd_div_mult+2*32]
    pmaddwd                  m3, m6, [pd_div_mult+3*32]
    mova             [rsp+0*32], m0
    mova             [rsp+1*32], m1
    mova             [rsp+2*32], m2
    mova             [rsp+3*32], m3
    vpbroadcastd             m7, [pw_8]
    vpbroadcastd             m9, [pw_mv_invalid]
    vpbroadcastd             m6, [pw_m2047]
    movifnidn               h8d, h8m
    lea                 strideq, [strideq*5]
    cmp dword tmvp_sample_stepm, 1
    je .sample_step_1
    mov                     r6m, r11
    mov                      r8, rsp
    DEFINE_ARGS rp, stride, x, col_end8, hb, h
    ; fall-through to .sample_step_2. Here, we are sure that sbsz8 is 16 or 32,
    ; and therefore that col/row_start8 are at least 16-aligned
.ss2_xloop:
    mov                     r6d, xd
    mov                     r7d, xd
    and                     r6d, ~31
    and                     r7d, 31
    lea                      r6, [r6*5]
    add                      r6, rpq

    mov                      hd, hbd
.ss2_yloop:
    call .load_row_ss2
    pmulld                   m0, m2                 ; mv.x/y *= div_mult[den] * num
    pmulld                   m1, m3
    psrad                    m2, 31                 ; mv.x/y < 0
    psrad                    m3, 31
    paddd                    m0, m2                 ; -= mv.x/y < 0
    paddd                    m1, m3
    REPX        {psrad   x, 10}, m0, m1             ; mv.x/y >>= 10
    packssdw                 m0, m1                 ; this clamps to +(2048<<4)-1
    paddsw                   m0, m7                 ; mv.x/y += 8
    psraw                    m0, 4                  ; mv.x/y >>= 4
    pmaxsw                   m0, m6                 ; clamp to -2047
    pcmpeqd                  m4, m9                 ; mv.y == INVALID_MV
    vpblendvb                m0, m9, m4             ; if in_mv.y == INVALID_MV:
                                                    ;     out_mv.y = INVALID_MV
    ; write garbage in odd entries. this is OK since they're unused, and will
    ; later be filled by fill_gap_proj()
    mova         [r6+32*0+r7*4], m0                 ; rp_proj_ptr->mv[pos] =
                                                    ;     dav2d_mv_projection()
    psrldq                   m0, 4
    mova         [r6+32*1+r7*4], m0
    mova           [r6+32*4+r7], xm8                ; rp_proj_ptr->ref[pos] =
                                                    ;     tip_delta
    lea                      r6, [r6+strideq*2]
    sub                      hd, 2
    jg .ss2_yloop
    add                      xd, 16
    cmp                      xd, col_end8d
    jl .ss2_xloop
    mov                     r11, r6m
    RET
.load_row_ss2:
    ; why no gatherdq? because it's 3x as slow :(
    mova                     m4, [r6+32*0+r7*4]     ; mv.x/y = rp_proj_ptr->mv[pos]
    vpblendd                 m4, [r6+32*1+r7*4-4], 10101010b
    movzx                   r9d, byte [r6+32*4+r7+0]
    movzx                  r11d, byte [r6+32*4+r7+2]
    vpbroadcastd            xm0, [r8+r9*4]
    vpbroadcastd            xm1, [r8+r11*4]
    movzx                   r9d, byte [r6+32*4+r7+8]
    movzx                  r11d, byte [r6+32*4+r7+10]
    vpbroadcastd            xm2, [r8+r9*4]
    vpbroadcastd            xm3, [r8+r11*4]
    vpblendd                xm0, xm2, 1100b
    vpblendd                xm1, xm3, 1100b
    movzx                   r9d, byte [r6+32*4+r7+4]
    movzx                  r11d, byte [r6+32*4+r7+6]
    vpbroadcastd             m2, [r8+r9*4]
    vpbroadcastd             m3, [r8+r11*4]
    vpblendd                 m0, m2, 110000b
    vpblendd                 m1, m3, 110000b
    movzx                   r9d, byte [r6+32*4+r7+12]
    movzx                  r11d, byte [r6+32*4+r7+14]
    vpbroadcastd             m2, [r8+r9*4]
    vpbroadcastd             m3, [r8+r11*4]
    vpblendd                 m0, m2, 11000000b
    vpblendd                 m1, m3, 11000000b
    psraw                    m3, m4, 15
    punpcklwd                m2, m4, m3
    punpckhwd                m3, m4, m3
    ret
.sample_step_1:
    ; col/row_start8 are 8-aligned
.ss1_xloop:
    mov                     r6d, xd
    mov                     r7d, xd
    and                     r6d, ~31
    and                     r7d, 31
    lea                      r6, [r6*5]
    add                      r6, rpq

    mov                      hd, hbd
.ss1_yloop:
    ; why no gatherdq? because it's 3x as slow :(
    mova                     m4, [r6+32*0+r7*4]     ; mv.x/y = rp_proj_ptr->mv[pos]
    movzx                   r8d, byte [r6+32*4+r7+0]
    movzx                   r9d, byte [r6+32*4+r7+2]
    vpbroadcastd            xm0, [rsp+r8*4]
    vpbroadcastd            xm1, [rsp+r9*4]
    movzx                   r8d, byte [r6+32*4+r7+1]
    movzx                   r9d, byte [r6+32*4+r7+3]
    vpbroadcastd            xm2, [rsp+r8*4]
    vpbroadcastd            xm3, [rsp+r9*4]
    vpblendd                xm0, xm2, 1100b
    vpblendd                xm1, xm3, 1100b
    movzx                   r8d, byte [r6+32*4+r7+4]
    movzx                   r9d, byte [r6+32*4+r7+6]
    vpbroadcastd             m2, [rsp+r8*4]
    vpbroadcastd             m3, [rsp+r9*4]
    vpblendd                 m0, m2, 110000b
    vpblendd                 m1, m3, 110000b
    movzx                   r8d, byte [r6+32*4+r7+5]
    movzx                   r9d, byte [r6+32*4+r7+7]
    vpbroadcastd             m2, [rsp+r8*4]
    vpbroadcastd             m3, [rsp+r9*4]
    vpblendd                 m0, m2, 11000000b
    vpblendd                 m1, m3, 11000000b
    psraw                    m3, m4, 15
    punpcklwd                m2, m4, m3
    punpckhwd                m3, m4, m3
    pmulld                   m0, m2                 ; mv.x/y *= div_mult[den] * den
    pmulld                   m1, m3
    psrad                    m2, 31                 ; mv.x/y < 0
    psrad                    m3, 31
    paddd                    m0, m2                 ; -= mv.x/y < 0
    paddd                    m1, m3
    REPX        {psrad   x, 10}, m0, m1             ; mv.x/y >>= 10
    packssdw                 m0, m1                 ; this clamps to +(2048<<4)-1
    paddsw                   m0, m7                 ; mv.x/y += 8
    psraw                    m0, 4                  ; mv.x/y >>= 4
    pmaxsw                   m0, m6                 ; clamp to -2047
    pcmpeqd                  m4, m9                 ; mv.y == INVALID_MV
    vpblendvb                m0, m9, m4             ; if in_mv.y == INVALID_MV:
                                                    ;     out_mv.y = INVALID_MV
    mova         [r6+32*0+r7*4], m0                 ; rp_proj_ptr->mv[pos] =
                                                    ;     dav2d_mv_projection()
    movq           [r6+32*4+r7], xm8                ; rp_proj_ptr->ref[pos] =
                                                    ;     tip_delta
    add                      r6, strideq
    dec                      hd
    jg .ss1_yloop
    add                      xd, 8
    cmp                      xd, col_end8d
    jl .ss1_xloop
    RET

INIT_YMM avx2
cglobal tip_fill_holes, 4, 9, 14, rp, stride, col_start8, col_end8, \
                                  h8, tmvp_sample_step
    vpbroadcastd             m6, [pw_mv_invalid]
    movd                    xm8, col_end8d
    vpbroadcastd             m8, xm8
    movifnidn               h8d, h8m
    lea                 strideq, [strideq*5]
    cmp dword tmvp_sample_stepm, 1
    je .sample_step_1
    pmovzxbd                 m0, [pb_082a4c6e]
    vpbroadcastd             m1, [pd_16]
    psubd                    m8, m0
    psubd                    m9, m8, m1
    pmovzxbd                m11, [pb_06012345]
    pmovzxbd                m12, [pb_23456717]
    pmovzxbd                 m7, [pb_04060123]
    DEFINE_ARGS rp, stride, x, col_end8, h8, y
    ; fall-through to .sample_step_2. Here, we are sure that sbsz8 is 16 or 32,
    ; and therefore that col/row_start8 are at least 16-aligned. We can also
    ; guarantee that mfmv_sbsz8=16.
.ss2_xloop:
    movd                   xm10, xd
    vpbroadcastd            m10, xm10
    mov                     r6d, xd
    mov                     r7d, xd
    and                     r6d, ~31
    and                     r7d, 31
    lea                      r6, [r6*5]
    add                      r6, rpq
    pcmpgtd                 m13, m8, m10
    pcmpgtd                 m10, m9, m10            ; x+[0..30] < col_end8
    xor                      yd, yd

    ; deal with situation where we are unaligned or overhang
    ; in that case, do single-lane
    test                     xd, 31
    jnz .ss2_half
    lea                     r8d, [col_end8d-16]
    sub                     r8d, xd
    jle .ss2_half

.ss2_yloop:
    ; FIXME ideally, we can prevent this load by re-using the load from the
    ; previous loop iteration
    mova                     m0, [r6+mmsize*0+r7*4]
    mova                     m1, [r6+mmsize*2+r7*4]
    vpblendd                 m0, [r6+mmsize*1+r7*4-4], 10101010b
    vpblendd                 m1, [r6+mmsize*3+r7*4-4], 10101010b
    vpblendvb                m0, m6, m0, m13
    vpblendvb                m1, m6, m1, m10

    vpermd                   m2, m11, m0            ; right-shift-by-one
    vpermd                   m3, m11, m1
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    pcmpeqd                  m5, m1, m6
    vpblendvb                m0, m2, m4             ; if right_mv == invalid:
    vpblendvb                m1, m3, m5             ;     right_mv = cur_mv

    vpermd                   m2, m7, m0             ; right-shift-by-two
    vpermd                   m3, m7, m1
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    pcmpeqd                  m5, m1, m6
    vpblendvb                m0, m2, m4             ; if right2_mv == invalid:
    vpblendvb                m1, m3, m5             ;     right2_mv = cur_mv

    pshufd                   m2, m0, q2200          ; right-shift-by-four
    pshufd                   m3, m1, q2200
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    pcmpeqd                  m5, m1, m6
    vpblendvb                m0, m2, m4             ; if right4_mv == invalid:
    vpblendvb                m1, m3, m5             ;     right4_mv = cur_mv

    test                     yd, 15
    jz .skip_top_ss2
    mova                     m2, [r8+mmsize*0+r7*4]
    mova                     m3, [r8+mmsize*2+r7*4]
    vpblendd                 m2, [r8+mmsize*1+r7*4-4], 10101010b
    vpblendd                 m3, [r8+mmsize*3+r7*4-4], 10101010b
    pcmpeqd                  m4, m2, m6             ; is mv invalid
    pcmpeqd                  m5, m3, m6
    vpblendvb                m2, m0, m4             ; if top_mv == invalid:
    vpblendvb                m3, m1, m5             ;     top_mv = cur_mv
    mova     [r8+mmsize*0+r7*4], m2                 ; rp_proj_ptr->mv[pos] =
    mova     [r8+mmsize*2+r7*4], m3                 ;     out_mv
    REPX          {psrlq x, 32}, m2, m3
    mova     [r8+mmsize*1+r7*4], m2
    mova     [r8+mmsize*3+r7*4], m3
.skip_top_ss2:
    mov                      r8, r6                 ; top pointer for next iter
    lea                      r6, [r6+strideq*2]
    add                      yd, 2
    test                     yd, 15
    jz .skip_bottom_ss2
    mova                     m2, [r6+mmsize*0+r7*4]
    mova                     m3, [r6+mmsize*2+r7*4]
    vpblendd                 m2, [r6+mmsize*1+r7*4-4], 10101010b
    vpblendd                 m3, [r6+mmsize*3+r7*4-4], 10101010b
    pcmpeqd                  m4, m2, m6             ; is mv invalid
    pcmpeqd                  m5, m3, m6
    vpblendvb                m2, m0, m4             ; if bottom_mv == invalid:
    vpblendvb                m3, m1, m5             ;     bottom_mv = cur_mv
    mova     [r6+mmsize*0+r7*4], m2                 ; rp_proj_ptr->mv[pos] =
    mova     [r6+mmsize*2+r7*4], m3                 ;     out_mv
    REPX          {psrlq x, 32}, m2, m3
    mova     [r6+mmsize*1+r7*4], m2
    mova     [r6+mmsize*3+r7*4], m3
.skip_bottom_ss2:
    vpermd                   m2, m12, m0            ; left-shift-by-one-mv
    vpermd                   m3, m12, m1
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    pcmpeqd                  m5, m1, m6
    vpblendvb                m0, m2, m4             ; if left_mv == invalid:
    vpblendvb                m1, m3, m5             ;     left_mv = cur_mv
    ; it may be possible to prevent this store in some situations, since we
    ; will re-store it ("top") in the next iteration, unless we're crossing
    ; a mfmv_sbsz8 boundary
    mova     [r8+mmsize*0+r7*4], m0                 ; rp_proj_ptr->mv[pos] =
    mova     [r8+mmsize*2+r7*4], m1                 ;     out_mv
    REPX          {psrlq x, 32}, m0, m1
    mova     [r8+mmsize*1+r7*4], m0
    mova     [r8+mmsize*3+r7*4], m1
    cmp                      yd, h8d
    jl .ss2_yloop
    add                      xd, mmsize
    cmp                      xd, col_end8d
    jl .ss2_xloop
    RET

.ss2_half:
.ss2_yloop_half:
    ; FIXME ideally, we can prevent this load by re-using the load from the
    ; previous loop iteration
    mova                     m0, [r6+mmsize*0+r7*4]
    vpblendd                 m0, [r6+mmsize*1+r7*4-4], 10101010b
    vpblendvb                m0, m6, m0, m13

    vpermd                   m2, m11, m0            ; right-shift-by-one
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    vpblendvb                m0, m2, m4             ; if right_mv == invalid:
                                                    ;     right_mv = cur_mv
    vpermd                   m2, m7, m0             ; right-shift-by-two
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    vpblendvb                m0, m2, m4             ; if right2_mv == invalid:
                                                    ;     right2_mv = cur_mv
    pshufd                   m2, m0, q2200          ; right-shift-by-four
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    vpblendvb                m0, m2, m4             ; if right4_mv == invalid:
                                                    ;     right4_mv = cur_mv
    test                     yd, 15
    jz .skip_top_ss2_half
    mova                     m2, [r8+mmsize*0+r7*4]
    vpblendd                 m2, [r8+mmsize*1+r7*4-4], 10101010b
    pcmpeqd                  m4, m2, m6             ; is mv invalid
    vpblendvb                m2, m0, m4             ; if top_mv == invalid:
                                                    ;     top_mv = cur_mv
    mova     [r8+mmsize*0+r7*4], m2                 ; rp_proj_ptr->mv[pos] =
                                                    ;     out_mv
    psrlq                    m2, 32
    mova     [r8+mmsize*1+r7*4], m2
.skip_top_ss2_half:
    mov                      r8, r6                 ; top pointer for next iter
    lea                      r6, [r6+strideq*2]
    add                      yd, 2
    test                     yd, 15
    jz .skip_bottom_ss2_half
    mova                     m2, [r6+mmsize*0+r7*4]
    vpblendd                 m2, [r6+mmsize*1+r7*4-4], 10101010b
    pcmpeqd                  m4, m2, m6             ; is mv invalid
    vpblendvb                m2, m0, m4             ; if bottom_mv == invalid:
                                                    ;     bottom_mv = cur_mv
    mova     [r6+mmsize*0+r7*4], m2                 ; rp_proj_ptr->mv[pos] =
                                                    ;     out_mv
    psrlq                    m2, 32
    mova     [r6+mmsize*1+r7*4], m2
.skip_bottom_ss2_half:
    vpermd                   m2, m12, m0            ; left-shift-by-one-mv
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    vpblendvb                m0, m2, m4             ; if left_mv == invalid:
                                                    ;     left_mv = cur_mv
    ; it may be possible to prevent this store in some situations, since we
    ; will re-store it ("top") in the next iteration, unless we're crossing
    ; a mfmv_sbsz8 boundary
    mova     [r8+mmsize*0+r7*4], m0                 ; rp_proj_ptr->mv[pos] =
                                                    ;     out_mv
    psrlq                    m0, 32
    mova     [r8+mmsize*1+r7*4], m0
    cmp                      yd, h8d
    jl .ss2_yloop_half
    add                      xd, mmsize/2
    cmp                      xd, col_end8d
    jl .ss2_xloop
    RET

.sample_step_1:
    pmovzxbd                 m0, [pb_0to7]
    vpbroadcastd             m1, [pd_8]
    psubd                    m8, m0
    psubd                    m9, m8, m1
    pmovzxbd                m11, [pb_shr]
    pmovzxbd                m12, [pb_shl]
    ; col/row_start8 are 8-aligned. mfmv_sbsz8=8.
.ss1_xloop:
    movd                   xm10, xd
    vpbroadcastd            m10, xm10
    mov                     r6d, xd
    mov                     r7d, xd
    and                     r6d, ~31
    and                     r7d, 31
    lea                      r6, [r6*5]
    add                      r6, rpq
    pcmpgtd                 m13, m8, m10
    pcmpgtd                 m10, m9, m10            ; x+[0..15] < col_end8
    xor                      yd, yd

    ; deal with situation where we are unaligned or overhang
    ; in that case, do single-lane
    ; FIXME this could - instead of single-lane - do single instructions
    ; instead of pairs
    test                     xd, 15
    jnz .ss1_half
    lea                     r8d, [col_end8d-8]
    sub                     r8d, xd
    jle .ss1_half

.ss1_yloop:
    ; FIXME ideally, we can prevent this load by re-using the load from the
    ; previous loop iteration
    vpblendvb                m0, m6, [r6+mmsize*0+r7*4], m13
    vpblendvb                m1, m6, [r6+mmsize*1+r7*4], m10

    vpermd                   m2, m11, m0            ; right-shift-by-one
    vpermd                   m3, m11, m1
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    pcmpeqd                  m5, m1, m6
    vpblendvb                m0, m2, m4             ; if right_mv == invalid:
    vpblendvb                m1, m3, m5             ;     right_mv = cur_mv

    vpermq                   m2, m0, q2100          ; right-shift-by-two
    vpermq                   m3, m1, q2100
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    pcmpeqd                  m5, m1, m6
    vpblendvb                m0, m2, m4             ; if right2_mv == invalid:
    vpblendvb                m1, m3, m5             ;     right2_mv = cur_mv

    vinserti128              m2, m0, xm0, 1         ; right-shift-by-four
    vinserti128              m3, m1, xm1, 1
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    pcmpeqd                  m5, m1, m6
    vpblendvb                m0, m2, m4             ; if right4_mv == invalid:
    vpblendvb                m1, m3, m5             ;     right4_mv = cur_mv

    test                     yd, 7
    jz .skip_top_ss1
    mova                     m2, [r8+mmsize*0+r7*4]
    mova                     m3, [r8+mmsize*1+r7*4]
    pcmpeqd                  m4, m2, m6             ; is mv invalid
    pcmpeqd                  m5, m3, m6
    vpblendvb                m2, m0, m4             ; if top_mv == invalid:
    vpblendvb                m3, m1, m5             ;     top_mv = cur_mv
    mova     [r8+mmsize*0+r7*4], m2                 ; rp_proj_ptr->mv[pos] =
    mova     [r8+mmsize*1+r7*4], m3                 ;     out_mv
.skip_top_ss1:
    mov                      r8, r6                 ; top pointer for next iter
    add                      r6, strideq
    inc                      yd
    test                     yd, 7
    jz .skip_bottom_ss1
    mova                     m2, [r6+mmsize*0+r7*4]
    mova                     m3, [r6+mmsize*1+r7*4]
    pcmpeqd                  m4, m2, m6             ; is mv invalid
    pcmpeqd                  m5, m3, m6
    vpblendvb                m2, m0, m4             ; if bottom_mv == invalid:
    vpblendvb                m3, m1, m5             ;     bottom_mv = cur_mv
    mova     [r6+mmsize*0+r7*4], m2                 ; rp_proj_ptr->mv[pos] =
    mova     [r6+mmsize*1+r7*4], m3                 ;     out_mv
.skip_bottom_ss1:
    vpermd                   m2, m12, m0            ; left-shift-by-one-mv
    vpermd                   m3, m12, m1
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    pcmpeqd                  m5, m1, m6
    vpblendvb                m0, m2, m4             ; if left_mv == invalid:
    vpblendvb                m1, m3, m5             ;     left_mv = cur_mv
    ; it may be possible to prevent this store in some situations, since we
    ; will re-store it ("top") in the next iteration, unless we're crossing
    ; a mfmv_sbsz8 boundary
    mova     [r8+mmsize*0+r7*4], m0                 ; rp_proj_ptr->mv[pos] =
    mova     [r8+mmsize*1+r7*4], m1                 ;     out_mv
    cmp                      yd, h8d
    jl .ss1_yloop
    add                      xd, mmsize/2
    cmp                      xd, col_end8d
    jl .ss1_xloop
    RET
.ss1_half:
.ss1_yloop_half:
    ; FIXME ideally, we can prevent this load by re-using the load from the
    ; previous loop iteration
    vpblendvb                m0, m6, [r6+mmsize*0+r7*4], m13

    vpermd                   m2, m11, m0            ; right-shift-by-one
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    vpblendvb                m0, m2, m4             ; if right_mv == invalid:
                                                    ;     right_mv = cur_mv
    vpermq                   m2, m0, q2100          ; right-shift-by-two
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    vpblendvb                m0, m2, m4             ; if right2_mv == invalid:
                                                    ;     right2_mv = cur_mv
    vinserti128              m2, m0, xm0, 1         ; right-shift-by-four
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    vpblendvb                m0, m2, m4             ; if right4_mv == invalid:
                                                    ;     right4_mv = cur_mv
    test                     yd, 7
    jz .skip_top_ss1_half
    mova                     m2, [r8+mmsize*0+r7*4]
    pcmpeqd                  m4, m2, m6             ; is mv invalid
    vpblendvb                m2, m0, m4             ; if top_mv == invalid:
                                                    ;     top_mv = cur_mv
    mova     [r8+mmsize*0+r7*4], m2                 ; rp_proj_ptr->mv[pos] =
                                                    ;     out_mv
.skip_top_ss1_half:
    mov                      r8, r6                 ; top pointer for next iter
    add                      r6, strideq
    inc                      yd
    test                     yd, 7
    jz .skip_bottom_ss1_half
    mova                     m2, [r6+mmsize*0+r7*4]
    pcmpeqd                  m4, m2, m6             ; is mv invalid
    vpblendvb                m2, m0, m4             ; if bottom_mv == invalid:
                                                    ;     bottom_mv = cur_mv
    mova     [r6+mmsize*0+r7*4], m2                 ; rp_proj_ptr->mv[pos] =
                                                    ;     out_mv
.skip_bottom_ss1_half:
    vpermd                   m2, m12, m0            ; left-shift-by-one-mv
    pcmpeqd                  m4, m0, m6             ; is mv invalid
    vpblendvb                m0, m2, m4             ; if left_mv == invalid:
                                                    ;     left_mv = cur_mv
    ; it may be possible to prevent this store in some situations, since we
    ; will re-store it ("top") in the next iteration, unless we're crossing
    ; a mfmv_sbsz8 boundary
    mova     [r8+mmsize*0+r7*4], m0                 ; rp_proj_ptr->mv[pos] =
                                                    ;     out_mv
    cmp                      yd, h8d
    jl .ss1_yloop_half
    add                      xd, mmsize/4
    cmp                      xd, col_end8d
    jl .ss1_xloop
    RET

cglobal tip_smoothen, 4, 9, 16, rp, stride, col_start8, col_end8, \
                                h8, tmvp_sample_step
    pxor                     m6, m6
    pcmpeqd                 m15, m15
    vpbroadcastd             m7, [pd_32768]
    vbroadcasti128           m8, [pw_neg_idiv_plus_32768]
    vpbroadcastd             m9, [pw_mv_invalid]
    movifnidn               h8d, h8m
    lea                 strideq, [strideq*5]
    cmp dword tmvp_sample_stepm, 1
    je .sample_step_1
    DEFINE_ARGS rp, stride, x, col_end8, h8, y
    ; fall-through to .sample_step_2. Here, we are sure that sbsz8 is 16 or 32,
    ; and therefore that col/row_start8 are at least 16-aligned
    pmovzxbd                 m0, [pb_06012345]
    pmovzxbd                 m1, [pb_23456717]
.ss2_xloop:
    mov                     r6d, xd
    mov                     r7d, xd
    and                     r6d, ~31
    and                     r7d, 31
    lea                      r6, [r6*5]
    add                      r6, rpq
    movd                    xm3, xd
    movd                    xm4, col_end8d
    vpmovzxbd                m2, [pb_082a4c6e]
    vpbroadcastd             m3, xm3
    vpbroadcastd             m4, xm4
    paddd                    m3, m2
    pcmpgtd                 m13, m4, m3

    xor                      yd, yd
    mova                     m4, [r6+mmsize*0+r7*4]
    vpblendd                 m4, [r6+mmsize*1+r7*4-4], 10101010b
    vpblendvb                m4, m9, m4, m13        ; mv.x/y = rp_proj_ptr->mv[pos]
.ss2_yloop:
    vpermd                   m2, m0, m4
    vpermd                   m3, m1, m4
    vpblendd                 m2, m9, 00000001b
    vpblendd                 m3, m9, 10000000b
    pcmpeqd                 m10, m2, m9
    pcmpeqd                 m11, m3, m9
    pcmpeqd                 m12, m4, m9
    vpblendvb                m2, m6, m10
    vpblendvb                m3, m6, m11
    paddb                   m10, m11
    vpblendvb               m11, m4, m6, m12
    paddw                    m2, m3
    paddb                    m3, m10, m12           ; # invalid mvs in sum_mv
    paddw                    m2, m11                ; sum_x/y
    test                     yd, 15
    jz .skip_top_ss2
    psubb                    m3, m15
    pcmpeqd                 m10, m14, m9            ; is top_mv invalid
    vpblendvb               m14, m6, m10
    paddb                    m3, m10
    paddw                    m2, m14
.skip_top_ss2:
    add                      yd, 2
    mov                      r8, r6
    lea                      r6, [r6+strideq*2]
    cmp                      yd, h8d
    jge .skip_bottom_ss2
    mova                    m14, m4
    mova                     m4, [r6+mmsize*0+r7*4]
    vpblendd                 m4, [r6+mmsize*1+r7*4-4], 10101010b
    vpblendvb                m4, m9, m4, m13        ; mv.x/y = rp_proj_ptr->mv[pos]
    test                     yd, 15
    jz .skip_bottom_ss2
    psubb                    m3, m15
    pcmpeqd                 m10, m4, m9
    vpblendvb               m11, m4, m6, m10
    paddb                    m3, m10
    paddw                    m2, m11
.skip_bottom_ss2:
    vpbroadcastd            m12, [pb_6_7]
    paddb                    m3, m3
    paddb                    m3, m12, m3            ; sum_n -> pshufb indices
    vpbroadcastd            m12, [pw_m32768]
    pshufb                   m3, m8, m3
    pcmpeqd                  m5, m3, m15            ; sum_n == 0
    pabsw                   m11, m2
    punpcklwd               m10, m3, m12            ; interleave idiv[..] & -32768
    punpckhwd                m3, m12
    punpcklwd               m12, m11, m11           ; sum_x/y
    punpckhwd               m11, m11, m11
    pmaddwd                 m10, m12
    pmaddwd                 m11, m3
    REPX       {psubd x, m7, x}, m10, m11
    REPX          {psrad x, 16}, m10, m11
    packssdw                m10, m11
    psignw                   m2, m10, m2
    vpblendvb                m2, m9, m5             ; if sum_n == 0:
                                                    ;     out_mv.y = INVALID_MV
    mova     [r8+mmsize*0+r7*4], m2                 ; rp_proj_ptr->mv[pos] = mv_line
    psrlq                    m2, 32
    mova     [r8+mmsize*1+r7*4], m2
    cmp                      yd, h8d
    jl .ss2_yloop
    add                      xd, 16
    cmp                      xd, col_end8d
    jl .ss2_xloop
    RET
.sample_step_1:
    ; col/row_start8 are 8-aligned
    pmovzxbd                 m0, [pb_shr]
    pmovzxbd                 m1, [pb_shl]
.ss1_xloop:
    mov                     r6d, xd
    mov                     r7d, xd
    and                     r6d, ~31
    and                     r7d, 31
    lea                      r6, [r6*5]
    add                      r6, rpq
    movd                    xm3, xd
    movd                    xm4, col_end8d
    vpmovzxbd                m2, [pb_0to7]
    vpbroadcastd             m3, xm3
    vpbroadcastd             m4, xm4
    paddd                    m3, m2
    pcmpgtd                 m13, m4, m3

    xor                      yd, yd
    vpblendvb                m4, m9, [r6+r7*4], m13 ; mv.x/y = rp_proj_ptr->mv[pos]
.ss1_yloop:
    vpermd                   m2, m0, m4
    vpermd                   m3, m1, m4
    vpblendd                 m2, m9, 00000001b
    vpblendd                 m3, m9, 10000000b
    pcmpeqd                 m10, m2, m9
    pcmpeqd                 m11, m3, m9
    pcmpeqd                 m12, m4, m9
    vpblendvb                m2, m6, m10
    vpblendvb                m3, m6, m11
    paddb                   m10, m11
    vpblendvb               m11, m4, m6, m12
    paddw                    m2, m3
    paddb                    m3, m10, m12           ; # invalid mvs in sum_mv
    paddw                    m2, m11                ; sum_x/y
    test                     yd, 7
    jz .skip_top_ss1
    psubb                    m3, m15
    pcmpeqd                 m10, m14, m9            ; is top_mv invalid
    vpblendvb               m14, m6, m10
    paddb                    m3, m10
    paddw                    m2, m14
.skip_top_ss1:
    inc                      yd
    mov                      r8, r6
    add                      r6, strideq
    cmp                      yd, h8d
    je .skip_bottom_ss1
    mova                    m14, m4
    vpblendvb                m4, m9, [r6+r7*4], m13 ; mv.x/y = rp_proj_ptr->mv[pos]
    test                     yd, 7
    jz .skip_bottom_ss1
    psubb                    m3, m15
    pcmpeqd                 m10, m4, m9
    vpblendvb               m11, m4, m6, m10
    paddb                    m3, m10
    paddw                    m2, m11
.skip_bottom_ss1:
    vpbroadcastd            m12, [pb_6_7]
    paddb                    m3, m3
    paddb                    m3, m12, m3            ; sum_n -> pshufb indices
    vpbroadcastd            m12, [pw_m32768]
    pshufb                   m3, m8, m3
    pcmpeqd                  m5, m3, m15            ; sum_n == 0
    pabsw                   m11, m2
    punpcklwd               m10, m3, m12            ; interleave idiv[..] & -32768
    punpckhwd                m3, m12
    punpcklwd               m12, m11, m11           ; sum_x/y
    punpckhwd               m11, m11, m11
    pmaddwd                 m10, m12
    pmaddwd                 m11, m3
    REPX       {psubd x, m7, x}, m10, m11
    REPX          {psrad x, 16}, m10, m11
    packssdw                m10, m11
    psignw                   m2, m10, m2
    vpblendvb                m2, m9, m5             ; if sum_n == 0:
                                                    ;     out_mv.y = INVALID_MV
    mova              [r8+r7*4], m2                 ; rp_proj_ptr->mv[pos] = mv_line
    cmp                      yd, h8d
    jl .ss1_yloop
    add                      xd, 8
    cmp                      xd, col_end8d
    jl .ss1_xloop
    RET

INIT_YMM avx2
cglobal fill_gap_proj, 4, 12, 16, 4 * mmsize, \
                                  rp, stride, col_start8, col_end8, h8
    lea                      r8, [pd_div_mult]
    vpbroadcastd             m7, [pw_8]
    vpbroadcastd             m9, [pw_mv_invalid]
    vpbroadcastd            m10, [pw_m2047]
    movifnidn               h8d, h8m
    lea                 strideq, [strideq*5]
    DEFINE_ARGS rp, stride, x, col_end8, h8, y
.xloop:
    ; sample_step is always 2. Therefore, we are sure that sbsz8 is 16 or 32,
    ; and so col/row_start8 are at least 16-aligned
    movd                    xm8, xd
    movd                    xm6, col_end8d
    pmovzxbd                 m5, [pb_3b5d7f9x]
    pmovsxbd                 m4, [pb_7x0_m1]
    mov                     r6d, xd
    mov                     r7d, xd
    vpbroadcastd             m8, xm8
    vpbroadcastd             m6, xm6
    and                     r6d, ~31
    and                     r7d, 31
    paddd                    m8, m5
    lea                      r6, [r6*5]
    pcmpgtd                  m8, m6
    add                      r6, rpq
    por                      m8, m4

    xor                      yd, yd
    call m(tip_projection).load_row_ss2
    pmaddwd                  m0, m2
    pmaddwd                  m1, m3
    pmovzxbd                 m6, [pb_23456717]
    vpermq                   m2, m0, q0132
    pcmpeqd                 m14, m4, m9             ; is mv invalid
    vpermd                   m6, m14
    por                      m6, m8
.yloop:
    mova         [rsp+0*mmsize], m14
    vbroadcasti128           m5, [r6+32*4+r7]
    pshufb                  m12, m5, [msk_A]
    pshufb                  m13, m5, [msk_B]
    pshufb                  xm5, [msk_C]

    ; top/right projection
    pmulld                   m0, m1, m12            ; mv.x/y * div_mult[den] * num
    pmulld                   m3, m2, m13
    mova           [r6+32*4+r7], xm5                ; rp_proj_ptr->ref[pos] = ..
    psrad                    m1, 31
    psrad                    m2, 31
    paddd                    m1, m0
    paddd                    m2, m3
    REPX          {psrad x, 10}, m1, m2
    packssdw                 m1, m2
    paddsw                   m1, m7
    psraw                    m1, 4
    pmaxsw                   m1, m10                ; tmv2_projection(top/right)

    ; average top/left & top/right projection into top/right output
    ; if left_mv == invalid: center_mv = invalid
    ; else if right_mv == invalid: center_mv = left_mv
    ; else: center_mv = signed_average(left_mv, right_mv)
    vpblendvb                m0, m1, m4, m6
    vpblendvb                m0, m9, m14
    paddw                    m0, m4
    psraw                    m2, m0, 15
    pavgw                    m0, m2

    ; write out interleaved version of top/left & top/right
    pslldq                  m14, m0, 4
    psrldq                  m15, m4, 4
    vpblendd                m14, m4, m14, 10101010b
    vpblendd                m15, m0, 10101010b
    mova         [r6+32*0+r7*4], m14
    mova         [r6+32*1+r7*4], m15

    add                      yd, 2
    cmp                      yd, h8d
    jg .ybreak
    lea                     r10, [r6+strideq]
    mova          [r10+32*4+r7], xm5                ; rp_proj_ptr->ref[pos] = ..
    je .skip_bottom

    ; bottom & bottom/right pixels
    lea                      r6, [r6+strideq*2]
    mova         [rsp+3*mmsize], m4
    pandn                    m1, m6, m1             ; zero invalid mvs
    paddw                    m5, m1, m4             ; sum_x/y = center + right
    call m(tip_projection).load_row_ss2
    pmaddwd                  m0, m2
    pmaddwd                  m1, m3
    pmovzxbd                 m2, [pb_23456717]
    pcmpeqd                  m3, m4, m9             ; is mv invalid
    vpermd                   m2, m3
    por                     m11, m2, m8
    vpermq                   m2, m0, q0132
    mova         [rsp+1*mmsize], m1
    mova         [rsp+2*mmsize], m2
    test                     yd, 15
    jz .skip_bottom
    mova                    m15, [rsp+3*mmsize]

    ; bottom/left projection
    pmulld                  m14, m0, m12
    pmulld                   m2, m1, m13
    psrad                    m0, 31
    psrad                    m1, 31
    paddd                    m0, m14
    paddd                    m1, m2
    REPX          {psrad x, 10}, m0, m1
    packssdw                 m0, m1
    paddsw                   m0, m7
    psraw                    m0, 4
    pmaxsw                   m0, m10                ; tmv2_projection(bottom/left)

    ; average top/left & bottom/left projection into bottom/left output
    mova                    m14, [rsp+0*mmsize]
    vpblendvb                m1, m0, m15, m3
    vpblendvb                m1, m9, m14
    paddw                   m15, m1
    psraw                    m1, m15, 15
    pavgw                   m15, m1

    ; add bottom/left projection to bottom/right aggregator
    pandn                    m0, m3, m0             ; zero invalid mvs
    paddw                    m5, m0                 ; sum_x/y
    paddb                    m6, m3
    vpbroadcastd             m0, [pb_2]
    paddb                    m6, m0

    ; bottom/right projection
    mova                     m0, [rsp+1*mmsize]
    mova                     m1, [rsp+2*mmsize]
    pmulld                  m12, m0
    pmulld                  m13, m1
    psrad                    m0, 31
    psrad                    m1, 31
    paddd                    m0, m12
    paddd                    m1, m13
    REPX          {psrad x, 10}, m0, m1
    packssdw                 m0, m1
    paddsw                   m0, m7
    psraw                    m0, 4
    pmaxsw                   m0, m10                ; tmv2_projection(bottom/right)

    ; add bottom/right projection to bottom/right aggregator
    pandn                    m0, m11, m0            ; zero invalid mvs
    paddw                    m5, m0                 ; sum_x/y
    paddb                    m6, m11

    ; generate bottom/right output mv
    paddw                    m5, m5
    vpbroadcastd             m0, [pb_2_3]
    vpbroadcastq             m2, [pw_div]
    paddb                    m6, m6
    paddb                    m6, m0, m6
    pabsw                    m0, m5
    pshufb                   m6, m2, m6
    pmulhrsw                 m0, m6
    psignw                   m0, m5

    ; if top/left mv is invalid: output bottom/right mv = invalid
    vpblendvb                m0, m9, m14

    ; interleave bottom/left & bottom/right output mv & write-out
    pslldq                  m14, m0, 4
    psrldq                   m1, m15, 4
    vpblendd                m14, m15, m14, 10101010b
    vpblendd                m15, m1, m0, 10101010b
.skip_bottom:
    mova        [r10+32*0+r7*4], m14
    mova        [r10+32*1+r7*4], m15
    mova                    m14, m3
    mova                     m6, m11
    mova                     m1, [rsp+1*mmsize]
    mova                     m2, [rsp+2*mmsize]
    cmp                      yd, h8d
    jl .yloop
.ybreak:
    add                      xd, 16
    cmp                      xd, col_end8d
    jl .xloop
    RET

INIT_YMM avx2
cglobal fill_gap_traj, 4, 12, 16, rp, stride, col_start8, col_end8, h8
    vpbroadcastd             m9, [pw_mv_invalid]
    pmovzxbd                m12, [pb_23456717]
    vpbroadcastd            m13, [pb_2]
    vpbroadcastd            m14, [pb_2_3]
    vpbroadcastq            m15, [pw_div]
    movifnidn               h8d, h8m
    DEFINE_ARGS rp, stride, x, col_end8, h8, y
.xloop:
    ; sample_step is always 2. Therefore, we are sure that sbsz8 is 16 or 32,
    ; and so col/row_start8 are at least 16-aligned
    movd                    xm8, xd
    movd                    xm6, col_end8d
    pmovzxbd                 m5, [pb_3b5d7f9x]
    pmovsxbd                 m4, [pb_7x0_m1]
    mov                     r6d, xd
    mov                     r7d, xd
    vpbroadcastd             m8, xm8
    vpbroadcastd             m6, xm6
    and                     r6d, ~31
    and                     r7d, 31
    paddd                    m8, m5
    pcmpgtd                  m8, m6
    lea                      r6, [rpq+r6*4]
    por                      m8, m4

    xor                      yd, yd
    mova                     m0, [r6+32*0+r7*4]
    vpblendd                 m0, [r6+32*1+r7*4-4], 10101010b
    pcmpeqd                  m1, m0, m9             ; is mv invalid
    vpermd                   m2, m12, m0
    vpermd                   m3, m12, m1
    por                      m3, m8
.yloop:
    ; average top/left & top/right into top/right output
    ; if left_mv == invalid: center_mv = invalid
    ; else if right_mv == invalid: center_mv = left_mv
    ; else: center_mv = signed_average(left_mv, right_mv)
    vpblendvb                m4, m2, m0, m3
    vpblendvb                m4, m9, m1
    paddw                    m4, m0
    psraw                    m5, m4, 15
    pavgw                    m4, m5

    ; write out interleaved version of top/left & top/right
    pslldq                  m10, m4, 4
    psrldq                  m11, m0, 4
    vpblendd                m10, m0, m10, 10101010b
    vpblendd                m11, m4, 10101010b
    mova         [r6+32*0+r7*4], m10
    mova         [r6+32*1+r7*4], m11

    add                      yd, 2
    cmp                      yd, h8d
    jg .ybreak
    lea                     r11, [r6+strideq*4]
    je .skip_bottom

    ; bottom & bottom/right pixels
    lea                      r6, [r6+strideq*8]
    pandn                    m2, m3, m2             ; zero invalid mvs
    paddw                    m2, m0                 ; sum_x/y = center + right
    mova                     m4, [r6+32*0+r7*4]
    vpblendd                 m4, [r6+32*1+r7*4-4], 10101010b
    pcmpeqd                  m5, m4, m9             ; is mv invalid
    vpermd                   m6, m12, m4
    vpermd                   m7, m12, m5
    por                      m7, m8
    test                     yd, 15
    jz .skip_bottom

    ; average top/left & bottom/left into bottom/left output
    vpblendvb               m10, m4, m0, m5
    vpblendvb               m10, m9, m1
    paddw                   m10, m0
    psraw                   m11, m10, 15
    pavgw                   m10, m11

    ; add bottom/left to bottom/right aggregator
    pandn                   m11, m5, m4             ; zero invalid mvs
    paddw                    m2, m11                ; sum_x/y
    paddb                    m3, m5
    paddb                    m3, m13

    ; add bottom/right to bottom/right aggregator
    pandn                    m6, m7, m6             ; zero invalid mvs
    paddw                    m2, m6                 ; sum_x/y
    paddb                    m3, m7

    ; generate bottom/right output mv
    paddw                    m2, m2
    paddb                    m3, m3
    paddb                    m3, m14, m3
    pabsw                    m0, m2
    pshufb                   m3, m15, m3
    pmulhrsw                 m0, m3
    psignw                   m0, m2

    ; if top/left mv is invalid: output bottom/right mv = invalid
    vpblendvb                m0, m9, m1

    ; interleave bottom/left & bottom/right output mv & write-out
    pslldq                   m2, m0, 4
    psrldq                  m11, m10, 4
    vpblendd                m10, m2, 10101010b
    vpblendd                m11, m0, 10101010b
.skip_bottom:
    mova        [r11+32*0+r7*4], m10
    mova        [r11+32*1+r7*4], m11
    mova                     m0, m4
    mova                     m1, m5
    mova                     m2, m6
    mova                     m3, m7
    cmp                      yd, h8d
    jl .yloop
.ybreak:
    add                      xd, 16
    cmp                      xd, col_end8d
    jl .xloop
    RET

struc refmvs_frame
    .seq_hdr:                   resq 1
    .frm_hdr:                   resq 1
    .iw4:                       resd 1
    .ih4:                       resd 1
    .iw8:                       resd 1
    .ih8:                       resd 1
    .sbsz:                      resd 1
    .mfmv_sbsz8:                resd 1
    .mfmv_edge:                 resd 1
    .mfmv_k_shift:              resd 1
    .use_ref_frame_mvs:         resd 1
    .mv_traj:                   resd 1
    .tip_sf:                    resd 2
    .tip_ref:                   resb 2
    .tip_delta:                 resb 1
                                resb 1
    .ref_sign:                  resb 7
    .pocdiff:                   resb 7
                                resb 2
    .n_refs:                    resd 1
    .ref_flip:                  resq 1
    .abspocdiff:                resb 7
    .high_priority_tmvp_mask:   resb 1
    .mfmv_mask:                 resb 1
    .mfmv:                      resb 3 * 4
    .mfmv_ref2cur:              resb 4
    .mfmv_ref2ref:              resb 4 * 7
    .mfmv_ref2idx:              resb 4 * 7
                                resb 3
    .mfmv_ref2sf:               resd 4 * 7 * 2
    .n_mfmvs:                   resd 1
    .n_rp_proj:                 resd 1
    .n_traj:                    resd 1
    .n_ra:                      resd 1
                                resd 1
    .rp:                        resq 1
    .rp_stride:                 resq 1
    .rp_ref:                    resq 1
    .rp_proj:                   resq 1
    .rp_traj:                   resq 7
    .rp_map:                    resq 3 * 7
    .ra:                        resq 1
    .have_threading:            resd 1
    .have_frame_threading:      resd 1
endstruc

%macro DEQUANT_MV_COMP 5 ; dst/src, tmp[1-3], pd_1
    pabsd                    %2, %1
    psrld                    %3, %2, 4
    psubusw                  %3, %5                 ; nbits = max((absv >> 4) - 1, 0)
    pslld                    %4, %3, 4
    psubd                    %2, %4
    vpsllvd                  %2, %3
    psignd                   %1, %2, %1
%endmacro

%macro PROJ_POS_W 5 ; dst, src, sf (as (sf & 0x7fff, (sf >> 15) << 11) words), tmp, pd_8192
    pslld                    %4, %2, 20
    pblendw                  %4, %2, %4, 10101010b  ; (mv, mv << 4) words
    pmaddwd                  %1, %4, %3             ; mv * sf
    pabsd                    %4, %1
    paddd                    %4, %5
    psrld                    %4, 20
    psignd                   %1, %4, %1
%endmacro

%macro LOAD_TMVS_ROW_INPUT 1 ; sample_step
    ; load the temporal mvs/refs of 8 (sample_step=1) or 16 (sample_step=2)
    ; columns, for the ref_sign (dir) direction; for sample_step=2, we only
    ; load the even columns
    mov                      td, xd
    and                      td, 31
    lea                      oq, [xq*3]
    sub                      od, td                 ; offset of rb->mv[x & 31] / 2
%if %1 == 1
    mova                     m0, [rrq+oq*2]
%else
    mova                     m0, [rrq+oq*2+32*0]
    vshufps                  m0, [rrq+oq*2+32*1], q2020
    vpermq                   m0, m0, q3120
%endif
    sub                      od, td                 ; offset of rb->ref[x & 31] / 2 - 64
%if %1 == 1
    pmovzxwd                 m1, [rrq+oq*2+128]
%else
    mova                     m1, [rrq+oq*2+128]     ; even x in low words
%endif
%endmacro

%macro LOAD_TMVS_PROJ_STORE 2 ; sample_step, id
    ; store the projections of the current buffer in x order, since multiple
    ; x can project onto the same x1/y1
    mov                    mskd, [pcq+128]
    test                   mskd, mskd
    jz .store_done_ss%1_%2
.lane_loop_ss%1_%2:
    tzcnt                    td, mskd
    mov                      od, [pcq+tq*4]
    cmp          dword [rpq+oq], 0x2000             ; INVALID_TMV
    je .lane_write_ss%1_%2
    cmp byte [pcq+96+tq*4+1], 0       ; ref2idx == tgt
    je .lane_next_ss%1_%2
    mov                      fd, [pcq+32+tq*4]
    movzx                    vd, byte [pcq+96+tq*4]
    cmp                [rpq+fq], vb
    je .lane_next_ss%1_%2
.lane_write_ss%1_%2:
    mov                      vd, [pcq+64+tq*4]
    mov                [rpq+oq], vd
    mov                      fd, [pcq+32+tq*4]
    movzx                    vd, byte [pcq+96+tq*4]
    mov                [rpq+fq], vb
.lane_next_ss%1_%2:
    blsr                   mskd, mskd
    jnz .lane_loop_ss%1_%2
.store_done_ss%1_%2:
%endmacro

%macro LOAD_TMVS_PROJ_ROW 1 ; sample_step
    ; software-pipelined: the vector part of the next chunk (into buffer pn)
    ; is done before the scalar store loop of the current chunk (buffer pc)
    DEFINE_ARGS rf, rp, rr, x, msk, v, t, o, f, y, n, pn, xe, re, pc
    lea                     pnq, [rsp+LoadTmvsStk.pbuf+160*0]
    lea                     pcq, [rsp+LoadTmvsStk.pbuf+160*1]
    mov         dword [pcq+128], 0
.x_loop_ss%1:
    cmp                      xd, xed
    jge .x_drain_ss%1
%if %1 == 1
    mov                    mskd, xed
    sub                    mskd, xd
%else
    lea                    mskd, [xeq+1]
    sub                    mskd, xd
    shr                    mskd, 1
%endif
    mov                      td, 8
    cmp                    mskd, td
    cmovae                 mskd, td                 ; bzhi only uses bits 0-7
    bzhi                   mskd, [rsp+LoadTmvsStk.lbm], mskd
    LOAD_TMVS_ROW_INPUT %1
    pslld                    m0, [rsp+LoadTmvsStk.ndir16] ; mv in high word
    psrld                    m1, [rsp+LoadTmvsStk.dir8] ; b_ref in bits 0-7
    vpermd                   m2, m1, m14            ; -ref2sf[0]
    vpermd                   m3, m1, m13            ; info
    pslld                    m1, 24                 ; sign bit: b_ref == -1
    por                      m1, m3                 ; sign bit: skip
    pslld                    m4, m0, 8
    psrad                    m4, 24                 ; quantized mv.x
    psrad                    m5, m0, 24             ; quantized mv.y
    vpbroadcastd             m6, [pd_m128]
    pcmpeqd                  m0, m4, m6             ; INVALID_TRAJ
    por                      m1, m0
    ; skip the rest if none of the columns has a (usable) b_ref/b_mv
    movmskps                 td, m1
    andn                     td, td, mskd
    jz .vec_empty_ss%1

    ; dequantize_mv()
    vpbroadcastd             m9, [pd_1]
    DEQUANT_MV_COMP          m4, m6, m7, m8, m9
    DEQUANT_MV_COMP          m5, m6, m7, m8, m9

    ; mv1 = scale_tmv(b_mv, -ref2sf[0]), and x1/y1 = x/y - (mv1 >> 6)
    vpbroadcastd             m9, [pd_8192]
    PROJ_POS_W               m6, m4, m2, m0, m9
    PROJ_POS_W               m7, m5, m2, m0, m9
    movd                    xm8, xd
    vpbroadcastd             m8, xm8
    paddd                    m8, m15                ; x
    psubd                    m6, m8, m6             ; x1
    psubd                    m7, m12, m7            ; y1

    ; y1 must lie in the same mfmv_sbsz8 row as y (and inside the frame)
    psubd                    m9, m7, m11
    pminud                   m0, m9, m10
    pcmpeqd                  m0, m9
    ; col_start8 <= x1 < col_end8
    psubd                    m9, m6, [rsp+LoadTmvsStk.col_start8]
    pminud                   m2, m9, [rsp+LoadTmvsStk.w8m1]
    pcmpeqd                  m2, m9
    pand                     m0, m2
%if %1 == 2
    pand                     m6, [rsp+LoadTmvsStk.ssmask]
    pand                     m7, [rsp+LoadTmvsStk.ssmask]
%endif
    ; x must lie within mfmv_edge of x1's mfmv_sbsz8 column
    pand                     m9, m6, [rsp+LoadTmvsStk.sbmask]
    psubd                    m9, m8, m9
    paddd                    m9, [rsp+LoadTmvsStk.edge]
    pminud                   m2, m9, [rsp+LoadTmvsStk.sb2em1]
    pcmpeqd                  m2, m9
    pand                     m0, m2
    pandn                    m0, m1, m0
    movmskps                 td, m0
    and                    mskd, td
    jz .vec_empty_ss%1

    ; offsets of rp_proj[pos1].mv and rp_proj[pos1].refdist
    psubd                    m9, m7, m11            ; y1 - y_proj_start
%if %1 == 2
    psrld                    m9, 1
%endif
    vpermd                   m9, m9, [rsp+LoadTmvsStk.rowoff] ; (y1 - row_start8) * stride * 5
    pslld                    m2, m6, 2
    paddd                    m2, m6
    paddd                    m9, m2
    vpbroadcastd             m1, [pd_31]
    pand                     m2, m6, m1
    psubd                    m9, m2                 ; (pos1 >> 5) * 160 + (pos1 & 31) * 4
    psrad                    m8, m0, 31
    pand                     m9, m8                 ; 0 for columns that failed the checks
    mova                  [pnq], m9
    paddd                    m8, m2, m2
    paddd                    m8, m2
    psubd                    m9, m8
    vpbroadcastd             m1, [pd_128]
    paddd                    m9, m1                 ; (pos1 >> 5) * 160 + 128 + (pos1 & 31)
    mova [pnq+32], m9
    ; negate mv if ref2ref < 0
    paddd                    m2, m3, m3
    psrad                    m2, 31
    pslld                    m5, 16
    pblendw                  m4, m5, 10101010b
    pxor                     m4, m2
    psubw                    m4, m2
    mova               [pnq+64], m4
    mova [pnq+96], m3
    ; skip columns whose rp_proj[pos1] is already valid, unless ref2idx == tgt;
    ; entries only ever go from invalid to valid, so this still holds after
    ; the stores of the earlier columns in this chunk (the first mfmv almost
    ; never finds a valid entry, so don't bother)
    test                     nd, nd
    jz .vec_done_ss%1
    mov                      td, [pnq+4*0]
    mov                      od, [pnq+4*1]
    mov                      fd, [pnq+4*2]
    mov                      vd, [pnq+4*3]
    movd                    xm8, [rpq+tq]           ; rp_proj[pos1].mv
    pinsrd                  xm8, [rpq+oq], 1
    pinsrd                  xm8, [rpq+fq], 2
    pinsrd                  xm8, [rpq+vq], 3
    mov                      td, [pnq+4*4]
    mov                      od, [pnq+4*5]
    mov                      fd, [pnq+4*6]
    mov                      vd, [pnq+4*7]
    movd                    xm2, [rpq+tq]
    pinsrd                  xm2, [rpq+oq], 1
    pinsrd                  xm2, [rpq+fq], 2
    pinsrd                  xm2, [rpq+vq], 3
    vinserti128              m8, xm2, 1
    vpbroadcastd             m0, [pw_mv_invalid]
    pcmpeqd                  m8, m0
    pslld                    m0, m3, 16             ; sign bit: ref2idx == tgt
    por                      m8, m0
    movmskps                 td, m8
    and                    mskd, td
    jz .vec_empty_ss%1

    jmp .vec_done_ss%1
.vec_empty_ss%1:
    xor                    mskd, mskd
.vec_done_ss%1:
    mov               [pnq+128], mskd
    mov dword [rsp+LoadTmvsStk.lbm], 0xff
%if %1 == 1
    add                      xd, 8
%else
    add                      xd, 16
%endif
    LOAD_TMVS_PROJ_STORE     %1, 0
    xchg                    pnq, pcq
    jmp .x_loop_ss%1
.x_drain_ss%1:
    LOAD_TMVS_PROJ_STORE     %1, 1
    DEFINE_ARGS rf, rp, rr, x, msk, v, t, o, f, y, n, lb, xe, re, rrstride
%endmacro

%macro TRAJ_DIV64 2 ; dst/src (packed x/y words), tmp
    ; (x, y) >> 6 in the apply_sign(abs(v) >> 6, v) sense
    pabsw                    %2, %1
    psrlw                    %2, 6
    psignw                   %2, %1
%endmacro

%macro LOAD_TMVS_PROJ_ROW_TRAJ 1 ; sample_step
.tx_loop_ss%1:
    LOAD_TMVS_ROW_INPUT %1
    pslld                    m0, [rsp+LoadTmvsStk.ndir16] ; mv in high word
    psrld                    m1, [rsp+LoadTmvsStk.dir8] ; b_ref in bits 0-7
    vpermd                   m2, m1, m14            ; -ref2sf[0]
    vpermd                   m3, m1, m13            ; info
    vpermd                   m9, m1, [rsp+LoadTmvsStk.sf1] ; ref2sf[1]
    pslld                    m1, 24                 ; sign bit: b_ref == -1
    pslld                    m4, m0, 8
    psrad                    m4, 24                 ; quantized mv.x
    psrad                    m5, m0, 24             ; quantized mv.y
    vpbroadcastd             m6, [pd_m128]
    pcmpeqd                  m0, m4, m6             ; INVALID_TRAJ
    por                      m1, m0                 ; sign bit: no b_ref/b_mv
%if %1 == 1
    mov                    mskd, xed
    sub                    mskd, xd
%else
    lea                    mskd, [xeq+1]
    sub                    mskd, xd
    shr                    mskd, 1
%endif
    mov                      td, 8
    cmp                    mskd, td
    cmovae                 mskd, td                 ; bzhi only uses bits 0-7
    bzhi                   mskd, lbd, mskd
    movmskps                 td, m1
    andn                     td, td, mskd
    jz .tx_next_ss%1
    vpbroadcastd             m0, [pd_1]
    DEQUANT_MV_COMP          m4, m6, m7, m8, m0
    DEQUANT_MV_COMP          m5, m6, m7, m8, m0
    pslld                    m6, m5, 16
    pblendw                  m6, m4, m6, 10101010b
    mova [rsp+LoadTmvsStk.mvin], m6
    pslld                    m8, m4, 20
    pblendw                  m8, m4, m8, 10101010b  ; (mv.x, mv.x << 4) words
    pslld                    m7, m5, 20
    pblendw                  m7, m5, m7, 10101010b  ; (mv.y, mv.y << 4) words

    ; mv2 = clip(scale_tmv(b_mv, ref2sf[1]))
    pmaddwd                  m6, m8, m9
    pmaddwd                  m9, m7
    pabsd                    m0, m6
    paddd                    m0, [rsp+LoadTmvsStk.pd_8192]
    psrld                    m0, 14
    pminsd                   m0, [rsp+LoadTmvsStk.pd_2047]
    psignd                   m6, m0, m6
    pabsd                    m0, m9
    paddd                    m0, [rsp+LoadTmvsStk.pd_8192]
    psrld                    m0, 14
    pminsd                   m0, [rsp+LoadTmvsStk.pd_2047]
    psignd                   m9, m0, m9
    pslld                    m9, 16
    pblendw                  m6, m9, 10101010b
    mova [rsp+LoadTmvsStk.tmv2], m6

    ; mv1 = clip(scale_tmv(b_mv, -ref2sf[0])), and x1/y1 = x/y - (mv1 >> 6)
    pmaddwd                  m6, m8, m2
    pmaddwd                  m7, m2
    vpbroadcastd             m8, [pd_8192]
    vpbroadcastd             m2, [pd_2047]
    pabsd                    m0, m6
    paddd                    m0, m8
    psrld                    m0, 14                 ; abs(mv1.x)
    pminsd                   m9, m0, m2
    psignd                   m9, m6
    psrld                    m0, 6
    psignd                   m6, m0, m6
    pabsd                    m0, m7
    paddd                    m0, m8
    psrld                    m0, 14                 ; abs(mv1.y)
    pminsd                   m2, m0, m2
    psignd                   m2, m7
    psrld                    m0, 6
    psignd                   m7, m0, m7
    pslld                    m2, 16
    pblendw                  m9, m2, 10101010b
    mova [rsp+LoadTmvsStk.tmv1], m9
    movd                    xm8, xd
    vpbroadcastd             m8, xm8
    paddd                    m8, m15                ; x
    psubd                    m6, m8, m6             ; x1
    psubd                    m7, m12, m7            ; y1

    ; same checks as in LOAD_TMVS_PROJ_ROW
    psubd                    m9, m7, m11
    pminud                   m0, m9, m10
    pcmpeqd                  m0, m9
    psubd                    m9, m6, [rsp+LoadTmvsStk.col_start8]
    pminud                   m2, m9, [rsp+LoadTmvsStk.w8m1]
    pcmpeqd                  m2, m9
    pand                     m0, m2
%if %1 == 2
    pand                     m6, [rsp+LoadTmvsStk.ssmask]
    pand                     m7, [rsp+LoadTmvsStk.ssmask]
%endif
    pand                     m9, m6, [rsp+LoadTmvsStk.sbmask]
    psubd                    m9, m8, m9
    paddd                    m9, [rsp+LoadTmvsStk.edge]
    pminud                   m2, m9, [rsp+LoadTmvsStk.sb2em1]
    pcmpeqd                  m2, m9
    pand                     m0, m2
    ; check_traj_intersect() is called if b_ref/b_mv are valid and
    ; ref2idx != -1; the projection also needs a valid ref2ref
    pslld                    m2, m3, 2
    por                      m2, m1
    movmskps                 od, m2                 ; no check_traj_intersect()
    por                      m1, m3
    pandn                    m0, m1, m0
    movmskps                 td, m0                 ; projection
    andn                     fd, od, mskd
    and                      fd, [rsp+LoadTmvsStk.ixm]
    and                      td, mskd
    mov    [rsp+LoadTmvsStk.cm], fd
    mov    [rsp+LoadTmvsStk.pm], td
    or                       td, fd
    jz .tx_next_ss%1
    mov                    mskd, td
    test                     fd, fd
    jz .tam_done_ss%1

    ; lanes with a valid rp_map[k][ref][pos] for any k
    mov                      fd, [rsp+LoadTmvsStk.rowpos]
    add                      fd, xd
    mov  [rsp+LoadTmvsStk.pos0], fd
    vpbroadcastd             m9, [pb_128]
    mov                      tq, [rsp+LoadTmvsStk.refmap+8*0]
%if %1 == 1
    pcmpeqw                 xm0, xm9, [tq+fq*2]
%else
    pcmpeqw                  m0, m9, [tq+fq*2]
%endif
    mov                      tq, [rsp+LoadTmvsStk.refmap+8*1]
%if %1 == 1
    pcmpeqw                 xm2, xm9, [tq+fq*2]
%else
    pcmpeqw                  m2, m9, [tq+fq*2]
%endif
    mov                      tq, [rsp+LoadTmvsStk.refmap+8*2]
%if %1 == 1
    pcmpeqw                 xm9, [tq+fq*2]
    pand                    xm0, xm2
    pand                    xm0, xm9
    packsswb                xm0, xm0
    pmovmskb                 td, xm0
%else
    pcmpeqw                  m9, [tq+fq*2]
    pand                     m0, m2
    pand                     m0, m9
    pslld                    m0, 16
    movmskps                 td, m0
%endif
    andn                     td, td, [rsp+LoadTmvsStk.cm]
    mov    [rsp+LoadTmvsStk.am], td
.tam_done_ss%1:

    ; pos1, and offsets of rp_proj[pos1].mv and rp_proj[pos1].refdist
    psubd                    m9, m7, m11
%if %1 == 2
    psrld                    m9, 1
%endif
    vpermd                   m9, m9, [rsp+LoadTmvsStk.rowoff1]
    paddd                    m9, m6
    mova [rsp+LoadTmvsStk.pos1], m9
    pslld                    m2, m9, 2
    paddd                    m9, m2
    vpbroadcastd             m0, [pd_31]
    pand                     m2, m6, m0
    psubd                    m9, m2                 ; (pos1 >> 5) * 160 + (pos1 & 31) * 4
    mova  [rsp+LoadTmvsStk.off], m9
    paddd                    m0, m2, m2
    paddd                    m0, m2
    psubd                    m9, m0
    vpbroadcastd             m0, [pd_128]
    paddd                    m9, m0                 ; (pos1 >> 5) * 160 + 128 + (pos1 & 31)
    mova [rsp+LoadTmvsStk.refdist_off], m9
    ; rp_map[k1 + 1][ref][pos] = (y1 - y, x1 - x)
    psrld                    m0, m6, [rsp+LoadTmvsStk.shift]
    psrld                    m2, m8, [rsp+LoadTmvsStk.shift]
    psubd                    m0, m2
    vpbroadcastd             m9, [pd_1]
    paddd                    m0, m9
    pslld                    m0, 16                 ; k1 + 1
    vpbroadcastd             m1, [pd_255]
    psubd                    m2, m6, m8
    pand                     m2, m1
    pslld                    m2, 8
    por                      m0, m2
    psubd                    m2, m7, m12
    pand                     m2, m1
    por                      m0, m2
    mova [rsp+LoadTmvsStk.map1], m0
    ; rp_proj[pos1].mv = ref2ref < 0 ? -b_mv : b_mv
    paddd                    m2, m3, m3
    psrad                    m2, 31
    pslld                    m9, m5, 16
    pblendw                  m0, m4, m9, 10101010b
    pxor                     m0, m2
    psubw                    m0, m2
    mova   [rsp+LoadTmvsStk.mv], m0
    ; x2/y2 = x/y + (b_mv >> 6); this is also x1/y1 in the second part of
    ; check_traj_intersect()
    pabsd                    m0, m4
    psrld                    m0, 6
    psignd                   m0, m4
    paddd                    m0, m8                 ; x2
    pabsd                    m2, m5
    psrld                    m2, 6
    psignd                   m2, m5
    paddd                    m2, m12                ; y2
    ; bit 25: y2 is in y's mfmv_sbsz8 row, and x2 is inside the frame
    psubd                    m4, m2, m11
    pminud                   m5, m4, m10
    pcmpeqd                  m5, m4
    pminud                   m4, m0, [rsp+LoadTmvsStk.iw8m1]
    pcmpeqd                  m4, m0
    pand                     m5, m4
    ; bit 24: also, x2 lies within mfmv_edge of x1's mfmv_sbsz8 column
    pand                     m4, m6, [rsp+LoadTmvsStk.sbmask]
    psubd                    m4, m0, m4
    paddd                    m4, [rsp+LoadTmvsStk.edge]
    pminud                   m9, m4, [rsp+LoadTmvsStk.sb2em1]
    pcmpeqd                  m9, m4
    pand                     m9, m5
    psrld                    m5, 31
    pslld                    m5, 25
    psrld                    m9, 31
    pslld                    m9, 24
    por                      m3, m5
    por                      m3, m9
    mova [rsp+LoadTmvsStk.info], m3
%if %1 == 2
    pand                     m0, [rsp+LoadTmvsStk.ssmask]
    pand                     m2, [rsp+LoadTmvsStk.ssmask]
%endif
    pslld                    m4, m2, 16
    por                      m4, m0
    mova  [rsp+LoadTmvsStk.xy2], m4
    psubd                    m4, m2, m11
%if %1 == 2
    psrld                    m4, 1
%endif
    vpermd                   m4, m4, [rsp+LoadTmvsStk.rowoff1]
    paddd                    m4, m0
    mova [rsp+LoadTmvsStk.pos2], m4
    ; rp_map[k2 + 1][ref2idx][pos2] = (y1 - y2, x1 - x2)
    psrld                    m4, m6, [rsp+LoadTmvsStk.shift]
    psrld                    m5, m0, [rsp+LoadTmvsStk.shift]
    psubd                    m4, m5
    vpbroadcastd             m9, [pd_1]
    paddd                    m4, m9
    pslld                    m4, 16                 ; k2 + 1
    psubd                    m5, m6, m0
    pand                     m5, m1
    pslld                    m5, 8
    por                      m4, m5
    psubd                    m5, m7, m2
    pand                     m5, m1
    por                      m4, m5
    mova [rsp+LoadTmvsStk.map2], m4

    ; the rest is done per column, in x order, since check_traj_intersect()
    ; and the projections update (and read) rp_traj/rp_map
    mov  [rsp+LoadTmvsStk.s_rr], rrq
    mov   [rsp+LoadTmvsStk.s_x], xd
    mov   [rsp+LoadTmvsStk.s_y], yd
    mov   [rsp+LoadTmvsStk.s_n], nd
    mov  [rsp+LoadTmvsStk.s_lb], lbd
    mov  [rsp+LoadTmvsStk.s_xe], xed
    mov  [rsp+LoadTmvsStk.s_re], red
    mov [rsp+LoadTmvsStk.s_rrstride], rrstrideq
    DEFINE_ARGS tr, tg, ta, po, msk, tc, t, pt, te, tf, hy, sh, lx, xs, kk
    mov                     shd, [rsp+LoadTmvsStk.shift]
    vpbroadcastd            xm2, [pw_2047]
    vpbroadcastd            xm3, [pw_m2047]
.tlane_loop_ss%1:
    tzcnt                    td, mskd
    mov                     lxd, [rsp+LoadTmvsStk.s_x]
    lea                     lxd, [lxq+tq*%1]        ; x
    mov                     tad, [rsp+LoadTmvsStk.cm]
    bt                      tad, td
    jnc .tproj_ss%1

    ; check_traj_intersect(), first part: trajectories through (y, x)
    mov                     tad, [rsp+LoadTmvsStk.am]
    bt                      tad, td
    jnc .tb_ss%1
    shrx                    xsd, lxd, shd
    mov                     pod, [rsp+LoadTmvsStk.rowpos]
    add                     pod, lxd                ; pos
    mov                     kkd, [rsp+LoadTmvsStk.cs_sh]
    sub                     kkd, xsd
    inc                     kkd
    xor                     tad, tad
    test                    kkd, kkd
    cmovs                   kkd, tad
    mov                     tad, [rsp+LoadTmvsStk.ce_sh]
    sub                     tad, xsd
    inc                     tad
    mov                     tcd, 2
    cmp                     tad, tcd
    cmovg                   tad, tcd
    mov  [rsp+LoadTmvsStk.kend], tad
    cmp                     kkd, tad
    jg .tb_ss%1
.ta_loop_ss%1:
    mov                     taq, [rsp+LoadTmvsStk.refmap+kkq*8]
    cmp        word [taq+poq*2], 0x8080             ; INVALID_TRAJ
    je .ta_next_ss%1
    movsx                   ted, byte [taq+poq*2+1]
    movsx                   tfd, byte [taq+poq*2+0]
    add                     ted, lxd                ; x1
    add                     tfd, [rsp+LoadTmvsStk.s_y] ; y1
    mov                     tcd, tfd
    sub                     tcd, [rsp+LoadTmvsStk.rs]
    imul                    tcd, [rsp+LoadTmvsStk.stride]
    add                     tcd, ted                ; pos1
    movzx                   ptd, byte [rsp+LoadTmvsStk.info+tq*4+2] ; ref2
    mov                     ptq, [rsp+LoadTmvsStk.trajp+ptq*8]
    cmp       dword [ptq+tcq*4], 0x2000             ; INVALID_TMV
    jne .ta_next_ss%1
    mov                     tad, [rsp+LoadTmvsStk.sbmask]
    and                     tad, ted                ; x_sb_align
    mov                     tgq, [rsp+LoadTmvsStk.traj_ref1]
    movd                    xm0, [tgq+tcq*4]
    movd                    xm1, [rsp+LoadTmvsStk.mvin+tq*4]
    paddw                   xm0, xm1
    pminsw                  xm0, xm2
    pmaxsw                  xm0, xm3
    movd            [ptq+tcq*4], xm0
    TRAJ_DIV64              xm0, xm1
    movd                    hyd, xm1
    movsx                   tgd, hyw
    sar                     hyd, 16
    add                     tgd, ted                ; x2
    add                     hyd, tfd                ; y2
    mov                     tcd, tgd
    sub                     tcd, tad
    add                     tcd, [rsp+LoadTmvsStk.edge]
    cmp                     tcd, [rsp+LoadTmvsStk.sb2em1]
    ja .ta_next_ss%1
    cmp                     tgd, [rsp+LoadTmvsStk.iw8m1]
    ja .ta_next_ss%1
    mov                     tcd, hyd
    sub                     tcd, [rsp+LoadTmvsStk.ylo]
    cmp                     tcd, [rsp+LoadTmvsStk.yhim1]
    ja .ta_next_ss%1
%if %1 == 2
    and                     tgd, [rsp+LoadTmvsStk.ssmask]
    and                     hyd, [rsp+LoadTmvsStk.ssmask]
%endif
    shrx                    tad, ted, shd
    shrx                    tcd, tgd, shd
    sub                     tad, tcd
    inc                     tad                      ; k2 + 1
    sub                     ted, tgd
    sub                     tfd, hyd
    sub                     hyd, [rsp+LoadTmvsStk.rs]
    imul                    hyd, [rsp+LoadTmvsStk.stride]
    add                     hyd, tgd                ; pos2
    movzx                   tcd, byte [rsp+LoadTmvsStk.info+tq*4+2]
    lea                     tad, [taq+tcq*4]
    mov                     taq, [rsp+LoadTmvsStk.mapt+taq*8]
    mov           [taq+hyq*2+0], tfb
    mov           [taq+hyq*2+1], teb
.ta_next_ss%1:
    inc                     kkd
    cmp                     kkd, [rsp+LoadTmvsStk.kend]
    jle .ta_loop_ss%1

.tb_ss%1:
    ; check_traj_intersect(), second part: trajectories through (y2, x2)
    test byte [rsp+LoadTmvsStk.info+tq*4+3], 2
    jz .tproj_ss%1
    movzx                   tcd, byte [rsp+LoadTmvsStk.info+tq*4+2]
    shl                     tcd, 2
    mov                     pod, [rsp+LoadTmvsStk.pos2+tq*4]
    mov                     taq, [rsp+LoadTmvsStk.mapt+tcq*8+8*0]
    movzx                   ted, word [taq+poq*2]
    mov                     taq, [rsp+LoadTmvsStk.mapt+tcq*8+8*1]
    movzx                   tfd, word [taq+poq*2]
    mov                     taq, [rsp+LoadTmvsStk.mapt+tcq*8+8*2]
    movzx                   tgd, word [taq+poq*2]
    xor                     ted, 0x8080
    xor                     tfd, 0x8080
    xor                     tgd, 0x8080
    or                      ted, tfd
    or                      ted, tgd
    jz .tproj_ss%1
    movzx                   tcd, word [rsp+LoadTmvsStk.xy2+tq*4]
    shrx                    xsd, tcd, shd
    mov                     pod, [rsp+LoadTmvsStk.pos2+tq*4]
    mov                     kkd, [rsp+LoadTmvsStk.cs_sh]
    sub                     kkd, xsd
    inc                     kkd
    xor                     tad, tad
    test                    kkd, kkd
    cmovs                   kkd, tad
    mov                     tad, [rsp+LoadTmvsStk.ce_sh]
    sub                     tad, xsd
    inc                     tad
    mov                     tcd, 2
    cmp                     tad, tcd
    cmovg                   tad, tcd
    mov  [rsp+LoadTmvsStk.kend], tad
    cmp                     kkd, tad
    jg .tproj_ss%1
.tb_loop_ss%1:
    movzx                   tcd, byte [rsp+LoadTmvsStk.info+tq*4+2]
    lea                     tad, [kkq+tcq*4]
    mov                     taq, [rsp+LoadTmvsStk.mapt+taq*8]
    cmp        word [taq+poq*2], 0x8080             ; INVALID_TRAJ
    je .tb_next_ss%1
    movsx                   tgd, byte [taq+poq*2+1]
    movsx                   hyd, byte [taq+poq*2+0]
    movzx                   ted, word [rsp+LoadTmvsStk.xy2+tq*4] ; x1
    add                     tgd, ted                ; x2
    movzx                   tfd, word [rsp+LoadTmvsStk.xy2+tq*4+2] ; y1
    add                     hyd, tfd                ; y2
    mov                     ptd, hyd
    sub                     ptd, [rsp+LoadTmvsStk.rs]
    imul                    ptd, [rsp+LoadTmvsStk.stride]
    add                     ptd, tgd                ; pos2
    mov                     tcq, [rsp+LoadTmvsStk.traj_ref1]
    cmp       dword [tcq+ptq*4], 0x2000             ; INVALID_TMV
    jne .tb_next_ss%1
    mov                     tad, [rsp+LoadTmvsStk.sbmask]
    and                     tad, tgd                ; x_sb_align
    mov                     ted, lxd
    sub                     ted, tad
    add                     ted, [rsp+LoadTmvsStk.edge]
    cmp                     ted, [rsp+LoadTmvsStk.sb2em1]
    ja .tb_next_ss%1
    movzx                   ted, byte [rsp+LoadTmvsStk.info+tq*4+2]
    mov                     teq, [rsp+LoadTmvsStk.trajp+teq*8]
    movd                    xm0, [teq+ptq*4]
    movd                    xm1, [rsp+LoadTmvsStk.mvin+tq*4]
    psubw                   xm0, xm1
    movd            [tcq+ptq*4], xm0
    TRAJ_DIV64              xm0, xm1
    movd                    ted, xm1
    movsx                   tfd, tew
    sar                     ted, 16
    add                     tfd, tgd                ; x3
    add                     ted, hyd                ; y3
    mov                     tcd, tfd
    sub                     tcd, tad
    add                     tcd, [rsp+LoadTmvsStk.edge]
    cmp                     tcd, [rsp+LoadTmvsStk.sb2em1]
    ja .tb_next_ss%1
    cmp                     tfd, [rsp+LoadTmvsStk.iw8m1]
    ja .tb_next_ss%1
    mov                     tcd, ted
    sub                     tcd, [rsp+LoadTmvsStk.ylo]
    cmp                     tcd, [rsp+LoadTmvsStk.yhim1]
    ja .tb_next_ss%1
%if %1 == 2
    and                     tfd, [rsp+LoadTmvsStk.ssmask]
    and                     ted, [rsp+LoadTmvsStk.ssmask]
%endif
    shrx                    tad, tgd, shd
    shrx                    tcd, tfd, shd
    sub                     tad, tcd
    inc                     tad                      ; k3 + 1
    sub                     tgd, tfd
    sub                     hyd, ted
    sub                     ted, [rsp+LoadTmvsStk.rs]
    imul                    ted, [rsp+LoadTmvsStk.stride]
    add                     ted, tfd                ; pos3
    mov                     taq, [rsp+LoadTmvsStk.refmap+taq*8]
    mov           [taq+teq*2+0], hyb
    mov           [taq+teq*2+1], tgb
    sub                     ted, [rsp+LoadTmvsStk.pos0]
    cmp                     ted, 8*%1
    jae .tb_next_ss%1
%if %1 == 2
    shr                     ted, 1
%endif
    mov                     tad, [rsp+LoadTmvsStk.am]
    bts                     tad, ted
    mov    [rsp+LoadTmvsStk.am], tad
.tb_next_ss%1:
    inc                     kkd
    cmp                     kkd, [rsp+LoadTmvsStk.kend]
    jle .tb_loop_ss%1

.tproj_ss%1:
    mov                     tad, [rsp+LoadTmvsStk.pm]
    bt                      tad, td
    jnc .tlane_next_ss%1
    mov                     tgq, [rsp+LoadTmvsStk.rp]
    mov                     tcd, [rsp+LoadTmvsStk.off+tq*4]
    cmp         dword [tgq+tcq], 0x2000             ; INVALID_TMV
    je .tlane_write_ss%1
    cmp byte [rsp+LoadTmvsStk.info+tq*4+1], 0       ; ref2idx == tgt
    je .tlane_next_ss%1
    mov                     ptd, [rsp+LoadTmvsStk.refdist_off+tq*4]
    movzx                   ted, byte [rsp+LoadTmvsStk.info+tq*4]
    cmp               [tgq+ptq], teb
    je .tlane_next_ss%1
.tlane_write_ss%1:
    ; rp_traj[ref][pos1] = mv1
    mov                     ptd, [rsp+LoadTmvsStk.pos1+tq*4]
    mov                     teq, [rsp+LoadTmvsStk.traj_ref1]
    mov                     tfd, [rsp+LoadTmvsStk.tmv1+tq*4]
    mov             [teq+ptq*4], tfd
    ; rp_map[k1 + 1][ref][pos] = (y1 - y, x1 - x)
    mov                     tfd, [rsp+LoadTmvsStk.map1+tq*4]
    mov                     tad, tfd
    shr                     tad, 16
    mov                     taq, [rsp+LoadTmvsStk.refmap+taq*8]
    mov                     pod, [rsp+LoadTmvsStk.rowpos]
    add                     pod, lxd
    mov             [taq+poq*2], tfw
    movsx                   ted, byte [rsp+LoadTmvsStk.info+tq*4+2] ; ref2idx
    test                    ted, ted
    js .tlane_proj_ss%1
    ; rp_traj[ref2idx][pos1] = mv2
    mov                     hyq, [rsp+LoadTmvsStk.trajp+teq*8]
    mov                     tfd, [rsp+LoadTmvsStk.tmv2+tq*4]
    mov             [hyq+ptq*4], tfd
    ; rp_map[k2 + 1][ref2idx][pos2] = (y1 - y2, x1 - x2)
    test byte [rsp+LoadTmvsStk.info+tq*4+3], 1
    jz .tlane_proj_ss%1
    mov                     tfd, [rsp+LoadTmvsStk.map2+tq*4]
    mov                     tad, tfd
    shr                     tad, 16
    lea                     tad, [taq+teq*4]
    mov                     taq, [rsp+LoadTmvsStk.mapt+taq*8]
    mov                     pod, [rsp+LoadTmvsStk.pos2+tq*4]
    mov             [taq+poq*2], tfw
.tlane_proj_ss%1:
    mov                     ted, [rsp+LoadTmvsStk.mv+tq*4]
    mov               [tgq+tcq], ted
    mov                     ptd, [rsp+LoadTmvsStk.refdist_off+tq*4]
    movzx                   ted, byte [rsp+LoadTmvsStk.info+tq*4]
    mov               [tgq+ptq], teb
.tlane_next_ss%1:
    blsr                   mskd, mskd
    jnz .tlane_loop_ss%1

    DEFINE_ARGS rf, rp, rr, x, msk, v, t, o, f, y, n, lb, xe, re, rrstride
    mov                     rfq, [rsp+LoadTmvsStk.rf]
    mov                     rpq, [rsp+LoadTmvsStk.rp]
    mov                     rrq, [rsp+LoadTmvsStk.s_rr]
    mov                      xd, [rsp+LoadTmvsStk.s_x]
    mov                      yd, [rsp+LoadTmvsStk.s_y]
    mov                      nd, [rsp+LoadTmvsStk.s_n]
    mov                     lbd, [rsp+LoadTmvsStk.s_lb]
    mov                     xed, [rsp+LoadTmvsStk.s_xe]
    mov                     red, [rsp+LoadTmvsStk.s_re]
    mov               rrstrideq, [rsp+LoadTmvsStk.s_rrstride]
.tx_next_ss%1:
%if %1 == 1
    mov                     lbd, 0xff
    add                      xd, 8
%else
    add                      xd, 16
%endif
    cmp                      xd, xed
    jl .tx_loop_ss%1
%endmacro

struc LoadTmvsStk
    .col_start8:                resd 8
    .w8m1:                      resd 8
    .edge:                      resd 8
    .sb2em1:                    resd 8
    .ssmask:                    resd 8
    .sbmask:                    resd 8
    .rowtab:                    resd 8
    .rowoff:                    resd 8
    .rowoff1:                   resd 8
    .off:                       resd 8
    .refdist_off:               resd 8
    .mv:                        resd 8
    .info:                      resd 8
    .pbuf:                      resb 160 * 2
    .iw8m1:                     resd 8
    .sf1:                       resd 8
    .pos1:                      resd 8
    .map1:                      resd 8
    .tmv1:                      resd 8
    .tmv2:                      resd 8
    .map2:                      resd 8
    .pos2:                      resd 8
    .mvin:                      resd 8
    .xy2:                       resd 8
    .mapt:                      resq 7 * 4
    .shift:                     resq 2
    .trajp:                     resq 7
    .refmap:                    resq 4
    .traj_ref1:                 resq 1
    .rf:                        resq 1
    .s_rr:                      resq 1
    .s_rrstride:                resq 1
    .rrstride_m:                resq 1
    .lbm:                       resd 1
    .cs_sh:                     resd 1
    .ce_sh:                     resd 1
    .ref:                       resd 1
    .ylo:                       resd 1
    .yhim1:                     resd 1
    .rowpos:                    resd 1
    .kend:                      resd 1
    .pm:                        resd 1
    .cm:                        resd 1
    .s_x:                       resd 1
    .s_y:                       resd 1
    .s_n:                       resd 1
    .s_lb:                      resd 1
    .s_xe:                      resd 1
    .s_re:                      resd 1
    .am:                        resd 1
    .pos0:                      resd 1
    .ndir16:                    resq 2
    .dir8:                      resq 2
    .rp:                        resq 1
    .stride:                    resq 1
    .rs6:                       resq 1
    .rs:                        resd 1
    .re:                        resd 1
    .ce:                        resd 1
    .ss:                        resd 1
    .xs:                        resd 1
    .ixm:                       resd 1
    alignb 32
    .pd_2047:                   resd 8
    .pd_8192:                   resd 8
endstruc

INIT_YMM avx2
cglobal load_tmvs_refs, 5, 15, 16, 0-LoadTmvsStk_size, \
                        rf, rp, stride, traj, map, cs, ce, rs, re, ss
    mov                     csd, csm
    mov                     ced, cem
    mov                     rsd, rsm
    mov                     red, rem
    mov                     ssd, ssm
    mov    [rsp+LoadTmvsStk.rp], rpq
    mov [rsp+LoadTmvsStk.stride], strideq
    mov    [rsp+LoadTmvsStk.rs], rsd
    mov    [rsp+LoadTmvsStk.re], red
    mov    [rsp+LoadTmvsStk.ce], ced
    mov    [rsp+LoadTmvsStk.ss], ssd
    ; copy the rp_traj/rp_map pointers, since we need their registers
    cmp dword [rfq+refmvs_frame.mv_traj], 0
    je .copy_done
    movu                     m0, [trajq+8*0]
    movu                    xm1, [trajq+8*4]
    movq                    xm2, [trajq+8*6]
    movu [rsp+LoadTmvsStk.trajp+8*0], m0
    movu [rsp+LoadTmvsStk.trajp+8*4], xm1
    movq [rsp+LoadTmvsStk.trajp+8*6], xm2
    ; rp_map[k][n] is stored at mapt[n * 4 + k]
    movu                     m0, [mapq+8*0]         ; k=0, n=0-3
    movu                     m1, [mapq+8*7]         ; k=1, n=0-3
    movu                     m2, [mapq+8*14]        ; k=2, n=0-3
    punpcklqdq               m3, m0, m1             ; n=0, 2
    punpckhqdq               m0, m1                 ; n=1, 3
    punpckhqdq               m1, m2, m2
    vperm2i128               m4, m3, m2, 0x20
    vperm2i128               m3, m2, 0x31
    vperm2i128               m5, m0, m1, 0x20
    vperm2i128               m0, m1, 0x31
    mova [rsp+LoadTmvsStk.mapt+32*0], m4
    mova [rsp+LoadTmvsStk.mapt+32*1], m5
    mova [rsp+LoadTmvsStk.mapt+32*2], m3
    mova [rsp+LoadTmvsStk.mapt+32*3], m0
    movu                     m0, [mapq+8*3]         ; k=0, n=3-6
    movu                     m1, [mapq+8*10]        ; k=1, n=3-6
    movu                     m2, [mapq+8*17]        ; k=2, n=3-6
    punpcklqdq               m3, m0, m1             ; n=3, 5
    punpckhqdq               m0, m1                 ; n=4, 6
    punpckhqdq               m1, m2, m2
    vperm2i128               m3, m2, 0x31
    vperm2i128               m5, m0, m1, 0x20
    vperm2i128               m0, m1, 0x31
    mova [rsp+LoadTmvsStk.mapt+32*4], m5
    mova [rsp+LoadTmvsStk.mapt+32*5], m3
    mova [rsp+LoadTmvsStk.mapt+32*6], m0
.copy_done:
    dec                     ssd
    sub                     red, rsd
    add                     red, ssd
    shrx                    rsd, red, ssd           ; number of rows
    shlx                strideq, strideq, ssq       ; stride * sample_step
    lea                     ssd, [ssq*8+8]          ; mfmv_sbsz8 = 8 * sample_step
    DEFINE_ARGS rf, rp, stride, traj, map, cs, ce, h, w, sb, ptr, y, i, bytes, rpstride

    ; rp_proj[y][x].mv = INVALID_TMV
    ; since we only use every other line/column if sample_step == 2, and
    ; the values in between are ignored, we write all columns of each line
    ; that we touch. Also, tiles are 8-aligned, so we can round col_end8 up
    ; to a multiple of 8.
    vpbroadcastd             m0, [pw_mv_invalid]
    lea               rpstrideq, [strideq*5]        ; rp_proj row stride
    lea                      wd, [csq*5]
    and                      wd, ~31                ; (x >> 5) * 160 + (x & 31) * 4
    add                     rpq, wq
    mov                      wd, ced
    sub                      wd, csd
    test                    csd, 24
    jz .clear.rp_proj.x32
    test                    csd, 8
    jz .clear.rp_proj.x16
    call .clear.rp_proj.w8
    jle .clear.rp_proj.end                          ; flags from sub in .w8
    test                    csd, 16
    jnz .clear.rp_proj.skip_refdist                 ; x is now 32-aligned
    cmp                      wd, 8                  ; x is now 16-aligned
    jle .clear.rp_proj.tail_w8
.clear.rp_proj.x16:
    cmp                      wd, 16
    jle .clear.rp_proj.tail
    call .clear.rp_proj.w16
.clear.rp_proj.skip_refdist:
    add                     rpq, 32

.clear.rp_proj.x32:
    ; full 32-column blocks, including the last block if it has 25-31
    ; columns left
    lea                  bytesd, [wq+7]
    and                  bytesd, ~31
    jz .clear.rp_proj.tail
    sub                      wd, bytesd
    lea                  bytesd, [bytesq*5]         ; bytes in full blocks
    add                     rpq, bytesq
    neg                  bytesq
    mov                    ptrq, rpq
    mov                      yd, hd
.clear.rp_proj.x32_yloop:
    mov                      iq, bytesq
.clear.rp_proj.x32_xloop:
    movu         [ptrq+iq+32*0], m0
    movu         [ptrq+iq+32*1], m0
    movu         [ptrq+iq+32*2], m0
    movu         [ptrq+iq+32*3], m0
    add                      iq, 32 * 5
    jl .clear.rp_proj.x32_xloop
    add                    ptrq, rpstrideq
    dec                      yd
    jg .clear.rp_proj.x32_yloop
    test                     wd, wd
    jle .clear.rp_proj.end

.clear.rp_proj.tail:
    cmp                      wd, 8
    jle .clear.rp_proj.tail_w8
    call .clear.rp_proj.w16
    jle .clear.rp_proj.end                          ; flags from sub in .w16
.clear.rp_proj.tail_w8:
    call .clear.rp_proj.w8
    jmp .clear.rp_proj.end

.clear.rp_proj.w8:
    mov                    ptrq, rpq
    mov                      yd, hd
.clear.rp_proj.w8_loop:
    movu                 [ptrq], m0
    add                    ptrq, rpstrideq
    dec                      yd
    jg .clear.rp_proj.w8_loop
    add                     rpq, 32
    sub                      wd, 8
    ret

.clear.rp_proj.w16:
    mov                    ptrq, rpq
    mov                      yd, hd
.clear.rp_proj.w16_loop:
    movu            [ptrq+32*0], m0
    movu            [ptrq+32*1], m0
    add                    ptrq, rpstrideq
    dec                      yd
    jg .clear.rp_proj.w16_loop
    add                     rpq, 64
    sub                      wd, 16
    ret

.clear.rp_proj.end:
    cmp dword [rfq+refmvs_frame.mv_traj], 0
    je .clear.end

    ; rp_traj[n][y][x] = INVALID_TMV
    DEFINE_ARGS rf, xoff, stride, traj, map, cs, ce, h, w, sb, ptr, y, i, bytes, n
    lea                   xoffd, [csq*4]
    mov                      wd, ced
    sub                      wd, csd
    test                    csd, 24
    jz .clear.rp_traj.x32
    test                    csd, 8
    jz .clear.rp_traj.x16
    call .clear.rp_traj.w8
    jle .clear.rp_traj.end                          ; flags from sub in .w8
    test                    csd, 16
    jnz .clear.rp_traj.x32                          ; x is now 32-aligned
.clear.rp_traj.x16:
    cmp                      wd, 24
    jle .clear.rp_traj.tail
    call .clear.rp_traj.w16

.clear.rp_traj.x32:
    ; full 32-column blocks, including the last block if it has 25-31
    ; columns left
    lea                  bytesd, [wq+7]
    and                  bytesd, ~31
    jz .clear.rp_traj.tail
    sub                      wd, bytesd
    shl                  bytesd, 2                  ; bytes in full blocks
    add                   xoffq, bytesq
    xor                      nd, nd
.clear.rp_traj.x32_nloop:
    mov                    ptrq, [trajq+nq*8]
    add                    ptrq, xoffq
    mov                      yd, hd
.clear.rp_traj.x32_yloop:
    mov                      iq, bytesq
    neg                      iq
.clear.rp_traj.x32_xloop:
    movu         [ptrq+iq+32*0], m0
    movu         [ptrq+iq+32*1], m0
    movu         [ptrq+iq+32*2], m0
    movu         [ptrq+iq+32*3], m0
    sub                      iq, -32 * 4
    jl .clear.rp_traj.x32_xloop
    lea                    ptrq, [ptrq+strideq*4]
    dec                      yd
    jg .clear.rp_traj.x32_yloop
    inc                      nd
    cmp                      nd, [rfq+refmvs_frame.n_refs]
    jl .clear.rp_traj.x32_nloop
    test                     wd, wd
    jle .clear.rp_traj.end

.clear.rp_traj.tail:
    cmp                      wd, 8
    jle .clear.rp_traj.tail_w8
    call .clear.rp_traj.w16
    jle .clear.rp_traj.end                          ; flags from sub in .w16
.clear.rp_traj.tail_w8:
    call .clear.rp_traj.w8
    jmp .clear.rp_traj.end

.clear.rp_traj.w8:
    xor                      nd, nd
.clear.rp_traj.w8_nloop:
    mov                    ptrq, [trajq+nq*8]
    add                    ptrq, xoffq
    mov                      yd, hd
.clear.rp_traj.w8_yloop:
    movu                 [ptrq], m0
    lea                    ptrq, [ptrq+strideq*4]
    dec                      yd
    jg .clear.rp_traj.w8_yloop
    inc                      nd
    cmp                      nd, [rfq+refmvs_frame.n_refs]
    jl .clear.rp_traj.w8_nloop
    add                   xoffq, 32
    sub                      wd, 8
    ret

.clear.rp_traj.w16:
    xor                      nd, nd
.clear.rp_traj.w16_nloop:
    mov                    ptrq, [trajq+nq*8]
    add                    ptrq, xoffq
    mov                      yd, hd
.clear.rp_traj.w16_yloop:
    movu            [ptrq+32*0], m0
    movu            [ptrq+32*1], m0
    lea                    ptrq, [ptrq+strideq*4]
    dec                      yd
    jg .clear.rp_traj.w16_yloop
    inc                      nd
    cmp                      nd, [rfq+refmvs_frame.n_refs]
    jl .clear.rp_traj.w16_nloop
    add                   xoffq, 64
    sub                      wd, 16
    ret

.clear.rp_traj.end:
    ; rp_map[k][n][y][x] = INVALID_TRAJ
    DEFINE_ARGS rf, xoff, stride, off, map, cs, ce, h, w, sb, ptr, y, i, bytes, n
    vpbroadcastd             m1, [pb_128]
    lea                     ced, [ceq+sbq-1]
    mov                    offd, sbd
    neg                    offd                     ; k * mfmv_sbsz8, k = -1
    and                     ced, offd               ; align col_end8
.clear.rp_map.kloop:
    mov                   xoffd, csd
    sub                   xoffd, offd
    xor                      wd, wd
    test                  xoffd, xoffd
    cmovs                 xoffd, wd                 ; x_start
    mov                      wd, ced
    sub                      wd, offd
    cmp                      wd, [rfq+refmvs_frame.iw8]
    cmovg                    wd, [rfq+refmvs_frame.iw8] ; x_end
    sub                      wd, xoffd
    jle .clear.rp_map.knext
    add                   xoffd, xoffd
    test                  xoffd, 24 * 2
    jz .clear.rp_map.x32
    test                  xoffd, 8 * 2
    jz .clear.rp_map.x16
    call .clear.rp_map.w8
    jle .clear.rp_map.knext                         ; flags from sub in .w8
    test                  xoffd, 16 * 2
    jz .clear.rp_map.x32                            ; x is now 32-aligned
.clear.rp_map.x16:
    cmp                      wd, 24
    jle .clear.rp_map.tail
    call .clear.rp_map.w16

.clear.rp_map.x32:
    ; full 32-column blocks, including the last block if it has 25-31
    ; columns left
    lea                  bytesd, [wq+7]
    and                  bytesd, ~31
    jz .clear.rp_map.tail
    sub                      wd, bytesd
    add                  bytesd, bytesd             ; bytes in full blocks
    add                   xoffq, bytesq
    xor                      nd, nd
.clear.rp_map.x32_nloop:
    mov                    ptrq, [mapq+nq*8]
    add                    ptrq, xoffq
    mov                      yd, hd
.clear.rp_map.x32_yloop:
    mov                      iq, bytesq
    neg                      iq
.clear.rp_map.x32_xloop:
    movu         [ptrq+iq+32*0], m1
    movu         [ptrq+iq+32*1], m1
    add                      iq, 32 * 2
    jl .clear.rp_map.x32_xloop
    lea                    ptrq, [ptrq+strideq*2]
    dec                      yd
    jg .clear.rp_map.x32_yloop
    inc                      nd
    cmp                      nd, [rfq+refmvs_frame.n_refs]
    jl .clear.rp_map.x32_nloop
    test                     wd, wd
    jle .clear.rp_map.knext

.clear.rp_map.tail:
    cmp                      wd, 8
    jle .clear.rp_map.tail_w8
    call .clear.rp_map.w16
    jle .clear.rp_map.knext                         ; flags from sub in .w16
.clear.rp_map.tail_w8:
    call .clear.rp_map.w8
    jmp .clear.rp_map.knext

.clear.rp_map.w8:
    xor                      nd, nd
.clear.rp_map.w8_nloop:
    mov                    ptrq, [mapq+nq*8]
    add                    ptrq, xoffq
    mov                      yd, hd
.clear.rp_map.w8_yloop:
    movu                 [ptrq], xm1
    lea                    ptrq, [ptrq+strideq*2]
    dec                      yd
    jg .clear.rp_map.w8_yloop
    inc                      nd
    cmp                      nd, [rfq+refmvs_frame.n_refs]
    jl .clear.rp_map.w8_nloop
    add                   xoffq, 16
    sub                      wd, 8
    ret

.clear.rp_map.w16:
    xor                      nd, nd
.clear.rp_map.w16_nloop:
    mov                    ptrq, [mapq+nq*8]
    add                    ptrq, xoffq
    mov                      yd, hd
.clear.rp_map.w16_yloop:
    movu                 [ptrq], m1
    lea                    ptrq, [ptrq+strideq*2]
    dec                      yd
    jg .clear.rp_map.w16_yloop
    inc                      nd
    cmp                      nd, [rfq+refmvs_frame.n_refs]
    jl .clear.rp_map.w16_nloop
    add                   xoffq, 32
    sub                      wd, 16
    ret

.clear.rp_map.knext:
    add                    mapq, 7 * 8
    add                    offd, sbd
    cmp                    offd, sbd
    jle .clear.rp_map.kloop
    sub                    mapq, 3 * 7 * 8

.clear.end:
    cmp dword [rfq+refmvs_frame.n_mfmvs], 0
    je .end
    vpbroadcastd             m0, [pd_2047]
    vpbroadcastd             m1, [pd_8192]
    mova [rsp+LoadTmvsStk.pd_2047], m0
    mova [rsp+LoadTmvsStk.pd_8192], m1

    ; project the reference frames' motion vectors into rp_proj
    mov    [rsp+LoadTmvsStk.rf], rfq
    DEFINE_ARGS rf, rp, rr, x, msk, cs, t, o, f, y, n, lb, xe, re, rrstride
    mov                     rpq, [rsp+LoadTmvsStk.rp]
    mov                      fq, [rsp+LoadTmvsStk.stride]
    mov                      td, fd
    imul                     td, [rsp+LoadTmvsStk.ss]
    movd                    xm0, td
    vpbroadcastd             m0, xm0
    pmovzxbd                 m1, [pb_0to7]
    pmulld                   m1, m0
    mova [rsp+LoadTmvsStk.rowtab], m1               ; k * sample_step * stride
    lea                      fq, [fq*3]
    add                      fq, fq                 ; stride * 6
    mov                     red, [rsp+LoadTmvsStk.rs]
    mov                      tq, fq
    imul                     tq, req
    mov   [rsp+LoadTmvsStk.rs6], tq                 ; row_start8 * stride * 6
    mov                     red, [rsp+LoadTmvsStk.ss]
    mov               rrstrideq, fq
    imul              rrstrideq, req                ; rp_ref row stride
    mov [rsp+LoadTmvsStk.rrstride_m], rrstrideq
    lea                      tq, [req*8]            ; mfmv_sbsz8 = 8 * sample_step
    mov                      od, red
    neg                      od
    movd                    xm0, od
    vpbroadcastd             m0, xm0
    mova [rsp+LoadTmvsStk.ssmask], m0
    mov                      od, td
    neg                      od
    movd                    xm0, od
    vpbroadcastd             m0, xm0
    mova [rsp+LoadTmvsStk.sbmask], m0
    mov                      fd, [rfq+refmvs_frame.mfmv_edge]
    movd                    xm0, fd
    vpbroadcastd             m0, xm0
    mova [rsp+LoadTmvsStk.edge], m0
    lea                      td, [tq+fq*2-1]
    movd                    xm0, td
    vpbroadcastd             m0, xm0
    mova [rsp+LoadTmvsStk.sb2em1], m0
    movd                    xm0, csd
    vpbroadcastd             m0, xm0
    mova [rsp+LoadTmvsStk.col_start8], m0
    mov                     xed, [rsp+LoadTmvsStk.ce]
    lea                      td, [xeq-1]
    sub                      td, csd
    movd                    xm0, td
    vpbroadcastd             m0, xm0
    mova [rsp+LoadTmvsStk.w8m1], m0
    mov                      td, csd
    sub                      td, fd
    xor                      od, od
    test                     td, td
    cmovs                    td, od
    mov    [rsp+LoadTmvsStk.xs], td                 ; col_start8i
    mov                      td, [rfq+refmvs_frame.mfmv_k_shift]
    mov [rsp+LoadTmvsStk.shift], tq
    shrx                     od, csd, td
    mov [rsp+LoadTmvsStk.cs_sh], od
    mov                      od, xed
    dec                      od
    shrx                     od, od, td
    mov [rsp+LoadTmvsStk.ce_sh], od
    mov                      td, [rfq+refmvs_frame.iw8]
    dec                      td
    movd                    xm0, td
    vpbroadcastd             m0, xm0
    mova [rsp+LoadTmvsStk.iw8m1], m0
    add                     xed, fd
    cmp                     xed, [rfq+refmvs_frame.iw8]
    cmovg                   xed, [rfq+refmvs_frame.iw8] ; col_end8i
    mov                     red, [rsp+LoadTmvsStk.re]
    pmovzxbd                m15, [pb_0to7]
    cmp dword [rsp+LoadTmvsStk.ss], 1
    je .lanes_done
    paddd                   m15, m15                ; sample_step=2: x = 0, 2, ..., 14
.lanes_done:
    DEFINE_ARGS rf, rp, rr, x, msk, v, t, o, f, y, n, lb, xe, re, rrstride

    xor                      nd, nd
    mov dword [rsp+LoadTmvsStk.ixm], 0
.mfmv_loop:
    cmp byte [rfq+refmvs_frame.mfmv_ref2cur+nq], -32 ; INVALID_REF2CUR
    je .mfmv_next
    lea                      td, [nq*3]
    movzx                    od, byte [rfq+refmvs_frame.mfmv+tq+0] ; ref
    mov   [rsp+LoadTmvsStk.ref], od
    mov                      vd, od
    shl                      vd, 5
    movu                     m0, [rsp+LoadTmvsStk.mapt+vq]
    movu [rsp+LoadTmvsStk.refmap], m0               ; rp_map[k][ref]
    mov                      vq, [rsp+LoadTmvsStk.trajp+oq*8]
    mov [rsp+LoadTmvsStk.traj_ref1], vq
    mov                     rrq, [rfq+refmvs_frame.rp_ref]
    mov                     rrq, [rrq+oq*8]
    add                     rrq, [rsp+LoadTmvsStk.rs6]
    movsx                    od, byte [rfq+refmvs_frame.mfmv+tq+1] ; tgt
    movzx                    fd, byte [rfq+refmvs_frame.mfmv+tq+2] ; dir
    mov                      vd, 127                ; never matches ref2idx
    cmp                      od, -1
    cmove                    od, vd
    mov                      td, fd
    shl                      td, 4
    xor                      td, 16                 ; 16 * (1 - dir)
    mov [rsp+LoadTmvsStk.ndir16], tq
    lea                      td, [fq*8]
    mov  [rsp+LoadTmvsStk.dir8], tq

    ; per-b_ref lookup tables for this mfmv:
    ; - m14: -mfmv_ref2sf[n][b_ref][0]
    ; - m13: bits 0-7: abs(ref2ref), bits 8-15: 0xff if ref2idx == tgt,
    ;        bits 16-23: ref2idx, bit 29: ref2idx == -1, bit 30: negate mv
    ;        (ref2ref < 0), bit 31: skip (invalid ref2ref or ref2ref has the
    ;        wrong sign for dir)
    ; - LoadTmvsStk.sf1: mfmv_ref2sf[n][b_ref][1]
    neg                      fd
    movd                    xm2, fd
    vpbroadcastd             m2, xm2                ; dir ? -1 : 0
    imul                     td, nd, 7
    pmovsxbd                 m0, [rfq+refmvs_frame.mfmv_ref2ref+tq]
    pmovsxbd                 m1, [rfq+refmvs_frame.mfmv_ref2idx+tq]
    pxor                     m3, m0, m2
    psubd                    m3, m2                 ; dir ? -ref2ref : ref2ref
    psrad                    m3, 31
    vpbroadcastd             m7, [pd_m128]
    pcmpeqd                  m4, m0, m7             ; INVALID_REF2REF
    por                      m3, m4
    pslld                    m3, 31
    psrad                    m4, m0, 31
    pslld                    m4, 31
    psrld                    m4, 1
    por                      m3, m4
    pabsd                    m0, m0
    por                      m3, m0
    vpbroadcastd             m7, [pd_255]
    pand                     m5, m1, m7
    pslld                    m5, 16
    por                      m3, m5
    pcmpeqd                  m5, m5
    pcmpeqd                  m5, m1
    pslld                    m5, 31
    psrld                    m5, 2
    por                      m3, m5
    movd                    xm4, od
    vpbroadcastd             m4, xm4
    pcmpeqd                  m1, m4
    psrld                    m1, 24
    pslld                    m1, 8
    por                     m13, m3, m1
    imul                     td, nd, 7 * 2 * 4
    pmovzxbd                 m5, [pb_02460246]
    vpermd                   m0, m5, [rfq+refmvs_frame.mfmv_ref2sf+tq+32*0]
    vpermd                   m1, m5, [rfq+refmvs_frame.mfmv_ref2sf+tq+32*1]
    vinserti128              m0, xm1, 1
    pxor                     m1, m1
    psubd                   m14, m1, m0
    ; as (sf & 0x7fff, (sf >> 15) << 11) words, see PROJ_POS_W
    psrad                    m0, m14, 15
    pslld                    m0, 27
    vpbroadcastd             m6, [pd_0x7fff]
    pand                    m14, m6
    por                     m14, m0
    pmovzxbd                 m5, [pb_13571357]
    vpermd                   m0, m5, [rfq+refmvs_frame.mfmv_ref2sf+tq+32*0]
    vpermd                   m1, m5, [rfq+refmvs_frame.mfmv_ref2sf+tq+32*1]
    vinserti128              m0, xm1, 1
    psrad                    m1, m0, 15
    pslld                    m1, 27
    pand                     m0, m6
    por                      m0, m1
    mova  [rsp+LoadTmvsStk.sf1], m0

    mov                      yd, [rsp+LoadTmvsStk.rs]
.y_loop:
    ; valid y1 range: [y & ~(sb - 1), min((y & ~(sb - 1)) + sb, ih8))
    movd                   xm12, yd
    vpbroadcastd            m12, xm12
    mov                      td, [rsp+LoadTmvsStk.ss]
    shl                      td, 3                  ; mfmv_sbsz8
    mov                      od, td
    neg                      od
    and                      od, yd                 ; y_proj_start
    movd                   xm11, od
    vpbroadcastd            m11, xm11
    mov                      fd, [rfq+refmvs_frame.ih8]
    sub                      fd, od
    cmp                      fd, td
    cmovg                    fd, td
    dec                      fd
    movd                   xm10, fd
    vpbroadcastd            m10, xm10
    mov   [rsp+LoadTmvsStk.ylo], od
    mov [rsp+LoadTmvsStk.yhim1], fd
    mov                      td, yd
    sub                      td, [rsp+LoadTmvsStk.rs]
    imul                     td, [rsp+LoadTmvsStk.stride]
    mov [rsp+LoadTmvsStk.rowpos], td
    mov                      td, od
    sub                      td, [rsp+LoadTmvsStk.rs]
    imul                     td, [rsp+LoadTmvsStk.stride]
    movd                    xm0, td
    vpbroadcastd             m0, xm0
    paddd                    m0, [rsp+LoadTmvsStk.rowtab]
    mova [rsp+LoadTmvsStk.rowoff1], m0              ; (y_proj_start + k * sample_step - row_start8) * stride
    pslld                    m1, m0, 2
    paddd                    m0, m1
    mova [rsp+LoadTmvsStk.rowoff], m0               ; (y_proj_start + k * sample_step - row_start8) * stride * 5

    mov                      xd, [rsp+LoadTmvsStk.xs]
    cmp dword [rsp+LoadTmvsStk.ss], 1
    jne .x_ss2
    ; col_start8i is 4-aligned
    mov                     lbd, xd
    and                      xd, ~7
    and                     lbd, 7
    mov                      td, 0xff
    shlx                    lbd, td, lbd            ; valid lanes in first chunk
    cmp dword [rfq+refmvs_frame.mv_traj], 0
    jne .tx_ss1
    mov   [rsp+LoadTmvsStk.lbm], lbd
    LOAD_TMVS_PROJ_ROW        1
    jmp .x_done
.tx_ss1:
    LOAD_TMVS_PROJ_ROW_TRAJ   1
    jmp .x_done
.x_ss2:
    ; col_start8i is 16-aligned
    mov                     lbd, 0xff
    cmp dword [rfq+refmvs_frame.mv_traj], 0
    jne .tx_ss2
    mov   [rsp+LoadTmvsStk.lbm], lbd
    LOAD_TMVS_PROJ_ROW        2
    jmp .x_done
.tx_ss2:
    LOAD_TMVS_PROJ_ROW_TRAJ   2
.x_done:
    add                     rrq, [rsp+LoadTmvsStk.rrstride_m]
    add                      yd, [rsp+LoadTmvsStk.ss]
    cmp                      yd, red
    jl .y_loop
    mov dword [rsp+LoadTmvsStk.ixm], 0xff
.mfmv_next:
    inc                      nd
    cmp                      nd, [rfq+refmvs_frame.n_mfmvs]
    jl .mfmv_loop
.end:
    RET
