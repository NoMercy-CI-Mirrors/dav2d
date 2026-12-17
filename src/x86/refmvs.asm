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

pw_warp_off_w16: times 2 dw 1, 1
                 times 2 dw 3, 1
                 times 2 dw 1, 5
                 times 2 dw 3, 5
pw_warp_off_w32: times 2 dw 1, 1
                 times 2 dw 3, 1
                 times 2 dw 1, 3
                 times 2 dw 3, 3
pw_warp_off_w64: times 2 dw 1, 1
                 times 2 dw 3, 1
                 times 2 dw 9, 1
                 times 2 dw 11, 1
pw_gcwarp_off_w8: times 4 dw 1, 1
                  times 4 dw 1, 5
pw_gcwarp_off_w16: times 4 dw 1, 1
                   times 4 dw 5, 1

; the following pairs need to be immediately adjacent
pw_cwarp_off_w8: times 2 dw 1, 1
pw_warp_off_w8: times 2 dw 1, 1
                times 4 dw 1, 3
pw_cwarp_off_w16top: times 2 dw -3, 1
pw_warp_off_w16top: times 2 dw -3, 1
                    times 4 dw -1, 1
pw_cwarp_off_w16bot: times 2 dw 1, -1
pw_warp_off_w16bot: times 2 dw 1, -1
                    times 4 dw 3, -1

pd_65536_0_0_65536: dd 65536, 0, 0, 65536
pd_0_1: dd 0, 1

pb_128: times 4 db 128
pw_m128: times 2 dw -128
pw_2080: times 2 dw 2080
pd_2: dd 2
pd_4: dd 4
pd_1024: dd 1024
pd_0xffff: dd 0xffff
pd_0x20000: dd 0x20000
pd_0x40000: dd 0x40000

%macro JMP_TABLE 2-*
    %xdefine %%prefix mangle(private_prefix %+ _%1)
    %1_table:
    %xdefine %%base %1_table
    %rep %0 - 1
        dd %%prefix %+ .%2 - %%base
        %rotate 1
    %endrep
%endmacro

JMP_TABLE splat_mv_avx2, t1, t1, t2, t4, t8, t16, t32
JMP_TABLE splat_warpmv_avx2, gmv_t1, gmv_t2, gmv_t4, gmv_t8, gmv_t16, gmv_t16, \
                             t1, t2, t4, t8, t16, t16
JMP_TABLE splat_comp_warpmv_avx2, gmv_t1, gmv_t2, gmv_t4, gmv_t8, gmv_t8, gmv_t8, \
                                  t1, t2, t4, t8, t8, t8
JMP_TABLE splat_comp_wedgemv_avx2, t1, t2, t4, t8
JMP_TABLE update_temporal_avx2, s1_w1, s1_w2, s1_w4, s1_w8, s2_w1, s2_w2, s2_w4, s2_w8

SECTION .text

%define m(x) mangle(private_prefix %+ _ %+ x %+ SUFFIX)

%if WIN64
DECLARE_REG_TMP 5, 8
%else
DECLARE_REG_TMP 8, 9
%endif

INIT_YMM avx2
cglobal splat_mv, 5, 8, 3, sdst, ssrc, tdst, toff, tstride, bw4, bh4, tmv, tref
    test         tdstq, tdstq
    jz .spatial

    ; temporal loop
    vpbroadcastd    m0, tmvm
    vpbroadcastw    m1, trefm
    lea             t0, [.spatial]
.temporal:
    lea             r6, [splat_mv_avx2_table]
    tzcnt          r7d, bw4m
    movsxd          r7, [r6+r7*4]
    add             r7, r6
    mov           bh4d, bh4m
    lea       tstrideq, [tstrideq*3]
    inc           bh4d
    shr           bh4d, 1
    jmp             r7

.t1:
    movd   [tdstq+32*0+toffq*4], xm0
    pextrw [tdstq+32*4+toffq*2], xm1, 0
    lea         tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jg .t1
    jmp            t0

.t2:
    movq [tdstq+32*0+toffq*4], xm0
    movd [tdstq+32*4+toffq*2], xm1
    lea         tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jg .t2
    jmp            t0

.t4:
    movu [tdstq+32*0+toffq*4], xm0
    movq [tdstq+32*4+toffq*2], xm1
    lea         tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jg .t4
    jmp            t0

.t8:
    mova [tdstq+32*0+toffq*4], m0
    mova [tdstq+32*4+toffq*2], xm1
    lea         tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jg .t8
    jmp            t0

.t16:
    mova [tdstq+32*0+toffq*4], m0
    mova [tdstq+32*1+toffq*4], m0
    mova [tdstq+32*4+toffq*2], m1
    lea         tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jg .t16
    jmp            t0

.t32:
    mova [tdstq+32*0], m0
    mova [tdstq+32*1], m0
    mova [tdstq+32*2], m0
    mova [tdstq+32*3], m0
    mova [tdstq+32*4], m1
    mova [tdstq+32*5], m1
    lea         tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jg .t32
    jmp            t0

.spatial:
    mova            m0, [ssrcq]
    mov           bh4d, bh4m
    cmp     dword bw4m, 2
    jg .s3
    je .s2
    ; fall-through
.s1:
    mova  [sdstq+64*0], m0
    add          sdstq, 128*64
    dec           bh4d
    jg .s1
    RET
.s2:
    mova  [sdstq+64*0], m0
    mova  [sdstq+64*1], m0
    add          sdstq, 128*64
    dec           bh4d
    jg .s2
    RET
.s3:
    ; fall-through
    rorx          bw4d, bw4m, 26
    add          sdstq, bw4q
    neg           bw4q
    dec           bh4d
    jz .last_line
.s3_loop:
    mova  [sdstq-64*3], m0
    mova  [sdstq-64*2], m0
    mova  [sdstq-64*1], m0
    add          sdstq, 128*64
    dec           bh4d
    jg .s3_loop
    ; fall-through
.last_line:
    mova [sdstq+bw4q+64*0], m0
    mova [sdstq+bw4q+64*1], m0
    mova [sdstq+bw4q+64*2], m0
    mova [sdstq+bw4q+64*3], m0
    add           bw4q, 64*4
    jl .last_line
    RET

struc refmvs_block
    .mv:  resd 4
    .ref: resb 2
    .bs:  resb 1
    .mf:  resb 1
    .bx4: resw 1
    .by4: resw 1
    .lmv: resd 4
    .mat: resd 6
endstruc

INIT_YMM avx2
cglobal splat_warpmv, 5, 8, 3, sdst, ssrc, tdst, toff, tstride, bw4, bh4, tref, mat
    test byte [ssrcq+refmvs_block.mf], 2
    jz .gmv

    test         tdstq, tdstq
    jz .spatial_only
    cmp          matmp, 0
    jz .fullpel
    ; fall-through to spatial+temporal warp matrix code

    tzcnt          t0d, bw4m
    mov           bh4d, bh4m
    mova            m0, [ssrcq+ 0]
    mova            m1, [ssrcq+32]
    vpbroadcastw    m2, trefm                       ; t_src.ref
%if WIN64
    PUSH            r8
    %assign regs_used regs_used+1
    ALLOC_STACK mmsize*4, 16
%else
    ALLOC_STACK 0-mmsize*4, 16
%endif
    pxor          xm13, xm13
    punpcklbw       m2, m13

    vbroadcasti128  m5, [pd_65536_0_0_65536]
    vbroadcasti128  m4, [ssrcq+refmvs_block.mat+8]  ; mat[2-5]
    vpbroadcastd    m3, [ssrcq+refmvs_block.bx4]    ; bx4, by4 as words
                                                    ; range is 0..0x3fff-w/h
    psubd           m4, m5                          ; m2-0x10000,m3,m4,m5-0x10000
                                                    ; range is -0x7fc0,+0x7fc0
    vpbroadcastq    m5, [ssrcq+refmvs_block.mat]    ; mat[0-1]
    packssdw        m4, m4                          ; dword->word (and duplicate)
    vpbroadcastd    m6, [pd_1024]
    psrad           m5, 2                           ; mat[0-1] >> 2
    vpbroadcastd   m12, [pw_2080]
    psrlw          m11, m12, 7                      ; pw_16

    lea             r7, [splat_warpmv_avx2_table]
    movsxd          t0, [r7+t0*4+5*4]
    add             r7, t0
    lea       tstrideq, [tstrideq*3]
    shr           bh4d, 1
    jmp             r7

%macro WARP_LOOP_START 1 ; size
.t%1_loop:
    pabsd           m9, m3
    pabsd          m10, m4
    REPX {paddd  x, m6 }, m9, m10
    REPX {psrld  x, 11 }, m9, m10                   ; abs(warpmv)
    REPX {pminsd x, m14}, m9, m10
    psignd          m7, m9, m3
    psignd          m8, m10, m4                     ; warpmv
    mova [rsp+0*mmsize], m7
    mova [rsp+1*mmsize], m8
    packssdw        m7, m8                          ; v [words]
    REPX {cvtdq2ps x, x}, m9, m10
    REPX {psrld    x, 19}, m9, m10                  ; float exponent+4 mantissa msbs
    packssdw        m9, m10
    pabsw          m10, m7                          ; absv [words]
    psubw           m9, m12                         ; quantize_mv_comp() if absv>=16
    pminsw         m10, m11
    pmaxsw          m9, m10                         ; quantize_mv_comp()
    psrlw          m10, m9, 7                       ; absv >= 2048
    pcmpgtd        m10, m13                         ; absv >= 2048 for x or y comp
    psignw          m9, m7

    pblendvb        m8, m9, m15, m10                ; interleave -0x80 if invalid
    por             m7, m2, m10                     ; set ref to -1 if invalid
    packsswb        m8, m7                          ; word->byte, and interleave refs
    punpcklwd       m7, m8, m8                      ; duplicate quantized warpmv
%endmacro

INIT_XMM avx2
.t1:
    vpbroadcastd   m14, [pd_0xffff]
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_warp_off_w8]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m5, [pd_0x40000]
    pmaddwd         m5, m4
    paddd           m4, m3, m5
    paddd           m5, m5
    WARP_LOOP_START  1

INIT_YMM avx2
    movq           xm9, [rsp+0*8]
    vpblendd        m0, m9, 00000011b
    movd   [tdstq+toffq*4+32*0], xm7
    pextrw [tdstq+toffq*2+32*4], xm8, 4
    lea           tdstq, [tdstq+tstrideq*2]
    mova [sdstq+0*32+0*128*64], m0
    mova [sdstq+1*32+0*128*64], m1
    mova [sdstq+2*32+0*128*64], m0
    mova [sdstq+3*32+0*128*64], m1
    mova [sdstq+0*32+1*128*64], m0
    mova [sdstq+1*32+1*128*64], m1
    mova [sdstq+2*32+1*128*64], m0
    mova [sdstq+3*32+1*128*64], m1
    cmp           bh4d, 1
    je .t_end
    movq           xm9, [rsp+1*8]
    vpblendd        m0, m9, 00000011b
    pextrd [tdstq+toffq*4+32*0], xm7, 1
    pextrw [tdstq+toffq*2+32*4], xm8, 5
    lea           tdstq, [tdstq+tstrideq*2]
    mova [sdstq+0*32+2*128*64], m0
    mova [sdstq+1*32+2*128*64], m1
    mova [sdstq+2*32+2*128*64], m0
    mova [sdstq+3*32+2*128*64], m1
    mova [sdstq+0*32+3*128*64], m0
    mova [sdstq+1*32+3*128*64], m1
    mova [sdstq+2*32+3*128*64], m0
    mova [sdstq+3*32+3*128*64], m1
    cmp           bh4d, 2
    je .t_end
    mova           xm9, [rsp+2*8]
    vpblendd        m0, m9, 00000011b
    pextrd [tdstq+toffq*4+32*0], xm7, 2
    pextrw [tdstq+toffq*2+32*4], xm8, 6
    lea           tdstq, [tdstq+tstrideq*2]
    pextrd [tdstq+toffq*4+32*0], xm7, 3
    pextrw [tdstq+toffq*2+32*4], xm8, 7
    lea           tdstq, [tdstq+tstrideq*2]
    mova [sdstq+0*32+4*128*64], m0
    mova [sdstq+1*32+4*128*64], m1
    mova [sdstq+2*32+4*128*64], m0
    mova [sdstq+3*32+4*128*64], m1
    mova [sdstq+0*32+5*128*64], m0
    mova [sdstq+1*32+5*128*64], m1
    mova [sdstq+2*32+5*128*64], m0
    mova [sdstq+3*32+5*128*64], m1
    punpckhqdq     xm9, xm9
    vpblendd        m0, m9, 00000011b
    mova [sdstq+0*32+6*128*64], m0
    mova [sdstq+1*32+6*128*64], m1
    mova [sdstq+2*32+6*128*64], m0
    mova [sdstq+3*32+6*128*64], m1
    mova [sdstq+0*32+7*128*64], m0
    mova [sdstq+1*32+7*128*64], m1
    mova [sdstq+2*32+7*128*64], m0
    mova [sdstq+3*32+7*128*64], m1
    paddd           m3, m5
    paddd           m4, m5
    add          sdstq, 8*128*64
    sub           bh4d, 4
    jg .t1_loop
    jmp .t_end

.t2:
    vpbroadcastd   m14, [pd_0xffff]
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_warp_off_w16]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m5, [pd_0x20000]
    pmaddwd         m5, m4
    paddd           m4, m3, m5
    pslld           m5, 2
    WARP_LOOP_START  2

    movq           xm9, [rsp+0*8]
    movq          xm10, [rsp+1*8]
    vpblendd        m9, m0, m9, 00000011b
    vpblendd       m10, m0, m10, 00000011b
    movq   [tdstq+toffq*4+32*0], xm7
    pextrd [tdstq+toffq*2+32*4], xm8, 2
    lea           tdstq, [tdstq+tstrideq*2]
    mova [sdstq+2*32+0*128*64], m9
    mova [sdstq+3*32+0*128*64], m1
    mova [sdstq+4*32+0*128*64], m10
    mova [sdstq+5*32+0*128*64], m1
    mova [sdstq+6*32+0*128*64], m10
    mova [sdstq+7*32+0*128*64], m1
    mova [sdstq+2*32+1*128*64], m9
    mova [sdstq+3*32+1*128*64], m1
    mova [sdstq+4*32+1*128*64], m10
    mova [sdstq+5*32+1*128*64], m1
    mova [sdstq+6*32+1*128*64], m10
    mova [sdstq+7*32+1*128*64], m1
    add          sdstq, 2*128*64
    cmp           bh4d, 1
    je .t2_break
    movq           xm9, [rsp+4*8]
    movq          xm10, [rsp+5*8]
    vpblendd        m9, m0, m9, 00000011b
    vpblendd       m10, m0, m10, 00000011b
    movhps [tdstq+toffq*4+32*0], xm7
    pextrd [tdstq+toffq*2+32*4], xm8, 3
    lea           tdstq, [tdstq+tstrideq*2]
    mova [sdstq+2*32+0*128*64], m9
    mova [sdstq+3*32+0*128*64], m1
    mova [sdstq+4*32+0*128*64], m10
    mova [sdstq+5*32+0*128*64], m1
    mova [sdstq+6*32+0*128*64], m10
    mova [sdstq+7*32+0*128*64], m1
    mova [sdstq+2*32+1*128*64], m9
    mova [sdstq+3*32+1*128*64], m1
    mova [sdstq+4*32+1*128*64], m10
    mova [sdstq+5*32+1*128*64], m1
    mova [sdstq+6*32+1*128*64], m10
    mova [sdstq+7*32+1*128*64], m1
    add          sdstq, 2*128*64
    cmp           bh4d, 2
    je .t2_break
    movq           xm9, [rsp+2*8]
    movq          xm10, [rsp+3*8]
    vpblendd        m9, m0, m9, 00000011b
    vpblendd       m10, m0, m10, 00000011b
    vextracti128   xm7, m7, 1
    vextracti128   xm8, m8, 1
    movq   [tdstq+toffq*4+32*0], xm7
    pextrd [tdstq+toffq*2+32*4], xm8, 2
    lea           tdstq, [tdstq+tstrideq*2]
    movhps [tdstq+toffq*4+32*0], xm7
    pextrd [tdstq+toffq*2+32*4], xm8, 3
    lea           tdstq, [tdstq+tstrideq*2]
    mova [sdstq+2*32+0*128*64], m9
    mova [sdstq+3*32+0*128*64], m1
    mova [sdstq+4*32+0*128*64], m10
    mova [sdstq+5*32+0*128*64], m1
    mova [sdstq+6*32+0*128*64], m10
    mova [sdstq+7*32+0*128*64], m1
    mova [sdstq+2*32+1*128*64], m9
    mova [sdstq+3*32+1*128*64], m1
    mova [sdstq+4*32+1*128*64], m10
    mova [sdstq+5*32+1*128*64], m1
    mova [sdstq+6*32+1*128*64], m10
    mova [sdstq+7*32+1*128*64], m1
    movq           xm9, [rsp+6*8]
    movq          xm10, [rsp+7*8]
    vpblendd        m9, m0, m9, 00000011b
    vpblendd       m10, m0, m10, 00000011b
    mova [sdstq+2*32+2*128*64], m9
    mova [sdstq+3*32+2*128*64], m1
    mova [sdstq+4*32+2*128*64], m10
    mova [sdstq+5*32+2*128*64], m1
    mova [sdstq+6*32+2*128*64], m10
    mova [sdstq+7*32+2*128*64], m1
    mova [sdstq+2*32+3*128*64], m9
    mova [sdstq+3*32+3*128*64], m1
    mova [sdstq+4*32+3*128*64], m10
    mova [sdstq+5*32+3*128*64], m1
    mova [sdstq+6*32+3*128*64], m10
    mova [sdstq+7*32+3*128*64], m1
    paddd           m3, m5
    paddd           m4, m5
    add          sdstq, 4*128*64
    sub           bh4d, 4
    jg .t2_loop
.t2_break:
    ; the last line needs to write out everything
    mova [sdstq+0*32-1*128*64], m9
    mova [sdstq+1*32-1*128*64], m1
    jmp .t_end

.t4:
    vpbroadcastd   m14, [pd_0xffff]
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_warp_off_w32]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m7, [pd_4]
    pslld           m5, m7, 16
    pmaddwd         m7, m4
    pmaddwd         m5, m4
    paddd           m4, m3, m7
    WARP_LOOP_START  4

    movq           xm9, [rsp+4*8]
    movq          xm10, [rsp+5*8]
    vpblendd        m9, m0, m9, 00000011b
    vpblendd       m10, m0, m10, 00000011b
    movu   [tdstq+toffq*4+32*0], xm7
    movhps [tdstq+toffq*2+32*4], xm8
    lea           tdstq, [tdstq+tstrideq*2]
    mova [sdstq+10*32+0*128*64], m9
    mova [sdstq+11*32+0*128*64], m1
    mova [sdstq+12*32+0*128*64], m10
    mova [sdstq+13*32+0*128*64], m1
    mova [sdstq+14*32+0*128*64], m10
    mova [sdstq+15*32+0*128*64], m1
    mova [sdstq+10*32+1*128*64], m9
    mova [sdstq+11*32+1*128*64], m1
    mova [sdstq+12*32+1*128*64], m10
    mova [sdstq+13*32+1*128*64], m1
    mova [sdstq+14*32+1*128*64], m10
    mova [sdstq+15*32+1*128*64], m1
    add          sdstq, 2*128*64
    cmp           bh4d, 1
    je .t4_break
    movq           xm9, [rsp+6*8]
    movq          xm10, [rsp+7*8]
    vpblendd        m9, m0, m9, 00000011b
    vpblendd       m10, m0, m10, 00000011b
    vextracti128   xm8, m8, 1
    vextracti128 [tdstq+toffq*4+32*0], m7, 1
    movhps [tdstq+toffq*2+32*4], xm8
    lea           tdstq, [tdstq+tstrideq*2]
    mova [sdstq+10*32+0*128*64], m9
    mova [sdstq+11*32+0*128*64], m1
    mova [sdstq+12*32+0*128*64], m10
    mova [sdstq+13*32+0*128*64], m1
    mova [sdstq+14*32+0*128*64], m10
    mova [sdstq+15*32+0*128*64], m1
    mova [sdstq+10*32+1*128*64], m9
    mova [sdstq+11*32+1*128*64], m1
    mova [sdstq+12*32+1*128*64], m10
    mova [sdstq+13*32+1*128*64], m1
    mova [sdstq+14*32+1*128*64], m10
    mova [sdstq+15*32+1*128*64], m1
    paddd           m3, m5
    paddd           m4, m5
    add          sdstq, 2*128*64
    sub           bh4d, 2
    jg .t4_loop
    ; the last line needs to write out everything
    movq          xm10, [rsp+2*8]
    movq           xm8, [rsp+3*8]
.t4_lastline:
    mova [sdstq+8*32-1*128*64], m9
    mova [sdstq+9*32-1*128*64], m1
    lea          sdstq, [sdstq-1*128*64+4*32]
    call .t_bottom_chunk
    jmp .t_end
.t4_break:
    movq          xm10, [rsp+0*8]
    movq           xm8, [rsp+1*8]
    jmp .t4_lastline
.t_bottom_chunk:
    vpblendd       m10, m0, m10, 00000011b
    vpblendd        m8, m0, m8, 00000011b
    mova  [sdstq-4*32], m10
    mova  [sdstq-3*32], m1
    mova  [sdstq-2*32], m10
    mova  [sdstq-1*32], m1
    mova  [sdstq+0*32], m8
    mova  [sdstq+1*32], m1
    mova  [sdstq+2*32], m8
    mova  [sdstq+3*32], m1
    ret

.t8:
    vpbroadcastd   m14, [pd_0xffff]
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_warp_off_w64]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m7, [pd_4]
    pslld           m5, m7, 15
    pmaddwd         m7, m4
    pmaddwd         m5, m4
    paddd           m4, m3, m7
    WARP_LOOP_START  8
    vpermq          m8, m8, q3131

    movq           xm9, [rsp+6*8]
    movq          xm10, [rsp+7*8]
    vpblendd        m9, m0, m9, 00000011b
    vpblendd       m10, m0, m10, 00000011b
    mova [tdstq+toffq*4+32*0], m7
    mova [tdstq+toffq*2+32*4], xm8
    mova [sdstq+26*32+0*128*64], m9
    mova [sdstq+27*32+0*128*64], m1
    mova [sdstq+28*32+0*128*64], m10
    mova [sdstq+29*32+0*128*64], m1
    mova [sdstq+30*32+0*128*64], m10
    mova [sdstq+31*32+0*128*64], m1
    mova [sdstq+26*32+1*128*64], m9
    mova [sdstq+27*32+1*128*64], m1
    mova [sdstq+28*32+1*128*64], m10
    mova [sdstq+29*32+1*128*64], m1
    mova [sdstq+30*32+1*128*64], m10
    mova [sdstq+31*32+1*128*64], m1
    paddd           m3, m5
    paddd           m4, m5
    add          sdstq, 2*128*64
    lea          tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jg .t8_loop
    ; the last line needs to write out everything
    mova [sdstq+24*32-1*128*64], m9
    mova [sdstq+25*32-1*128*64], m1

    lea          sdstq, [sdstq+4*32-1*128*64]
    movq          xm10, [rsp+0*8]
    movq           xm8, [rsp+1*8]
    call .t_bottom_chunk
    add          sdstq, 8*32
    movq          xm10, [rsp+4*8]
    movq           xm8, [rsp+5*8]
    call .t_bottom_chunk
    add          sdstq, 8*32
    movq          xm10, [rsp+2*8]
    movq           xm8, [rsp+3*8]
    call .t_bottom_chunk
    jmp .t_end

.t16: ; also used for .t32
%if WIN64
    mov            r7d, r5m
    lea            r7d, [r7+toffq*2]
%else
    lea            r7d, [bw4q+toffq*2]
%endif
    vpbroadcastd   m14, [pd_0xffff]
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_warp_off_w64]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m7, [pd_4]
    pslld           m8, m7, 15
    pmaddwd         m7, m4
    pmaddwd         m8, m4
    pslld           m5, m7, 2
    mova [rsp+2*mmsize], m8
    dec           bh4d
    jz .t16_lastline
    rorx           t0d, r5m, 26
    add          sdstq, t0
.t16_yloop:
    paddd           m4, m3, m7
    mova [rsp+3*mmsize], m3
    lea            t0d, [toffq*2]
    WARP_LOOP_START 16
    vpermq          m8, m8, q3131

    mova [tdstq+t0*2+32*0], m7
    mova [tdstq+t0*1+32*4], xm8
    paddd           m3, m5
    paddd           m4, m5
    add            t0d, 16
    cmp            t0d, r7d
    jl .t16_loop
    movq           xm9, [rsp+6*8]
    movq          xm10, [rsp+7*8]
    vpblendd        m9, m0, m9, 00000011b
    vpblendd       m10, m0, m10, 00000011b
    mova [sdstq-6*32+0*128*64], m9
    mova [sdstq-5*32+0*128*64], m1
    mova [sdstq-4*32+0*128*64], m10
    mova [sdstq-3*32+0*128*64], m1
    mova [sdstq-2*32+0*128*64], m10
    mova [sdstq-1*32+0*128*64], m1
    mova [sdstq-6*32+1*128*64], m9
    mova [sdstq-5*32+1*128*64], m1
    mova [sdstq-4*32+1*128*64], m10
    mova [sdstq-3*32+1*128*64], m1
    mova [sdstq-2*32+1*128*64], m10
    mova [sdstq-1*32+1*128*64], m1
    mova            m3, [rsp+3*mmsize]
    paddd           m3, [rsp+2*mmsize]
    psrad           m7, m5, 2
    add          sdstq, 2*128*64
    lea          tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jg .t16_yloop
    rorx           t0d, r5m, 26
    sub          sdstq, t0
.t16_lastline:
    paddd           m4, m3, m7
    lea          sdstq, [sdstq+1*128*64+4*32]
    lea            t0d, [toffq*2]
    WARP_LOOP_START 16last
    vpermq          m8, m8, q3131
    mova [tdstq+t0*2+32*0], m7
    mova [tdstq+t0*1+32*4], xm8
    movq          xm10, [rsp+0*8]
    movq           xm8, [rsp+1*8]
    call .t_bottom_chunk
    add          sdstq, 8*32
    movq          xm10, [rsp+4*8]
    movq           xm8, [rsp+5*8]
    call .t_bottom_chunk
    add          sdstq, 8*32
    movq          xm10, [rsp+2*8]
    movq           xm8, [rsp+3*8]
    call .t_bottom_chunk
    add          sdstq, 8*32
    movq          xm10, [rsp+6*8]
    movq           xm8, [rsp+7*8]
    call .t_bottom_chunk
    add          sdstq, 8*32
    paddd           m3, m5
    paddd           m4, m5
    add            t0d, 16
    cmp            t0d, r7d
    jl .t16last_loop
    lea          sdstq, [sdstq-8*32-128*64]
    mova  [sdstq-2*32], m10
    mova  [sdstq-1*32], m1
    mova  [sdstq+0*32], m8
    mova  [sdstq+1*32], m1
    mova  [sdstq+2*32], m8
    mova  [sdstq+3*32], m1
.t_end:
    RET
%if WIN64
    %assign stack_offset stack_offset-gprsize
    %assign regs_used regs_used-1
%endif

.fullpel:
    ; quantize mv
    vpbroadcastq    m0, [ssrcq+refmvs_block.lmv]
    pabsd           m2, m0
    packssdw        m0, m0                          ; v [words]
    cvtdq2ps        m2, m2
    vpbroadcastd    m3, [pw_2080]
    psrld           m2, 19                          ; float exponent+4 mantissa msbs
    pabsw           m1, m0                          ; absv [words]
    packssdw        m2, m2
    psubw           m2, m3                          ; quantize_mv_comp() if absv>=16
    psrlw           m3, 7
    pminsw          m1, m3
    pmaxsw          m1, m2                          ; quantize_mv_comp()
    psrlw           m3, m1, 7                       ; absv >= 2048
    psignw          m1, m0                          ; apply_sign(quantize_mv_comp())
    pxor            m2, m2
    pcmpeqd         m3, m2                          ; absv < 2048 for x+y comps
    pcmpeqw         m2, m2
    vpbroadcastd    m0, [pw_m128]
    pblendvb        m0, m1, m3
    vpbroadcastw    m1, trefm
    packsswb        m3, m3
    packsswb        m0, m0
    pblendvb        m1, m2, m1, m3
    lea             t0, [.spatial_only]
    jmp m(splat_mv).temporal

.spatial_only:
    mova            m0, [ssrcq+ 0]
    mova            m1, [ssrcq+32]
    mova           xm4, [pd_65536_0_0_65536]
    mova           xm3, [ssrcq+refmvs_block.mat+8]  ; mat[2-5]
    vpbroadcastd   xm2, [ssrcq+refmvs_block.bx4]    ; bx4, by4 as words
                                                    ; range is 0..0x3fff-w/h
    psubd          xm3, xm4                         ; m2-0x10000,m3,m4,m5-0x10000
                                                    ; range is -0x7fc0,+0x7fc0
    vpbroadcastq   xm4, [ssrcq+refmvs_block.mat]    ; mat[0-1]
    packssdw       xm3, xm3                         ; dword->word (and duplicate)
    vpbroadcastd   xm5, [pd_1024]
    psrad          xm4, 2                           ; mat[0-1] >> 2
    mov           bh4d, bh4m
    cmp     dword bw4m, 2
    jg .s3
    ; fall-through
.s2:
    ; it's in theory possible to unroll using the higher land also, but this
    ; just leads to duplicate write-out code without any additional perf gains
    WIN64_SPILL_XMM  8
    paddw          xm2, [pw_warp_off_w8]            ; bx4 + 1, by4 + 1/3
                                                    ; range is 1-0x3fff [14bits]
    vpbroadcastd   xm6, [pd_0xffff]
    vpbroadcastd   xm7, [pd_0x40000]
    pmaddwd        xm2, xm3
    paddd          xm2, xm4
    pmaddwd        xm3, xm7
    pxor           xm7, xm7
    psubd          xm7, xm6                         ; -0xffff
.s2_loop:
    psrad          xm4, xm2, 31                     ; -(mvx/yi < 0)
    paddd          xm4, xm5                         ; 1024 - (mvx/yi < 0)
    paddd          xm4, xm2                         ; mvx/yi + 1024 - (mvx/yi < 0)
    psrad          xm4, 11                          ; warpmv (unclipped)
    pmaxsd         xm4, xm7
    pminsd         xm4, xm6                         ; warpmv (clipped)
    vpblendd        m0, m4, 00000011b
    mova [sdstq+32*0+0*64*128], m0
    mova [sdstq+32*1+0*64*128], m1
    mova [sdstq+32*2+0*64*128], m0
    mova [sdstq+32*3+0*64*128], m1
    mova [sdstq+32*0+1*64*128], m0
    mova [sdstq+32*1+1*64*128], m1
    mova [sdstq+32*2+1*64*128], m0
    mova [sdstq+32*3+1*64*128], m1
    cmp           bh4d, 2
    je .s2_break
    punpckhqdq     xm4, xm4
    vpblendd        m0, m4, 00000011b
    mova [sdstq+32*0+2*64*128], m0
    mova [sdstq+32*1+2*64*128], m1
    mova [sdstq+32*2+2*64*128], m0
    mova [sdstq+32*3+2*64*128], m1
    mova [sdstq+32*0+3*64*128], m0
    mova [sdstq+32*1+3*64*128], m1
    mova [sdstq+32*2+3*64*128], m0
    mova [sdstq+32*3+3*64*128], m1
    paddd          xm2, xm3
    add          sdstq, 128*64*4
    sub           bh4d, 4
    jg .s2_loop
.s2_break:
    WIN64_RESTORE_XMM
    RET

.s3:
    WIN64_SPILL_XMM 11
    vpbroadcastd   xm9, bh4m
    paddw          xm8, xm2, [pw_warp_off_w16bot]   ; bx4 + 1/3, by4 - 1
    pslld          xm9, 16
    vpbroadcastd   xm6, [pd_0xffff]
    vpbroadcastd   xm7, [pd_4]
    paddw          xm8, xm9
    pmaddwd        xm8, xm3
    paddd          xm8, xm4
    pmaddwd        xm9, xm3, xm7
    pxor           xm7, xm7
    psubd          xm7, xm6                         ; -0xffff
    sub           bh4d, 2
    jz .last_line
    paddw          xm2, [pw_warp_off_w16top]        ; bx4 - 3/1, by4 + 1
                                                    ; range is 1-0x3fff [14bits]
%if WIN64
    vpbroadcastd  xm10, bw4m
%else
    movd          xm10, bw4d
    vpbroadcastd  xm10, xm10
%endif
    paddw          xm2, xm10
    pmaddwd        xm2, xm3
    paddd          xm2, xm4
    vpbroadcastd   xm4, [pd_0x20000]
    pmaddwd        xm3, xm4
    rorx          bw4d, bw4m, 26
    add          sdstq, bw4q
    neg           bw4q
.s3_loop:
    psrad          xm4, xm2, 31                     ; -(mvx/yi < 0)
    paddd          xm4, xm5                         ; 1024 - (mvx/yi < 0)
    paddd          xm4, xm2                         ; mvx/yi + 1024 - (mvx/yi < 0)
    psrad          xm4, 11                          ; warpmv (unclipped)
    pmaxsd         xm4, xm7
    pminsd         xm4, xm6                         ; warpmv (clipped)
    vpblendd        m0, m4, 00000011b
    mova  [sdstq-32*6+128*64*0], m0
    mova  [sdstq-32*5+128*64*0], m1
    mova  [sdstq-32*6+128*64*1], m0
    mova  [sdstq-32*5+128*64*1], m1
    punpckhqdq     xm4, xm4
    vpblendd        m0, m4, 00000011b
    mova  [sdstq-32*4+128*64*0], m0
    mova  [sdstq-32*3+128*64*0], m1
    mova  [sdstq-32*2+128*64*0], m0
    mova  [sdstq-32*1+128*64*0], m1
    mova  [sdstq-32*4+128*64*1], m0
    mova  [sdstq-32*3+128*64*1], m1
    mova  [sdstq-32*2+128*64*1], m0
    mova  [sdstq-32*1+128*64*1], m1
    paddd          xm2, xm3
    add          sdstq, 128*64*2
    sub           bh4d, 2
    jg .s3_loop
    jmp .last_line_loop
.last_line:
    rorx          bw4d, bw4m, 26
    add          sdstq, bw4q
    neg           bw4q
.last_line_loop:
    psrad          xm4, xm8, 31                     ; -(mvx/yi < 0)
    paddd          xm4, xm5                         ; 1024 - (mvx/yi < 0)
    paddd          xm4, xm8                         ; mvx/yi + 1024 - (mvx/yi < 0)
    psrad          xm4, 11                          ; warpmv (unclipped)
    pmaxsd         xm4, xm7
    pminsd         xm4, xm6                         ; warpmv (clipped)
    vpblendd        m0, m4, 00000011b
    mova [sdstq+bw4q+0*32+128*64], m0
    mova [sdstq+bw4q+1*32+128*64], m1
    mova [sdstq+bw4q+2*32+128*64], m0
    mova [sdstq+bw4q+3*32+128*64], m1
    punpckhqdq     xm4, xm4
    vpblendd        m4, m0, m4, 00000011b
    mova [sdstq+bw4q+4*32+128*64], m4
    mova [sdstq+bw4q+5*32+128*64], m1
    mova [sdstq+bw4q+6*32+128*64], m4
    mova [sdstq+bw4q+7*32+128*64], m1
    paddd          xm8, xm9
    add           bw4q, 64*4
    jl .last_line_loop
    mova  [sdstq-32*6], m0
    mova  [sdstq-32*5], m1
    mova  [sdstq-32*4], m4
    mova  [sdstq-32*3], m1
    mova  [sdstq-32*2], m4
    mova  [sdstq-32*1], m1
    WIN64_RESTORE_XMM
    RET

.gmv:
    ; for global motion, only temporal MVs are warp-adjusted
    test         tdstq, tdstq
    jz mangle(private_prefix %+ _splat_mv_avx2).spatial

    ; temporal loop
%if WIN64
    PUSH            r8
    WIN64_SPILL_XMM 16
    %define GMV_END .gmv_end
%else
    %define GMV_END mangle(private_prefix %+ _splat_mv_avx2).spatial
%endif
    movifnidn     matq, matmp
    vpbroadcastd    m0, [pw_2080]
    vpbroadcastw    m1, trefm
    pxor          xm12, xm12
    punpcklbw       m1, m12

    vbroadcasti128  m5, [pd_65536_0_0_65536]
    vbroadcasti128  m4, [matq+8]                    ; mat[2-5]
    vpbroadcastd    m3, [ssrcq+refmvs_block.bx4]    ; bx4, by4 as words
                                                    ; range is 0..0x3fff-w/h
    psubd           m4, m5                          ; m2-0x10000,m3,m4,m5-0x10000
                                                    ; range is -0x7fc0,+0x7fc0
    vpbroadcastq    m5, [matq]                      ; mat[0-1]
    packssdw        m4, m4                          ; dword->word (and duplicate)
    vpbroadcastd    m6, [pd_1024]
    psrad           m5, 2                           ; mat[0-1] >> 2
    psrlw          m14, m0, 7                       ; pw_16
    vpbroadcastd   m15, [pw_m128]

    lea             r6, [splat_warpmv_avx2_table]
    tzcnt          r7d, bw4m
    movsxd          r7, [r6+r7*4-4]
    add             r7, r6
    mov           bh4d, bh4m
    lea       tstrideq, [tstrideq*3]
    shr           bh4d, 1
    jmp             r7

%macro WARPGMV_LOOP_START 1 ; size
.gmv_t%1_loop:
    pabsd           m9, m3
    pabsd          m10, m4
    packssdw        m7, m3, m4                      ; sign(v) [words]
    REPX {paddd x, m6}, m9, m10
    REPX {psrld x, 11}, m9, m10                     ; abs(warpmv)
    ; any clipped mv is INVALID_TRAJ so we can skip clipping
    cvtdq2ps        m8, m9
    cvtdq2ps       m11, m10
    packssdw        m9, m10                         ; absv [words]
    REPX {psrld x, 19}, m8, m11                     ; float exponent+4 mantissa msbs
    packssdw        m8, m11
    pminsw          m9, m14
    psubw           m8, m0                          ; quantize_mv_comp() if absv>=16
    pmaxsw          m9, m8                          ; quantize_mv_comp()
    psrlw          m10, m9, 7                       ; absv >= 2048
    pcmpgtd        m10, m12                         ; absv >= 2048 for x or y comp
    psignw          m9, m7

    pblendvb        m8, m9, m15, m10                ; interleave -0x80 if invalid
    por             m7, m1, m10                     ; set ref to -1 if invalid
    packsswb        m8, m7                          ; word->byte, and interleave refs
    punpcklwd       m7, m8, m8
%endmacro

INIT_XMM avx2
.gmv_t1:
    paddw           m3, [pw_warp_off_w8]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m5, [pd_0x40000]
    pmaddwd         m5, m4
    paddd           m4, m3, m5
    paddd           m5, m5
    WARPGMV_LOOP_START 1

    movd   [tdstq+toffq*4+32*0], m7
    pextrw [tdstq+toffq*2+32*4], m8, 4
    lea          tdstq, [tdstq+tstrideq*2]
    cmp           bh4d, 1
    je GMV_END
    pextrd [tdstq+toffq*4+32*0], m7, 1
    pextrw [tdstq+toffq*2+32*4], m8, 5
    lea          tdstq, [tdstq+tstrideq*2]
    cmp           bh4d, 2
    je GMV_END
    pextrd [tdstq+toffq*4+32*0], m7, 2
    pextrw [tdstq+toffq*2+32*4], m8, 6
    lea          tdstq, [tdstq+tstrideq*2]
    pextrd [tdstq+toffq*4+32*0], m7, 3
    pextrw [tdstq+toffq*2+32*4], m8, 7
    lea          tdstq, [tdstq+tstrideq*2]
    paddd           m3, m5
    paddd           m4, m5
    sub           bh4d, 4
    jg .gmv_t1_loop
    jmp GMV_END

INIT_YMM avx2
.gmv_t2:
    paddw           m3, [pw_warp_off_w16]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m5, [pd_0x20000]
    pmaddwd         m5, m4
    paddd           m4, m3, m5
    pslld           m5, 2
    WARPGMV_LOOP_START 2

    movq   [tdstq+toffq*4+32*0], xm7
    pextrd [tdstq+toffq*2+32*4], xm8, 2
    lea          tdstq, [tdstq+tstrideq*2]
    cmp           bh4d, 1
    je GMV_END
    movhps [tdstq+toffq*4+32*0], xm7
    pextrd [tdstq+toffq*2+32*4], xm8, 3
    lea          tdstq, [tdstq+tstrideq*2]
    cmp           bh4d, 2
    je GMV_END
    vextracti128   xm7, m7, 1
    vextracti128   xm8, m8, 1
    movq   [tdstq+toffq*4+32*0], xm7
    pextrd [tdstq+toffq*2+32*4], xm8, 2
    lea          tdstq, [tdstq+tstrideq*2]
    movhps [tdstq+toffq*4+32*0], xm7
    pextrd [tdstq+toffq*2+32*4], xm8, 3
    lea          tdstq, [tdstq+tstrideq*2]
    paddd           m3, m5
    paddd           m4, m5
    sub           bh4d, 4
    jg .gmv_t2_loop
    jmp GMV_END

.gmv_t4:
    paddw           m3, [pw_warp_off_w32]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m7, [pd_4]
    pslld           m5, m7, 16
    pmaddwd         m7, m4
    pmaddwd         m5, m4
    paddd           m4, m3, m7
    WARPGMV_LOOP_START 4
    movu   [tdstq+toffq*4+32*0], xm7
    movhps [tdstq+toffq*2+32*4], xm8
    lea          tdstq, [tdstq+tstrideq*2]
    cmp           bh4d, 1
    je GMV_END
    vextracti128   xm8, m8, 1
    vextracti128 [tdstq+toffq*4+32*0], m7, 1
    movhps       [tdstq+toffq*2+32*4], xm8
    lea          tdstq, [tdstq+tstrideq*2]
    paddd           m3, m5
    paddd           m4, m5
    sub           bh4d, 2
    jg .gmv_t4_loop
    jmp GMV_END

.gmv_t8:
    paddw           m3, [pw_warp_off_w64]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m7, [pd_4]
    pslld           m5, m7, 15
    pmaddwd         m7, m4
    pmaddwd         m5, m4
    paddd           m4, m3, m7
    WARPGMV_LOOP_START 8
    vpermq          m8, m8, q3131

    mova [tdstq+toffq*4+32*0], m7
    mova [tdstq+toffq*2+32*4], xm8
    paddd           m3, m5
    paddd           m4, m5
    lea          tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jg .gmv_t8_loop
    jmp GMV_END

.gmv_t16: ; also use for .gmv_t32
%if WIN64
    mov            r7d, bw4m
    lea            r7d, [r7+toffq*2]
%else
    lea            r7d, [bw4q+toffq*2]
%endif
    paddw           m3, [pw_warp_off_w64]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m7, [pd_4]
    pslld           m2, m7, 15
    pmaddwd         m7, m4
    pmaddwd         m2, m4
    pslld           m5, m7, 2
.gmv_t16_yloop:
    paddd           m4, m3, m7
    mova           m13, m3
    lea            t0d, [toffq*2]
    WARPGMV_LOOP_START 16
    vpermq          m8, m8, q3131
    mova [tdstq+t0*2+32*0], m7
    mova [tdstq+t0*1+32*4], xm8
    paddd           m3, m5
    paddd           m4, m5
    add            t0d, 16
    cmp            t0d, r7d
    jl .gmv_t16_loop
    paddd           m3, m13, m2
    psrad           m7, m5, 2
    lea          tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jg .gmv_t16_yloop
%if WIN64
.gmv_end:
    WIN64_RESTORE_XMM
    POP             r8
%endif
    jmp mangle(private_prefix %+ _splat_mv_avx2).spatial

INIT_YMM avx2
cglobal splat_comp_warpmv, 5, 8, 3, sdst, ssrc, tdst, toff, tstride, bw4, bh4, \
                                    tref, mat1, mat2, tswap, wedge, wswap
    test byte [ssrcq+refmvs_block.mf], 2
    jz .gmv

    test         tdstq, tdstq
    jz .spatial_only
    ; fall-through to spatial+temporal warp matrix code

%if WIN64
    PUSH            r8
    %assign regs_used regs_used+1
%else
    PUSH            r9
    %assign regs_used regs_used+2
%endif
    ALLOC_STACK mmsize*5, 16
    DEFINE_ARGS sdst, ssrc, tdst, toff, tstride, bw4, bh4, \
                tref, mat1, mat2, tswap, wedge, wswap
    mov             r6, mat2mp
    mova            m0, [ssrcq+ 0]
    mova            m1, [ssrcq+32]
    vpbroadcastw   m13, trefm                       ; t_src.ref
    pxor          xm14, xm14
    punpcklbw      m13, m14
    punpcklwd      m13, m14

    vbroadcasti128  m5, [pd_65536_0_0_65536]
    vbroadcasti128  m4, [ssrcq+refmvs_block.mat+8]  ; mat[2-5]
    vbroadcasti128  m7, [r6+8]
    vpbroadcastd    m3, [ssrcq+refmvs_block.bx4]    ; bx4, by4 as words
                                                    ; range is 0..0x3fff-w/h
    REPX {psubd x, m5}, m4, m7                      ; m2-0x10000,m3,m4,m5-0x10000
                                                    ; range is -0x7fc0,+0x7fc0
    vpbroadcastq    m5, [ssrcq+refmvs_block.mat]    ; mat[0-1]
    vpbroadcastq    m8, [r6]
    packssdw        m4, m7                          ; dword->word (and duplicate)
    punpcklqdq      m5, m8
    vpbroadcastd    m8, tswapm
    psubd          m14, m8
    vpbroadcastd    m6, [pw_2080]
    psrlw          m11, m6, 7                       ; pw_16
    psrad           m5, 2                           ; mat[0-1] >> 2
    vpbroadcastd   m12, [pd_0xffff]
    vpbroadcastq    m2, [pd_0_1]
    vpbroadcastd    m9, wswapm
    pxor            m2, m9
    mova [rsp+4*mmsize], m2
    vpbroadcastd    m2, [pd_1024]
    ; set up dynamic increment for wedge pointer (4 if wedge!=NULL)
    mov             t0, wedgemp

    lea             r6, [splat_comp_warpmv_avx2_table]
    tzcnt          r7d, bw4m
    movsxd          r7, [r6+r7*4+5*4]
    add             r7, r6
    mov           bh4d, bh4m
    lea       tstrideq, [tstrideq*3]
    shr           bh4d, 1
    jmp             r7

%macro CWARPMV_LOOP_START 1 ; size
.t%1_loop:
    pabsd           m9, m3
    pabsd          m10, m4
    REPX {paddd  x, m2 }, m9, m10
    REPX {psrld  x, 11 }, m9, m10                   ; abs(warpmv)

    ; clip
    REPX {pminsd x, m12}, m9, m10
    psignd          m7, m9, m3
    psignd          m8, m10, m4                     ; warpmv
    ; write out to stack
    mova [rsp+0*mmsize], m7
    mova [rsp+1*mmsize], m8
    REPX {cvtdq2ps x, x}, m9, m10
    REPX {psrld    x, 19}, m9, m10                  ; float exponent+4 mantissa msbs
    packssdw        m9, m10
    packssdw        m7, m8                          ; v [words]
    pabsw          m10, m7                          ; absv [words]
    psubw           m9, m6                          ; quantize_mv_comp() if absv>=16
    pminsw         m10, m11
    pmaxsw          m9, m10                         ; quantize_mv_comp()
    psrlw          m10, m9, 7                       ; absv >= 2048
    psignd         m10, m15                         ; <0 if absv >= 2048 for x or y comp
    psignw          m9, m7

    blendvps        m8, m9, m15, m10                ; interleave -0x80 if invalid

    pshufd          m9, m8, q2301
    vpblendvb       m8, m9, m14                     ; apply t_swap

    ; t0 is a pointer to the wedge array, but this pointer could be NULL.
    ; We unconditionally add to this pointer, the max index is in the [0,1024]
    ; range, which is well below the limits of the first page (4096). IOW, any
    ; value below 1024 must originate from NULL.
    ; The practical benefit of this is that we don't need to calculate a
    ; conditional-add value, which would cost a few extra instructions.
    cmp             t0, 1024
    jl .t%1_no_wedge
    vpmovzxbq       m9, [t0]                        ; d [range: 0-2]
    pshufd          m9, m9, q2200
    pcmpeqd         m9, [rsp+4*mmsize]              ; if wswap^d==0: 4xm1,4x0
                                                    ; if wswap^d==1: 4x0,4xm1
                                                    ; else:          0
    vpblendvb       m8, m15, m9                     ; mv w/ wedge-invalidation
.t%1_no_wedge:
    pcmpeqd         m7, m8, m15                     ; is mv0 or mv1 invalid
    pshufd          m9, m8, q2301                   ; mv[1,0]
    vpblendvb       m8, m9, m7                      ; if both mvs are valid: mv[0,1]
                                                    ; if mv1 is invalid: mv[0,0]
                                                    ; if mv0 is invalid: mv[1,1]
                                                    ; if both mvs are invalid: -0x80
    pshufd          m9, m13, q2301                  ; ref[1,0]
    vpblendvb       m9, m13, m9, m7                 ; if both mvs are valid: ref[0,1]
                                                    ; if mv1 is invalid: ref[0,0]
                                                    ; if mv0 is invalid: ref[1,1]
    pcmpeqq         m7, m8, m15                     ; are both mvs invalid
    por             m7, m9                          ; if both mvs are valid: ref[0,1]
                                                    ; if mv1 is invalid: ref[0,0]
                                                    ; if mv0 is invalid: ref[1,1]
                                                    ; if both mvs are invalid: -1
%endmacro

.t1:
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_gcwarp_off_w8]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m5, [pd_0x20000]
    pmaddwd         m5, m4
    paddd           m4, m3, m5
    pslld           m5, 2
    CWARPMV_LOOP_START 1
    packsswb        m8, m7                          ; word->byte, and interleave refs
    packsswb       xm7, xm8, xm8
    vpblendd        m0, [rsp+0*16], 00001111b
    movd   [tdstq+toffq*4+32*0], xm8
    pextrw [tdstq+toffq*2+32*4], xm7, 2
    mova [sdstq+0*64+0*64*128+ 0], m0
    mova [sdstq+0*64+0*64*128+32], m1
    mova [sdstq+1*64+0*64*128+ 0], m0
    mova [sdstq+1*64+0*64*128+32], m1
    mova [sdstq+0*64+1*64*128+ 0], m0
    mova [sdstq+0*64+1*64*128+32], m1
    mova [sdstq+1*64+1*64*128+ 0], m0
    mova [sdstq+1*64+1*64*128+32], m1
    cmp           bh4d, 1
    je .t_end
    lea          tdstq, [tdstq+tstrideq*2]
    vpblendd        m0, [rsp+2*16], 00001111b
    pextrd [tdstq+toffq*4+32*0], xm8, 1
    pextrw [tdstq+toffq*2+32*4], xm7, 3
    mova [sdstq+0*64+2*64*128+ 0], m0
    mova [sdstq+0*64+2*64*128+32], m1
    mova [sdstq+1*64+2*64*128+ 0], m0
    mova [sdstq+1*64+2*64*128+32], m1
    mova [sdstq+0*64+3*64*128+ 0], m0
    mova [sdstq+0*64+3*64*128+32], m1
    mova [sdstq+1*64+3*64*128+ 0], m0
    mova [sdstq+1*64+3*64*128+32], m1
    cmp           bh4d, 2
    je .t_end
    vextracti128   xm8, m8, 1
    packsswb       xm7, xm8, xm8
    vpblendd        m0, [rsp+1*16], 00001111b
    lea          tdstq, [tdstq+tstrideq*2]
    movd   [tdstq+toffq*4+32*0], xm8
    pextrw [tdstq+toffq*2+32*4], xm7, 2
    lea          tdstq, [tdstq+tstrideq*2]
    pextrd [tdstq+toffq*4+32*0], xm8, 1
    pextrw [tdstq+toffq*2+32*4], xm7, 3
    lea          tdstq, [tdstq+tstrideq*2]
    mova [sdstq+0*64+4*64*128+ 0], m0
    mova [sdstq+0*64+4*64*128+32], m1
    mova [sdstq+1*64+4*64*128+ 0], m0
    mova [sdstq+1*64+4*64*128+32], m1
    mova [sdstq+0*64+5*64*128+ 0], m0
    mova [sdstq+0*64+5*64*128+32], m1
    mova [sdstq+1*64+5*64*128+ 0], m0
    mova [sdstq+1*64+5*64*128+32], m1
    vpblendd        m0, [rsp+3*16], 00001111b
    mova [sdstq+0*64+6*64*128+ 0], m0
    mova [sdstq+0*64+6*64*128+32], m1
    mova [sdstq+1*64+6*64*128+ 0], m0
    mova [sdstq+1*64+6*64*128+32], m1
    mova [sdstq+0*64+7*64*128+ 0], m0
    mova [sdstq+0*64+7*64*128+32], m1
    mova [sdstq+1*64+7*64*128+ 0], m0
    mova [sdstq+1*64+7*64*128+32], m1
    paddd           m3, m5
    paddd           m4, m5
    add          sdstq, 8*64*128
    add             t0, 4
    sub           bh4d, 4
    jg .t1_loop
    jmp .t_end

.t2:
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_cwarp_off_w8]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m5, [pd_2]
    pmaddwd         m7, m5, m4
    pslld           m5, 17          ; 0x40000
    pmaddwd         m5, m4
    paddd           m4, m3, m7
    CWARPMV_LOOP_START 2
    packsswb        m7, m8                          ; word->byte, and interleave refs
    packsswb       xm8, xm7, xm7
    vpblendd        m9, m0, [rsp+2*16], 00001111b
    vpblendd        m0, [rsp+0*16], 00001111b
    movhps [tdstq+toffq*4+32*0], xm7
    movd   [tdstq+toffq*2+32*4], xm8
    mova [sdstq+1*64+0*64*128+ 0], m0
    mova [sdstq+1*64+0*64*128+32], m1
    mova [sdstq+2*64+0*64*128+ 0], m9
    mova [sdstq+2*64+0*64*128+32], m1
    mova [sdstq+3*64+0*64*128+ 0], m9
    mova [sdstq+3*64+0*64*128+32], m1
    mova [sdstq+1*64+1*64*128+ 0], m0
    mova [sdstq+1*64+1*64*128+32], m1
    mova [sdstq+2*64+1*64*128+ 0], m9
    mova [sdstq+2*64+1*64*128+32], m1
    mova [sdstq+3*64+1*64*128+ 0], m9
    mova [sdstq+3*64+1*64*128+32], m1
    add          sdstq, 2*64*128
    cmp           bh4d, 1
    je .t2_end
    lea          tdstq, [tdstq+tstrideq*2]
    vextracti128   xm7, m7, 1
    packsswb       xm8, xm7, xm7
    vpblendd        m9, m0, [rsp+3*16], 00001111b
    vpblendd        m0, [rsp+1*16], 00001111b
    movhps [tdstq+toffq*4+32*0], xm7
    movd   [tdstq+toffq*2+32*4], xm8
    mova [sdstq+1*64+0*64*128+ 0], m0
    mova [sdstq+1*64+0*64*128+32], m1
    mova [sdstq+2*64+0*64*128+ 0], m9
    mova [sdstq+2*64+0*64*128+32], m1
    mova [sdstq+3*64+0*64*128+ 0], m9
    mova [sdstq+3*64+0*64*128+32], m1
    mova [sdstq+1*64+1*64*128+ 0], m0
    mova [sdstq+1*64+1*64*128+32], m1
    mova [sdstq+2*64+1*64*128+ 0], m9
    mova [sdstq+2*64+1*64*128+32], m1
    mova [sdstq+3*64+1*64*128+ 0], m9
    mova [sdstq+3*64+1*64*128+32], m1
    paddd           m3, m5
    paddd           m4, m5
    lea          tdstq, [tdstq+tstrideq*2]
    add          sdstq, 2*64*128
    add             t0, 4
    sub           bh4d, 2
    jg .t2_loop
.t2_end:
    mova [sdstq+0*64-1*64*128+ 0], m0
    mova [sdstq+0*64-1*64*128+32], m1
    jmp .t_end

.t4:
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_gcwarp_off_w16]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m5, [pd_2]
    pmaddwd         m7, m5, m4
    pslld           m5, 16          ; 0x20000
    pmaddwd         m5, m4
    paddd           m4, m3, m7
    CWARPMV_LOOP_START 4
    packsswb        m7, m8                          ; word->byte, and interleave refs
    vpermq          m7, m7, q3120
    packsswb       xm8, xm7, xm7
    vpblendd        m9, m0, [rsp+3*16], 00001111b
    vpblendd        m0, [rsp+1*16], 00001111b
    vextracti128 [tdstq+toffq*4+32*0], m7, 1
    movq         [tdstq+toffq*2+32*4], xm8
    mova [sdstq+5*64+0*64*128+ 0], m0
    mova [sdstq+5*64+0*64*128+32], m1
    mova [sdstq+6*64+0*64*128+ 0], m9
    mova [sdstq+6*64+0*64*128+32], m1
    mova [sdstq+7*64+0*64*128+ 0], m9
    mova [sdstq+7*64+0*64*128+32], m1
    mova [sdstq+5*64+1*64*128+ 0], m0
    mova [sdstq+5*64+1*64*128+32], m1
    mova [sdstq+6*64+1*64*128+ 0], m9
    mova [sdstq+6*64+1*64*128+32], m1
    mova [sdstq+7*64+1*64*128+ 0], m9
    mova [sdstq+7*64+1*64*128+32], m1
    paddd           m3, m5
    paddd           m4, m5
    lea          tdstq, [tdstq+tstrideq*2]
    add          sdstq, 2*64*128
    add             t0, 4
    dec           bh4d
    jg .t4_loop
    vpblendd        m8, m0, [rsp+0*16], 00001111b
    vpblendd        m7, m0, [rsp+2*16], 00001111b
    mova [sdstq+0*64-1*64*128+ 0], m8
    mova [sdstq+0*64-1*64*128+32], m1
    mova [sdstq+1*64-1*64*128+ 0], m8
    mova [sdstq+1*64-1*64*128+32], m1
    mova [sdstq+2*64-1*64*128+ 0], m7
    mova [sdstq+2*64-1*64*128+32], m1
    mova [sdstq+3*64-1*64*128+ 0], m7
    mova [sdstq+3*64-1*64*128+32], m1
    mova [sdstq+4*64-1*64*128+ 0], m0
    mova [sdstq+4*64-1*64*128+32], m1
    jmp .t_end

.t8: ; also use for .t16/32
%if WIN64
    mov            r7d, bw4m
    lea             r7, [r7+toffq*2]
%else
    lea            r7d, [bw4q+toffq*2]
%endif
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_gcwarp_off_w16]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m7, [pd_2]
    pslld          m10, m7, 16      ; 0x20000
    pmaddwd         m7, m4
    pmaddwd        m10, m4
    pslld           m5, m7, 2
    mova [rsp+2*mmsize], m10
    dec           bh4d
    jz .t8_lastline
    rorx           r1d, r5m, 26
    add          sdstq, r1
.t8_yloop:
    paddd           m4, m3, m7
    mova [rsp+3*mmsize], m3
    lea            r1d, [toffq*2]
    CWARPMV_LOOP_START 8
    packsswb        m7, m8                          ; word->byte, and interleave refs
    vpermq          m7, m7, q3120
    packsswb       xm8, xm7, xm7
    vextracti128 [tdstq+r1*2+32*0], m7, 1
    movq         [tdstq+r1*1+32*4], xm8
    paddd           m3, m5
    paddd           m4, m5
    add             t0, 4
    add            r1d, 8
    cmp            r1d, r7d
    jl .t8_loop
    vpblendd       m10, m0, [rsp+1*16], 00001111b
    vpblendd        m0, [rsp+3*16], 00001111b
    mova [sdstq-3*64+0*64*128+ 0], m10
    mova [sdstq-3*64+0*64*128+32], m1
    mova [sdstq-2*64+0*64*128+ 0], m0
    mova [sdstq-2*64+0*64*128+32], m1
    mova [sdstq-1*64+0*64*128+ 0], m0
    mova [sdstq-1*64+0*64*128+32], m1
    mova [sdstq-3*64+1*64*128+ 0], m10
    mova [sdstq-3*64+1*64*128+32], m1
    mova [sdstq-2*64+1*64*128+ 0], m0
    mova [sdstq-2*64+1*64*128+32], m1
    mova [sdstq-1*64+1*64*128+ 0], m0
    mova [sdstq-1*64+1*64*128+32], m1
    mova            m3, [rsp+2*mmsize]
    paddd           m3, [rsp+3*mmsize]
    psrad           m7, m5, 2
    lea          tdstq, [tdstq+tstrideq*2]
    add          sdstq, 2*64*128
    dec           bh4d
    jg .t8_yloop
    rorx           r1d, r5m, 26
    sub          sdstq, r1
.t8_lastline:
    paddd           m4, m3, m7
    lea            r1d, [toffq*2]
    CWARPMV_LOOP_START 8l
    packsswb        m7, m8                          ; word->byte, and interleave refs
    vpermq          m7, m7, q3120
    packsswb       xm8, xm7, xm7
    vextracti128 [tdstq+r1*2+32*0], m7, 1
    movq         [tdstq+r1*1+32*4], xm8
    vpblendd        m9, m0, [rsp+0*16], 00001111b
    vpblendd       m10, m0, [rsp+1*16], 00001111b
    vpblendd        m8, m0, [rsp+2*16], 00001111b
    vpblendd        m0, [rsp+3*16], 00001111b
    mova [sdstq+0*64+1*64*128+ 0], m9
    mova [sdstq+0*64+1*64*128+32], m1
    mova [sdstq+1*64+1*64*128+ 0], m9
    mova [sdstq+1*64+1*64*128+32], m1
    mova [sdstq+2*64+1*64*128+ 0], m8
    mova [sdstq+2*64+1*64*128+32], m1
    mova [sdstq+3*64+1*64*128+ 0], m8
    mova [sdstq+3*64+1*64*128+32], m1
    mova [sdstq+4*64+1*64*128+ 0], m10
    mova [sdstq+4*64+1*64*128+32], m1
    mova [sdstq+5*64+1*64*128+ 0], m10
    mova [sdstq+5*64+1*64*128+32], m1
    mova [sdstq+6*64+1*64*128+ 0], m0
    mova [sdstq+6*64+1*64*128+32], m1
    mova [sdstq+7*64+1*64*128+ 0], m0
    mova [sdstq+7*64+1*64*128+32], m1
    paddd           m3, m5
    paddd           m4, m5
    add          sdstq, 8*64
    add             t0, 4
    add            r1d, 8
    cmp            r1d, r7d
    jl .t8l_loop
    mova [sdstq-3*64+0*64*128+ 0], m10
    mova [sdstq-3*64+0*64*128+32], m1
    mova [sdstq-2*64+0*64*128+ 0], m0
    mova [sdstq-2*64+0*64*128+32], m1
    mova [sdstq-1*64+0*64*128+ 0], m0
    mova [sdstq-1*64+0*64*128+32], m1
.t_end:
    RET
    %assign stack_offset stack_offset-gprsize
%if WIN64
    %assign regs_used regs_used-1
%else
    %assign regs_used regs_used-2
%endif
    RESET_STACK_STATE
    DEFINE_ARGS sdst, ssrc, tdst, toff, tstride, bw4, bh4, \
                tref, mat1, mat2, tswap, wedge, wswap

.spatial_only:
    mov             r6, mat2mp
    mova            m0, [ssrcq+ 0]
    mova            m1, [ssrcq+32]
    vbroadcasti128  m4, [pd_65536_0_0_65536]
    vbroadcasti128  m3, [ssrcq+refmvs_block.mat+8]  ; mat[2-5]
    vbroadcasti128  m5, [r6+8]
    vpbroadcastd    m2, [ssrcq+refmvs_block.bx4]    ; bx4, by4 as words
                                                    ; range is 0..0x3fff-w/h
    REPX {psubd x, m4}, m3, m5                      ; m2-0x10000,m3,m4,m5-0x10000
                                                    ; range is -0x7fc0,+0x7fc0
    vpbroadcastq    m4, [ssrcq+refmvs_block.mat]    ; mat[0-1]
    packssdw        m3, m5                          ; dword->word
    vpbroadcastq    m5, [r6]
    punpckhqdq      m4, m5
    vpbroadcastd    m5, [pd_1024]
    psrad           m4, 2                           ; mat[0-1] >> 2
    mov           bh4d, bh4m
    cmp     dword bw4m, 2
    jg .s3
    ; fall-through
.s2:
    ; it's in theory possible to unroll using the higher land also, but this
    ; just leads to duplicate write-out code without any additional perf gains
    WIN64_SPILL_XMM  8
    paddw           m2, [pw_cwarp_off_w8]           ; bx4 + 1, by4 + 1/3
                                                    ; range is 1-0x3fff [14bits]
    vpbroadcastd    m6, [pd_0xffff]
    vpbroadcastd    m7, [pd_0x40000]
    pmaddwd         m2, m3
    paddd           m2, m4
    pmaddwd         m3, m7
    pxor            m7, m7
    psubd           m7, m6                          ; -0xffff
.s2_loop:
    psrad           m4, m2, 31                      ; -(mvx/yi < 0)
    paddd           m4, m5                          ; 1024 - (mvx/yi < 0)
    paddd           m4, m2                          ; mvx/yi + 1024 - (mvx/yi < 0)
    psrad           m4, 11                          ; warpmv (unclipped)
    pmaxsd          m4, m7
    pminsd          m4, m6                          ; warpmv (clipped)
    vpblendd        m0, m4, 00001111b
    mova [sdstq+32*0+0*64*128], m0
    mova [sdstq+32*1+0*64*128], m1
    mova [sdstq+32*2+0*64*128], m0
    mova [sdstq+32*3+0*64*128], m1
    mova [sdstq+32*0+1*64*128], m0
    mova [sdstq+32*1+1*64*128], m1
    mova [sdstq+32*2+1*64*128], m0
    mova [sdstq+32*3+1*64*128], m1
    cmp           bh4d, 2
    je .s2_break
    vperm2i128      m0, m4, 0x13
    mova [sdstq+32*0+2*64*128], m0
    mova [sdstq+32*1+2*64*128], m1
    mova [sdstq+32*2+2*64*128], m0
    mova [sdstq+32*3+2*64*128], m1
    mova [sdstq+32*0+3*64*128], m0
    mova [sdstq+32*1+3*64*128], m1
    mova [sdstq+32*2+3*64*128], m0
    mova [sdstq+32*3+3*64*128], m1
    paddd           m2, m3
    add          sdstq, 128*64*4
    sub           bh4d, 4
    jg .s2_loop
.s2_break:
    WIN64_RESTORE_XMM
    RET

.s3:
    WIN64_SPILL_XMM 11
    vpbroadcastd    m9, bh4m
    paddw           m8, m2, [pw_cwarp_off_w16bot]   ; bx4 + 1/3, by4 - 1
    pslld           m9, 16
    vpbroadcastd    m6, [pd_0xffff]
    vpbroadcastd    m7, [pd_4]
    paddw           m8, m9
    pmaddwd         m8, m3
    paddd           m8, m4
    pmaddwd         m9, m3, m7
    pxor            m7, m7
    psubd           m7, m6                          ; -0xffff
    sub           bh4d, 2
    jz .last_line
    paddw           m2, [pw_cwarp_off_w16top]       ; bx4 - 3/1, by4 + 1
                                                    ; range is 1-0x3fff [14bits]
%if WIN64
    vpbroadcastd   m10, bw4m
%else
    movd          xm10, bw4d
    vpbroadcastd   m10, xm10
%endif
    paddw           m2, m10
    pmaddwd         m2, m3
    paddd           m2, m4
    vpbroadcastd    m4, [pd_0x20000]
    pmaddwd         m3, m4
    rorx          bw4d, bw4m, 26
    add          sdstq, bw4q
    neg           bw4q
.s3_loop:
    psrad           m4, m2, 31                      ; -(mvx/yi < 0)
    paddd           m4, m5                          ; 1024 - (mvx/yi < 0)
    paddd           m4, m2                          ; mvx/yi + 1024 - (mvx/yi < 0)
    psrad           m4, 11                          ; warpmv (unclipped)
    pmaxsd          m4, m7
    pminsd          m4, m6                          ; warpmv (clipped)
    vpblendd        m0, m4, 00001111b
    mova  [sdstq-32*6+128*64*0], m0
    mova  [sdstq-32*5+128*64*0], m1
    mova  [sdstq-32*6+128*64*1], m0
    mova  [sdstq-32*5+128*64*1], m1
    vperm2i128      m0, m4, 0x13
    mova  [sdstq-32*4+128*64*0], m0
    mova  [sdstq-32*3+128*64*0], m1
    mova  [sdstq-32*2+128*64*0], m0
    mova  [sdstq-32*1+128*64*0], m1
    mova  [sdstq-32*4+128*64*1], m0
    mova  [sdstq-32*3+128*64*1], m1
    mova  [sdstq-32*2+128*64*1], m0
    mova  [sdstq-32*1+128*64*1], m1
    paddd           m2, m3
    add          sdstq, 128*64*2
    sub           bh4d, 2
    jg .s3_loop
    jmp .last_line_loop
.last_line:
    rorx          bw4d, bw4m, 26
    add          sdstq, bw4q
    neg           bw4q
.last_line_loop:
    psrad           m4, m8, 31                      ; -(mvx/yi < 0)
    paddd           m4, m5                          ; 1024 - (mvx/yi < 0)
    paddd           m4, m8                          ; mvx/yi + 1024 - (mvx/yi < 0)
    psrad           m4, 11                          ; warpmv (unclipped)
    pmaxsd          m4, m7
    pminsd          m4, m6                          ; warpmv (clipped)
    vpblendd        m0, m4, 00001111b
    mova [sdstq+bw4q+0*32+128*64], m0
    mova [sdstq+bw4q+1*32+128*64], m1
    mova [sdstq+bw4q+2*32+128*64], m0
    mova [sdstq+bw4q+3*32+128*64], m1
    vperm2i128      m4, m0, 0x31
    mova [sdstq+bw4q+4*32+128*64], m4
    mova [sdstq+bw4q+5*32+128*64], m1
    mova [sdstq+bw4q+6*32+128*64], m4
    mova [sdstq+bw4q+7*32+128*64], m1
    paddd           m8, m9
    add           bw4q, 64*4
    jl .last_line_loop
    mova  [sdstq-32*6], m0
    mova  [sdstq-32*5], m1
    mova  [sdstq-32*4], m4
    mova  [sdstq-32*3], m1
    mova  [sdstq-32*2], m4
    mova  [sdstq-32*1], m1
    WIN64_RESTORE_XMM
    RET

.gmv:
    ; for global motion, only temporal MVs are warp-adjusted
    test         tdstq, tdstq
    jz mangle(private_prefix %+ _splat_mv_avx2).spatial

    ; temporal loop
%if WIN64
    PUSH            r8
    WIN64_SPILL_XMM 16
    %define GMV_END .gmv_end
%else
    %define GMV_END mangle(private_prefix %+ _splat_mv_avx2).spatial
%endif
    movifnidn    mat1q, mat1mp
    mov             r6, mat2mp
    vpbroadcastd    m0, [pw_2080]
    psrlw          m11, m0, 7                       ; pw_16
    vpbroadcastw    m1, trefm                       ; t_src.ref
    pxor          xm13, xm13
    punpcklbw       m1, m13
    punpcklwd       m1, m13

    vbroadcasti128  m5, [pd_65536_0_0_65536]
    vbroadcasti128  m4, [mat1q+8]                   ; mat[2-5]
    vbroadcasti128  m7, [r6+8]
    vpbroadcastd    m3, [ssrcq+refmvs_block.bx4]    ; bx4, by4 as words
                                                    ; range is 0..0x3fff-w/h
    REPX {psubd x, m5}, m4, m7                      ; m2-0x10000,m3,m4,m5-0x10000
                                                    ; range is -0x7fc0,+0x7fc0
    vpbroadcastq    m5, [mat1q]                     ; mat[0-1]
    vpbroadcastq    m8, [r6]
    packssdw        m4, m7                          ; dword->word (and duplicate)
    punpcklqdq      m5, m8
    cmp    byte tswapm, 0
    je .no_swap_t
    REPX {pshufd x, x, q1032}, m4, m5
.no_swap_t:
    vpbroadcastd    m6, [pd_1024]
    psrad           m5, 2                           ; mat[0-1] >> 2
    vpbroadcastq    m2, [pd_0_1]
    vpbroadcastd    m7, wswapm
    pxor            m2, m7
    ; set up dynamic increment for wedge pointer (4 if wedge!=NULL)
    mov             t0, wedgemp

    lea             r6, [splat_comp_warpmv_avx2_table]
    tzcnt          r7d, bw4m
    movsxd          r7, [r6+r7*4-4]
    add             r7, r6
    mov           bh4d, bh4m
    lea       tstrideq, [tstrideq*3]
    shr           bh4d, 1
    jmp             r7

%macro CWARPGMV_LOOP_START 1 ; size
.gmv_t%1_loop:
    pabsd           m9, m3
    pabsd          m10, m4
    packssdw        m7, m3, m4                      ; sign(v) [words]
    REPX {paddd x, m6}, m9, m10
    REPX {psrld x, 11}, m9, m10                     ; abs(warpmv)
    ; any clipped mv is INVALID_TRAJ so we can skip clipping
    cvtdq2ps        m8, m9
    cvtdq2ps       m12, m10
    packssdw        m9, m10                         ; absv [words]
    REPX {psrld x, 19}, m8, m12                     ; float exponent+4 mantissa msbs
    packssdw        m8, m12
    pminsw          m9, m11
    psubw           m8, m0                          ; quantize_mv_comp() if absv>=16
    pmaxsw          m9, m8                          ; quantize_mv_comp()
    psrlw          m10, m9, 7                       ; absv >= 2048
    psignd         m10, m15                         ; <0 if absv >= 2048 for x or y comp
    psignw          m9, m7

    blendvps        m8, m9, m15, m10                ; interleave -0x80 if invalid

    ; t0 is a pointer to the wedge array, but this pointer could be NULL.
    ; We unconditionally add to this pointer, the max index is in the [0,1024]
    ; range, which is well below the limits of the first page (4096). IOW, any
    ; value below 1024 must originate from NULL.
    ; The practical benefit of this is that we don't need to calculate a
    ; conditional-add value, which would cost a few extra instructions.
    cmp             t0, 1024
    jl .gmv_t%1_no_wedge
    vpmovzxbq       m9, [t0]                        ; d [range: 0-2]
    pshufd          m9, m9, q2200
    pcmpeqd         m9, m2                          ; if wswap^d==0: 4xm1,4x0
                                                    ; if wswap^d==1: 4x0,4xm1
                                                    ; else:          0
    vpblendvb       m8, m15, m9                     ; mv w/ wedge-invalidation
.gmv_t%1_no_wedge:
    pcmpeqd         m7, m8, m15                     ; is mv0 or mv1 invalid
    pshufd          m9, m8, q2301                   ; mv[1,0]
    vpblendvb       m8, m9, m7                      ; if both mvs are valid: mv[0,1]
                                                    ; if mv1 is invalid: mv[0,0]
                                                    ; if mv0 is invalid: mv[1,1]
                                                    ; if both mvs are invalid: -0x80
    pshufd          m9, m1, q2301                   ; ref[1,0]
    vpblendvb       m9, m1, m9, m7                  ; if both mvs are valid: ref[0,1]
                                                    ; if mv1 is invalid: ref[0,0]
                                                    ; if mv0 is invalid: ref[1,1]
    pcmpeqq         m7, m8, m15                     ; are both mvs invalid
    por             m7, m9                          ; if both mvs are valid: ref[0,1]
                                                    ; if mv1 is invalid: ref[0,0]
                                                    ; if mv0 is invalid: ref[1,1]
                                                    ; if both mvs are invalid: -1
%endmacro

.gmv_t1:
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_gcwarp_off_w8]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m5, [pd_0x20000]
    pmaddwd         m5, m4
    paddd           m4, m3, m5
    pslld           m5, 2
    CWARPGMV_LOOP_START 1
    packsswb        m8, m7                          ; word->byte, and interleave refs
    packsswb       xm7, xm8, xm8
    movd   [tdstq+toffq*4+32*0], xm8
    pextrw [tdstq+toffq*2+32*4], xm7, 2
    cmp           bh4d, 1
    je GMV_END
    lea          tdstq, [tdstq+tstrideq*2]
    pextrd [tdstq+toffq*4+32*0], xm8, 1
    pextrw [tdstq+toffq*2+32*4], xm7, 3
    cmp           bh4d, 2
    je GMV_END
    vextracti128   xm8, m8, 1
    packsswb       xm7, xm8, xm8
    lea          tdstq, [tdstq+tstrideq*2]
    movd   [tdstq+toffq*4+32*0], xm8
    pextrw [tdstq+toffq*2+32*4], xm7, 2
    lea          tdstq, [tdstq+tstrideq*2]
    pextrd [tdstq+toffq*4+32*0], xm8, 1
    pextrw [tdstq+toffq*2+32*4], xm7, 3
    lea          tdstq, [tdstq+tstrideq*2]
    paddd           m3, m5
    paddd           m4, m5
    add             t0, 4
    sub           bh4d, 4
    jg .gmv_t1_loop
    jmp GMV_END

.gmv_t2:
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_cwarp_off_w8]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m5, [pd_2]
    pmaddwd         m7, m5, m4
    pslld           m5, 17          ; 0x40000
    pmaddwd         m5, m4
    paddd           m4, m3, m7
    CWARPGMV_LOOP_START 2
    packsswb        m7, m8                          ; word->byte, and interleave refs
    packsswb       xm8, xm7, xm7
    movhps [tdstq+toffq*4+32*0], xm7
    movd   [tdstq+toffq*2+32*4], xm8
    cmp           bh4d, 1
    je GMV_END
    vextracti128   xm7, m7, 1
    packsswb       xm8, xm7, xm7
    lea          tdstq, [tdstq+tstrideq*2]
    movhps [tdstq+toffq*4+32*0], xm7
    movd   [tdstq+toffq*2+32*4], xm8
    lea          tdstq, [tdstq+tstrideq*2]
    paddd           m3, m5
    paddd           m4, m5
    add             t0, 4
    sub           bh4d, 2
    jg .gmv_t2_loop
    jmp GMV_END

.gmv_t4:
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_gcwarp_off_w16]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m5, [pd_2]
    pmaddwd         m7, m5, m4
    pslld           m5, 16          ; 0x20000
    pmaddwd         m5, m4
    paddd           m4, m3, m7
    CWARPGMV_LOOP_START 4
    packsswb        m7, m8                          ; word->byte, and interleave refs
    vpermq          m7, m7, q3120
    packsswb       xm8, xm7, xm7
    vextracti128 [tdstq+toffq*4+32*0], m7, 1
    movq         [tdstq+toffq*2+32*4], xm8
    paddd           m3, m5
    paddd           m4, m5
    lea          tdstq, [tdstq+tstrideq*2]
    add             t0, 4
    dec           bh4d
    jg .gmv_t4_loop
    jmp GMV_END

.gmv_t8: ; also use for .gmv_t16/32
%if WIN64
    mov            r7d, bw4m
    lea             r7, [r7+toffq*2]
%else
    lea            r7d, [bw4q+toffq*2]
%endif
    PUSH            t1
    vpbroadcastd   m15, [pw_m128]
    paddw           m3, [pw_gcwarp_off_w16]
    pmaddwd         m3, m4
    paddd           m3, m5
    vpbroadcastd    m7, [pd_2]
    pslld          m14, m7, 16      ; 0x20000
    pmaddwd         m7, m4
    pmaddwd        m14, m4
    pslld           m5, m7, 2
.gmv_t8_yloop:
    paddd           m4, m3, m7
    mova           m13, m3
    lea            t1d, [toffq*2]
    CWARPGMV_LOOP_START 8
    packsswb        m7, m8                          ; word->byte, and interleave refs
    vpermq          m7, m7, q3120
    packsswb       xm8, xm7, xm7
    vextracti128 [tdstq+t1*2+32*0], m7, 1
    movq         [tdstq+t1*1+32*4], xm8
    paddd           m3, m5
    paddd           m4, m5
    add             t0, 4
    add            t1d, 8
    cmp            t1d, r7d
    jl .gmv_t8_loop
    paddd           m3, m13, m14
    psrad           m7, m5, 2
    lea          tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jg .gmv_t8_yloop
    POP             t1
%if WIN64
.gmv_end:
    WIN64_RESTORE_XMM
    POP             r8
%endif
    jmp mangle(private_prefix %+ _splat_mv_avx2).spatial

INIT_YMM avx2
cglobal splat_comp_wedgemv, 5, 8, 3, sdst, ssrc, tdst, toff, tstride, bw4, bh4, \
                                     tmv, tref, wedge, wswap
    test         tdstq, tdstq
    jz mangle(private_prefix %+ _splat_mv_avx2).spatial

    ; temporal loop
    vpbroadcastd    m0, tmvm
    vpbroadcastd    m1, [pb_128]
    vpbroadcastd    m2, wswapm
    vpbroadcastd    m3, [pd_0xffff]
    vpbroadcastw    m4, trefm
    pxor            m5, m5
    punpcklbw       m4, m4, m5          ; t_src.ref in 2 words
    pshuflw         m5, m4, q2301
    pshufhw         m5, m5, q2301       ; t_src.ref[1,0]
    lea             r6, [splat_comp_wedgemv_avx2_table]
    tzcnt          r7d, bw4m
    movsxd          r7, [r6+r7*4-4]
    add             r7, r6
    mov           bh4d, bh4m
    lea       tstrideq, [tstrideq*3]
    shr           bh4d, 1
    jmp             r7

    DEFINE_ARGS sdst, ssrc, tdst, toff, tstride, bw4, bh4, wedge

%macro COMP_WEDGEMV_LOOP_START 1 ; len
.t%1:
    mov         wedgeq, r9mp
    WIN64_SPILL_XMM  9
.t%1_loop:
    pmovzxbd        m6, [wedgeq]        ; d [range: 0-2]
    pxor            m6, m2              ; d^wswap [range: 0-3]
    pslld           m6, 4
    vpsllvd         m6, m3, m6          ; if d^wswap==0:  2x-1,14x0
                                        ; if d^w_swap==1: 2x0,2x-1,12x0
                                        ; else:           16x0
    vpblendvb       m6, m0, m1, m6      ; t_src.mv w/ invalidated wedge-MVs

    pcmpeqw         m7, m6, m1          ; whether mv0 or mv1 are invalid
    pshuflw         m8, m6, q2301       ; t_src.mv[1,0]
    pshufhw         m8, m8, q2301       ; t_src.mv[1,0]
    vpblendvb       m6, m6, m8, m7      ; if both mvs are valid:    mv0, mv1
                                        ; if mv0=invalid&mv1=valid: mv1 [2x]
                                        ; if mv0=valid&mv1=invalid: mv0 [2x]
                                        ; if both mvs are invalid:  invalid_mv [2x]
    vpblendvb       m7, m4, m5, m7      ; if both mvs are valid:    ref0, ref1
                                        ; if mv0=invalid&mv1=valid: ref1 [2x]
                                        ; if mv0=valid&mv1=invalid: ref0 [2x]
    pcmpeqd         m8, m6, m1          ; whether mv0 and mv1 are invalid
    por             m7, m8              ; if both mvs are valid:    ref0, ref1
                                        ; if mv0=invalid&mv1=valid: ref1 [2x]
                                        ; if mv0=valid&mv1=invalid: ref0 [2x]
                                        ; if both mvs are invalid:  -1
    packsswb        m7, m7
%endmacro

    INIT_XMM avx2
    COMP_WEDGEMV_LOOP_START 1
    movd   [tdstq+toffq*4+32*0], m6
    pextrw [tdstq+toffq*2+32*4], m7, 0
    dec           bh4d
    jz .t1_break
    lea          tdstq, [tdstq+tstrideq*2]
    pextrd [tdstq+toffq*4+32*0], m6, 1
    pextrw [tdstq+toffq*2+32*4], m7, 1
    dec           bh4d
    jz .t1_break
    lea          tdstq, [tdstq+tstrideq*2]
    pextrd [tdstq+toffq*4+32*0], m6, 2
    pextrw [tdstq+toffq*2+32*4], m7, 2
    lea          tdstq, [tdstq+tstrideq*2]
    pextrd [tdstq+toffq*4+32*0], m6, 3
    pextrw [tdstq+toffq*2+32*4], m7, 3
    lea          tdstq, [tdstq+tstrideq*2]
    add         wedgeq, 4
    sub           bh4d, 2
    jg .t1_loop
.t1_break:
    WIN64_RESTORE_XMM
    jmp mangle(private_prefix %+ _splat_mv_avx2).spatial

    INIT_YMM avx2
    COMP_WEDGEMV_LOOP_START 2
    movq [tdstq+toffq*4+32*0], xm6
    movd [tdstq+toffq*2+32*4], xm7
    dec           bh4d
    jz .t2_break
    lea          tdstq, [tdstq+tstrideq*2]
    movhps [tdstq+toffq*4+32*0], xm6
    pextrd [tdstq+toffq*2+32*4], xm7, 1
    dec           bh4d
    jz .t2_break
    lea          tdstq, [tdstq+tstrideq*2]
    vextracti128   xm6, m6, 1
    vextracti128   xm7, m7, 1
    movq [tdstq+toffq*4+32*0], xm6
    movd [tdstq+toffq*2+32*4], xm7
    lea          tdstq, [tdstq+tstrideq*2]
    movhps [tdstq+toffq*4+32*0], xm6
    pextrd [tdstq+toffq*2+32*4], xm7, 1
    lea          tdstq, [tdstq+tstrideq*2]
    add         wedgeq, 8
    sub           bh4d, 2
    jg .t2_loop
.t2_break:
    WIN64_RESTORE_XMM
    jmp mangle(private_prefix %+ _splat_mv_avx2).spatial

    COMP_WEDGEMV_LOOP_START 4
    movu [tdstq+toffq*4+32*0], xm6
    movq [tdstq+toffq*2+32*4], xm7
    lea          tdstq, [tdstq+tstrideq*2]
    dec           bh4d
    jz .t4_break
    vextracti128   xm7, m7, 1
    vextracti128 [tdstq+toffq*4+32*0], m6, 1
    movq         [tdstq+toffq*2+32*4], xm7
    lea          tdstq, [tdstq+tstrideq*2]
    add         wedgeq, 8
    dec           bh4d
    jg .t4_loop
.t4_break:
    WIN64_RESTORE_XMM
    jmp mangle(private_prefix %+ _splat_mv_avx2).spatial

    COMP_WEDGEMV_LOOP_START 8
    vpermq          m7, m7, q2020
    mova [tdstq+toffq*4+32*0], m6
    mova [tdstq+toffq*2+32*4], xm7
    lea          tdstq, [tdstq+tstrideq*2]
    add         wedgeq, 8
    dec           bh4d
    jg .t8_loop
    WIN64_RESTORE_XMM
    jmp mangle(private_prefix %+ _splat_mv_avx2).spatial

INIT_YMM avx2
cglobal update_temporal, 5, 8, 14, mvdst, off, tstride, mv, w8, h8, step, ref
    vpbroadcastw    xm4, refm
    movifnidn       h8d, h8m
    lea            refq, [mvdstq+offq*2+32*4]       ; &t_dst->ref[off_x8]
    lea          mvdstq, [mvdstq+offq*4]            ; &t_dst->mv[off_x8]
    pmovsxbd         m4, xm4                        ; ref[0,1]
    sub            refq, mvdstq
    lea        tstrideq, [tstrideq*3]
    vpbroadcastd     m7, [pw_2080]
    vpbroadcastd     m5, [pw_m128]
    add        tstrideq, tstrideq                   ; (t_stride >> 5) * 192
    psrlw            m6, m7, 7                      ; pw_16
    pshufd           m9, m4, q2301                  ; ref[1,0]
    pxor             m8, m8
    lea             r6d, [w8q*2-1]
    bsr             r6d, r6d                        ; clipped w8 is rounded up
    mov             r1d, stepm
    lea             r6d, [r6+r1*4-4]
    lea              r1, [update_temporal_avx2_table]
    movsxd           r6, [r1+r6*4]
    add              r6, r1
    DEFINE_ARGS mvdst, roff, tstride, mv, w8, h8, refoff2, refoff
    jmp              r6
.s1_w8:
    movu            xm0, [mvq+16*0]
    movu            xm1, [mvq+16*1]
    vinserti128      m0, [mvq+16*2], 1
    vinserti128      m1, [mvq+16*3], 1
    movu           xm10, [mvq+16*4]
    movu           xm11, [mvq+16*5]
    vinserti128     m10, [mvq+16*6], 1
    vinserti128     m11, [mvq+16*7], 1
    call .quant
    mova            m12, m2
    mova            m13, m3
    mova             m0, m10
    mova             m1, m11
    call .quant
    packsswb        m12, m2
    packssdw        m13, m3
    vpermq           m2, m12, q3120                 ; qmvpair[8]
    vextracti128    xm3, m13, 1
    packsswb       xm13, xm3
    pshufd          xm3, xm13, q3120                ; refpair[8]
    movu       [mvdstq], m2
    movu [mvdstq+refoffq], xm3
    sub             mvq, -16*8
    add          mvdstq, tstrideq
    dec             h8d
    jg .s1_w8
    RET
.s1_w4:
    movu            xm0, [mvq+16*0]
    movu            xm1, [mvq+16*1]
    vinserti128      m0, [mvq+16*2], 1
    vinserti128      m1, [mvq+16*3], 1
    call .quant
    vextracti128    xm0, m2, 1
    packsswb        xm2, xm0                        ; qmvpair[4]
    vextracti128    xm1, m3, 1
    packssdw        xm3, xm1
    packsswb        xm3, xm3                        ; refpair[4]
    movu       [mvdstq], xm2
    movq [mvdstq+refoffq], xm3
    sub             mvq, -16*8
    add          mvdstq, tstrideq
    dec             h8d
    jg .s1_w4
    RET
.s1_w2:
    lea        refoff2q, [refoffq+tstrideq]
.s1_w2_loop:
    movu            xm0, [mvq+16*0]                 ; 2 rows
    movu            xm1, [mvq+16*1]
    vinserti128      m0, [mvq+16*8], 1
    vinserti128      m1, [mvq+16*9], 1
    call .quant
    vextracti128    xm0, m2, 1
    packsswb        xm2, xm0                        ; qmvpair[4]
    vextracti128    xm1, m3, 1
    packssdw        xm3, xm1
    packsswb        xm3, xm3                        ; refpair[4]
    movq       [mvdstq], xm2
    movd [mvdstq+refoffq], xm3
    dec             h8d
    jz .s1_w2_end
    movhps [mvdstq+tstrideq], xm2
    pextrd [mvdstq+refoff2q], xm3, 1
    add             mvq, 16*16
    lea          mvdstq, [mvdstq+tstrideq*2]
    dec             h8d
    jg .s1_w2_loop
.s1_w2_end:
    RET
.s1_w1:
    lea        refoff2q, [refoffq+tstrideq]
.s1_w1_loop:
    movu            xm0, [mvq+16*0]                 ; 4 rows
    movu            xm1, [mvq+16*8]
    vinserti128      m0, [mvq+16*16], 1
    vinserti128      m1, [mvq+16*24], 1
    call .quant
    vextracti128    xm0, m2, 1
    packsswb        xm2, xm0                        ; qmvpair[4]
    vextracti128    xm1, m3, 1
    packssdw        xm3, xm1
    packsswb        xm3, xm3                        ; refpair[4]
    movd       [mvdstq], xm2
    pextrw [mvdstq+refoffq], xm3, 0
    cmp             h8d, 2
    jl .s1_w1_end
    pextrd [mvdstq+tstrideq], xm2, 1
    pextrw [mvdstq+refoff2q], xm3, 1
    je .s1_w1_end
    lea          mvdstq, [mvdstq+tstrideq*2]
    pextrd     [mvdstq], xm2, 2
    pextrw [mvdstq+refoffq], xm3, 2
    cmp             h8d, 4
    jl .s1_w1_end
    pextrd [mvdstq+tstrideq], xm2, 3
    pextrw [mvdstq+refoff2q], xm3, 3
    je .s1_w1_end
    add             mvq, 16*32
    lea          mvdstq, [mvdstq+tstrideq*2]
    sub             h8d, 4
    jmp .s1_w1_loop
.s1_w1_end:
    RET
.s2_w8:
    xor           roffd, roffd
    cmp             h8d, 1
    cmovg         roffq, tstrideq                   ; 0 if there is no second row
    lea        refoff2q, [refoffq+roffq]
.s2_w8_loop:
    movu            xm0, [mvq+16*0]
    movu            xm1, [mvq+16*1]
    vinserti128      m0, [mvq+16*2], 1
    vinserti128      m1, [mvq+16*3], 1
    call .quant
    packsswb         m2, m2
    punpckldq        m2, m2                         ; qmvpair[4*2]
    vextracti128    xm1, m3, 1
    packssdw        xm3, xm1
    packsswb        xm3, xm3
    punpcklwd       xm3, xm3                        ; refpair[4*2]
    movu       [mvdstq], m2
    movu [mvdstq+roffq], m2
    movu [mvdstq+refoffq], xm3
    movu [mvdstq+refoff2q], xm3
    sub             mvq, -16*8
    lea          mvdstq, [mvdstq+tstrideq*2]
    sub             h8d, 2
    jg .s2_w8_loop
    RET
.s2_w4:
    xor           roffd, roffd
    cmp             h8d, 1
    cmovg         roffq, tstrideq                   ; 0 if there is no second row
    lea        refoff2q, [refoffq+roffq]
.s2_w4_loop:
    movu            xm0, [mvq+16*0]                 ; 2 rows
    movu            xm1, [mvq+16*1]
    vinserti128      m0, [mvq+16*8], 1
    vinserti128      m1, [mvq+16*9], 1
    call .quant
    packsswb         m2, m2
    punpckldq        m2, m2                         ; qmvpair[4*2]
    vextracti128    xm1, m3, 1
    packssdw        xm3, xm1
    packsswb        xm3, xm3
    punpcklwd       xm3, xm3                        ; refpair[4*2]
    movu       [mvdstq], xm2
    movu [mvdstq+roffq], xm2
    movq [mvdstq+refoffq], xm3
    movq [mvdstq+refoff2q], xm3
    sub             h8d, 2
    jle .s2_w4_end
    vextracti128    xm2, m2, 1
    lea          mvdstq, [mvdstq+tstrideq*2]
    movu       [mvdstq], xm2
    movu [mvdstq+tstrideq], xm2
    movhps [mvdstq+refoffq], xm3
    movhps [mvdstq+refoff2q], xm3
    add             mvq, 16*16
    lea          mvdstq, [mvdstq+tstrideq*2]
    sub             h8d, 2
    jg .s2_w4_loop
.s2_w4_end:
    RET
.s2_w2:
    xor           roffd, roffd
    cmp             h8d, 1
    cmovg         roffq, tstrideq                   ; 0 if there is no second row
    lea        refoff2q, [refoffq+roffq]
    movu            xm0, [mvq+16*0]                 ; 4 rows
    movu            xm1, [mvq+16*8]
    vinserti128      m0, [mvq+16*16], 1
    vinserti128      m1, [mvq+16*24], 1
    call .quant
    packsswb         m2, m2
    punpckldq        m2, m2                         ; qmvpair[4*2]
    vextracti128    xm1, m3, 1
    packssdw        xm3, xm1
    packsswb        xm3, xm3
    punpcklwd       xm3, xm3                        ; refpair[4*2]
    movq       [mvdstq], xm2
    movq [mvdstq+roffq], xm2
    movd [mvdstq+refoffq], xm3
    movd [mvdstq+refoff2q], xm3
    sub             h8d, 2
    jle .s2_w2_end
    lea          mvdstq, [mvdstq+tstrideq*2]
    movhps     [mvdstq], xm2
    movhps [mvdstq+tstrideq], xm2
    pextrd [mvdstq+refoffq], xm3, 1
    pextrd [mvdstq+refoff2q], xm3, 1
    sub             h8d, 2
    jle .s2_w2_end
    vextracti128    xm2, m2, 1
    lea          mvdstq, [mvdstq+tstrideq*2]
    movq       [mvdstq], xm2
    movq [mvdstq+tstrideq], xm2
    pextrd [mvdstq+refoffq], xm3, 2
    pextrd [mvdstq+refoff2q], xm3, 2
    sub             h8d, 2
    jle .s2_w2_end
    lea          mvdstq, [mvdstq+tstrideq*2]
    movhps     [mvdstq], xm2
    movhps [mvdstq+tstrideq], xm2
    pextrd [mvdstq+refoffq], xm3, 3
    pextrd [mvdstq+refoff2q], xm3, 3
.s2_w2_end:
    RET
.s2_w1:
    xor           roffd, roffd
    cmp             h8d, 1
    cmovg         roffq, tstrideq                   ; 0 if there is no second row
    lea        refoff2q, [refoffq+roffq]
    movu            xm0, [mvq+16*0]                 ; 4 rows
    movu            xm1, [mvq+16*8]
    vinserti128      m0, [mvq+16*16], 1
    vinserti128      m1, [mvq+16*24], 1
    call .quant
    vextracti128    xm0, m2, 1
    packsswb        xm2, xm0                        ; qmvpair[4]
    vextracti128    xm1, m3, 1
    packssdw        xm3, xm1
    packsswb        xm3, xm3                        ; refpair[4]
    movd       [mvdstq], xm2
    movd [mvdstq+roffq], xm2
    pextrw [mvdstq+refoffq], xm3, 0
    pextrw [mvdstq+refoff2q], xm3, 0
    sub             h8d, 2
    jle .s2_w1_end
    lea          mvdstq, [mvdstq+tstrideq*2]
    pextrd     [mvdstq], xm2, 1
    pextrd [mvdstq+tstrideq], xm2, 1
    pextrw [mvdstq+refoffq], xm3, 1
    pextrw [mvdstq+refoff2q], xm3, 1
    sub             h8d, 2
    jle .s2_w1_end
    lea          mvdstq, [mvdstq+tstrideq*2]
    pextrd     [mvdstq], xm2, 2
    pextrd [mvdstq+tstrideq], xm2, 2
    pextrw [mvdstq+refoffq], xm3, 2
    pextrw [mvdstq+refoff2q], xm3, 2
    sub             h8d, 2
    jle .s2_w1_end
    lea          mvdstq, [mvdstq+tstrideq*2]
    pextrd     [mvdstq], xm2, 3
    pextrd [mvdstq+tstrideq], xm2, 3
    pextrw [mvdstq+refoffq], xm3, 3
    pextrw [mvdstq+refoff2q], xm3, 3
.s2_w1_end:
    RET
.quant:
    pabsd            m2, m0
    pabsd            m3, m1
    packssdw         m0, m1                         ; v [words]
    REPX {cvtdq2ps x, x}, m2, m3
    REPX {psrld    x, 19}, m2, m3                   ; float exponent+4 mantissa msbs
    packssdw         m2, m3
    pabsw            m1, m0                         ; absv [words]
    psubw            m2, m7                         ; quantize_mv_comp() if absv>=16
    pminsw           m1, m6
    pmaxsw           m2, m1                         ; quantize_mv_comp()
    psrlw            m1, m2, 7                      ; absv >= 2048
    psignw           m2, m0
    pcmpeqd          m1, m8                         ; absv < 2048 for x+y comps
    pblendvb         m2, m5, m2, m1                 ; -0x80 if invalid
    pshufd           m0, m2, q2301
    pblendvb         m2, m0, m2, m1                 ; if mv0 is invalid: mv[1,1]
                                                    ; if mv1 is invalid: mv[0,0]
    pblendvb         m3, m9, m4, m1                 ; same for ref
    pcmpeqq          m1, m2, m5                     ; are both mvs invalid
    por              m3, m1                         ; if so, ref = -1
    ret
