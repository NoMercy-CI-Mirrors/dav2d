/*
 * Copyright © 2021, VideoLAN and dav2d authors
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

#include "tests/checkasm/internal.h"
#include "common/attributes.h"
#include "src/env.h"
#include "src/refmvs.h"
#include "src/wedge.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static inline enum BlockSize bs_from_bwh4(const int bw4, const int bh4) {
    for (enum BlockSize bs = 0; bs < N_BS_SIZES; bs++) {
        const uint8_t *const b_dim = dav2d_block_dimensions[bs];
        if (b_dim[0] == bw4 && b_dim[1] == bh4) return bs;
    }
    return BS_INVALID;
}

static inline int gen_mv(const int total_bits, int spel_bits) {
    int bits = rnd() & ((1 << spel_bits) - 1);
    do {
        bits |= (rnd() & 1) << spel_bits;
    } while (rnd() & 1 && ++spel_bits < total_bits);
    // the do/while makes it relatively more likely to be close to zero (fpel)
    // than far away
    return rnd() & 1 ? -bits : bits;
}

static void dump_spatial_mv(const char *const tag, const refmvs_block *const a,
                            const int is_warp)
{
    fprintf(stderr, "%s: mv0=y:%d,x:%d|mv1=y:%d,x:%d|ref=%d,%d|bs=%d|mf=%d|bx4=%d,by4=%d",
            tag, a->mv[0].y, a->mv[0].x, a->mv[1].y, a->mv[1].x,
            a->ref.ref[0], a->ref.ref[1], a->bs, a->mf, a->bx4, a->by4);
    if (is_warp)
        fprintf(stderr, "|lmv0=y:%d,x:%d|lmv1=y:%d,x:%d|mat=%d,%d,%d,%d,%d,%d",
                a->lmv[0].y, a->lmv[0].x, a->lmv[1].y, a->lmv[1].x,
                a->m[0], a->m[1], a->m[2], a->m[3], a->m[4], a->m[5]);
    fprintf(stderr, "\n");
}

static int check_spatial_mv(const refmvs_block *a, const ptrdiff_t as,
                            const refmvs_block *b, const ptrdiff_t bs,
                            const int w, const int h, const int is_warp)
{
    for (int y = 0; y < h; y++) {
        // only the right-most 3 columns are filled in, except for the last line
        for (int x = (y + 1 == h ? 0 : imax(w - 3, 0)); x < w; x++)
            if (memcmp(&a[x], &b[x],
                       is_warp ? sizeof(refmvs_block) : offsetof(refmvs_block, lmv)))
            {
                if (fail()) {
                    fprintf(stderr, "spatial %dx%d,y4=%d,x4=%d\n", w * 4, h * 4, y, x);
                    dump_spatial_mv("c", &a[x], is_warp);
                    dump_spatial_mv("s", &b[x], is_warp);
                }
                return 1;
            }
        a += as;
        b += bs;
    }
    return 0;
}

static void dump_temporal_mv(const char *const tag,
                             const refmvs_temporal_block *const a,
                             const ptrdiff_t sub_pos)
{
    fprintf(stderr, "%s: mv0=y:%d,x:%d|mv1=y:%d,x:%d|ref=%d,%d\n",
            tag, a->mv[sub_pos].mv[0].y, a->mv[sub_pos].mv[0].x,
            a->mv[sub_pos].mv[1].y, a->mv[sub_pos].mv[1].x,
            a->ref[sub_pos].ref[0], a->ref[sub_pos].ref[1]);
}

static int check_temporal_mv(const refmvs_temporal_block *a, const ptrdiff_t as,
                             const refmvs_temporal_block *b, const ptrdiff_t bs,
                             const int w, const int h)
{
    const int th = (h + 1) >> 1, tw = (w + 1) >> 1;
    for (int y = 0; y < th; y++) {
        for (int x = 0; x < tw; x++) {
            if (a[x >> 5].mv[x & 31].n != b[x >> 5].mv[x & 31].n ||
                a[x >> 5].ref[x & 31].pair != b[x >> 5].ref[x & 31].pair)
            {
                if (fail()) {
                    fprintf(stderr, "temporal %dx%d,y8=%d,x8=%d\n", w * 4, h * 4, y, x);
                    dump_temporal_mv("c", &a[x >> 5], x & 31);
                    dump_temporal_mv("s", &b[x >> 5], x & 31);
                }
                return 1;
            }
        }
        a += as >> 5;
        b += bs >> 5;
    }
    return 0;
}

static void check_splat_mv(const Dav2dRefmvsDSPContext *const c) {
    refmvs_block s_dst[64 * 128], s_src;
    refmvs_block *const c_s_dst = s_dst, *const a_s_dst = &s_dst[64];
    refmvs_temporal_block c_t_dst[32], a_t_dst[32];

    declare_func(void, refmvs_block *s_dst, refmvs_block *s_src,
                 refmvs_temporal_block *t_dst, ptrdiff_t off_x8,
                 ptrdiff_t t_stride, int bw4, int bh4,
                 union qmvpair mv, union refpair ref);

    for (int t = 0; t < 2; t++) {
        for (int w = 1; w <= 64; w *= 2) {
            if (check_func(c->splat_mv, "splat_%s_mv_w%d",
                           t ? "spatialtemporal" : "spatial", w * 4))
            {
                const int h_min = w <= 16 ? 1 : w >> 1;
                const int h_max = w < 16 ? 16 : imin(w * 2, 64);
                for (int h = h_min; h <= h_max; h *= 2) {
                    s_src.ref.ref[0] = (rnd() & 7) - 1;
                    s_src.ref.ref[1] = s_src.ref.ref[0] == -1 ? -1 : (rnd() & 7) - 1;
                    for (int n = 0; n < 2; n++) {
                        if (s_src.ref.ref[n] == -1) {
                            s_src.mv[n].n = INVALID_MV;
                        } else {
                            s_src.mv[n].y = gen_mv(17, 3);
                            s_src.mv[n].x = gen_mv(17, 3);
                        }
                    }
                    s_src.mf = rnd() & 0xfd;
                    s_src.bs = bs_from_bwh4(w, h);
                    s_src.bx4 = rnd() % (0x4000 - w);
                    s_src.by4 = rnd() % (0x4000 - h);

                    union qmvpair t_mv;
                    t_mv.mv[0] = quantize_mv(s_src.mv[0]);
                    t_mv.mv[1] = quantize_mv(s_src.mv[1]);
                    union refpair t_ref;
                    if (t_mv.mv[0].n == INVALID_TRAJ) {
                        if (t_mv.mv[1].n == INVALID_TRAJ) {
                            t_ref.pair = -1;
                        } else {
                            t_mv.mv[0] = t_mv.mv[1];
                            t_ref.pair = s_src.ref.ref[1] * 0x101;
                        }
                    } else if (t_mv.mv[1].n == INVALID_TRAJ) {
                        t_mv.mv[1] = t_mv.mv[0];
                        t_ref.pair = s_src.ref.ref[0] * 0x101;
                    } else {
                        t_ref.pair = s_src.ref.pair;
                    }
                    const ptrdiff_t t_off = w >= 16 ? (w >> 1) & 31 : 1;

                    memset(s_dst, -1, sizeof(*s_dst) * 64 * 128);
                    memset(c_t_dst, -1, sizeof(*c_t_dst) * 32);
                    memset(a_t_dst, -1, sizeof(*a_t_dst) * 32);
                    call_ref(c_s_dst, &s_src, t ? c_t_dst : NULL, t_off, 32,
                             w, h, t_mv, t_ref);
                    call_new(a_s_dst, &s_src, t ? a_t_dst : NULL, t_off, 32,
                             w, h, t_mv, t_ref);

                    if (!check_spatial_mv(c_s_dst, 128, a_s_dst, 128, w, h, 0) && t) {
                        check_temporal_mv(c_t_dst, 32, a_t_dst, 32, w, h);
                    }

                    if (w == h) {
                        bench_new(a_s_dst, &s_src, t ? a_t_dst : NULL, 0, 32,
                                  w, h, t_mv, t_ref);
                    }
                }
            }
        }
    }
    report("splat_mv");
}

static void check_splat_warpmv(const Dav2dRefmvsDSPContext *const c) {
    refmvs_block s_dst[64 * 128], s_src;
    refmvs_block *const c_s_dst = s_dst, *const a_s_dst = &s_dst[64];
    refmvs_temporal_block c_t_dst[32], a_t_dst[32];

    declare_func(void, refmvs_block *s_dst, refmvs_block *s_src,
                 refmvs_temporal_block *t_dst, ptrdiff_t off_x8,
                 ptrdiff_t t_stride, int bw4, int bh4,
                 union refpair ref, const int32_t *matrix);

    for (int g = 0; g < 3; g++)
        for (int t = 0; t < 2; t++) {
            for (int w = 2; w <= 64; w *= 2) {
                if (check_func(c->splat_warpmv, "splat_%s_warp%smv_w%d",
                               t ? "spatialtemporal" : "spatial",
                               (const char *[3]){"","global","fullpel"}[g], w * 4))
                {
                    const int h_min = w <= 16 ? 2 : w >> 1;
                    const int h_max = w < 16 ? 16 : imin(w * 2, 64);
                    for (int h = h_min; h <= h_max; h *= 2) {
                        const int wide = rnd() & 1;
                        s_src.ref.ref[0] = rnd() % 7;
                        union refpair t_ref;
                        t_ref.pair = 0x101 * s_src.ref.ref[0];
                        s_src.ref.ref[1] = -1;
                        // increase chance that quantized temporal MV is invalid
                        s_src.mv[0].y = wide ? gen_mv(8, 12) : gen_mv(17, 3);
                        s_src.mv[0].x = gen_mv(17, 3);
                        s_src.mv[1].n = INVALID_MV;
                        if (!g) {
                            COPY2MV(s_src.lmv, s_src.mv);
                        }
                        s_src.mf = (rnd() & 0xfc) | ((g != 1) << 1) | (g == 1);
                        s_src.bs = bs_from_bwh4(w, h);
                        s_src.bx4 = rnd() % ((0x4000 >> (!wide * 7)) - w);
                        s_src.by4 = rnd() % ((0x4000 >> (!wide * 7)) - h);
                        int32_t gmv_mat[6], *const mat = g == 1 ? gmv_mat : s_src.m;
                        mat[0] = s_src.mv[0].x * (1 << 13);
                        mat[1] = s_src.mv[0].y * (1 << 13);
                        const int range = 0x3ff >> (!wide * 4);
                        const int bias = 0x1ff >> (!wide * 4);
                        mat[2] = (((rnd() % range) - bias) * (1 << 6)) + 0x10000;
                        mat[3] =  ((rnd() % range) - bias) * (1 << 6);
                        mat[4] =  ((rnd() % range) - bias) * (1 << 6);
                        mat[5] = (((rnd() % range) - bias) * (1 << 6)) + 0x10000;

                        const ptrdiff_t t_off = w >= 16 ? (w >> 1) & 31 : 1;

                        memset(s_dst, -1, sizeof(*s_dst) * 64 * 128);
                        memset(c_t_dst, -1, sizeof(*c_t_dst) * 32);
                        memset(a_t_dst, -1, sizeof(*a_t_dst) * 32);
                        call_ref(c_s_dst, &s_src, t ? c_t_dst : NULL, t_off, 32,
                                 w, h, t_ref, g <= 1 ? mat : NULL);
                        call_new(a_s_dst, &s_src, t ? a_t_dst : NULL, t_off, 32,
                                 w, h, t_ref, g <= 1 ? mat : NULL);

                        if (!check_spatial_mv(c_s_dst, 128, a_s_dst, 128, w, h,
                                              g != 1) && t)
                        {
                            check_temporal_mv(c_t_dst, 32, a_t_dst, 32, w, h);
                        }

                        if (w == h) {
                            bench_new(a_s_dst, &s_src, t ? a_t_dst : NULL, 0, 32,
                                      w, h, t_ref, g <= 1 ? mat : NULL);
                        }
                    }
                }
            }
        }
    report("splat_warpmv");
}

static void check_splat_comp_warpmv(const Dav2dRefmvsDSPContext *const c) {
    refmvs_block s_dst[64 * 128], s_src;
    refmvs_block *const c_s_dst = s_dst, *const a_s_dst = &s_dst[64];
    refmvs_temporal_block c_t_dst[32], a_t_dst[32];

    declare_func(void, refmvs_block *s_dst, refmvs_block *s_src,
                 refmvs_temporal_block *t_dst, ptrdiff_t off_x8,
                 ptrdiff_t t_stride, int bw4, int bh4, union refpair ref,
                 const int32_t *matrix1, const int32_t *matrix2,
                 intptr_t t_swap, const uint8_t *wedge, intptr_t w_mask);

    for (int g = 0; g < 2; g++)
        for (int t = 0; t < 2; t++) {
            for (int w = 2; w <= 64; w *= 2) {
                if (check_func(c->splat_comp_warpmv, "splat_%s_comp_warp%smv_w%d",
                               t ? "spatialtemporal" : "spatial",
                               g ? "global" : "", w * 4))
                {
                    const int h_min = w <= 16 ? 2 : w >> 1;
                    const int h_max = w < 16 ? 16 : imin(w * 2, 64);
                    for (int h = h_min; h <= h_max; h *= 2) {
                        const int t_swap = rnd() & 1;
                        const int wide = rnd() & 1;

                        union refpair t_ref;
                        s_src.ref.ref[0] = t_ref.ref[t_swap] = rnd() % 7;
                        s_src.ref.ref[1] = t_ref.ref[!t_swap] = rnd() % 7;
                        for (int n = 0; n < 2; n++) {
                            // increase chance that quantized temporal MV is invalid
                            s_src.mv[n].y = wide ? gen_mv(8, 12) : gen_mv(17, 3);
                            s_src.mv[n].x = gen_mv(17, 3);
                        }
                        if (!g) {
                            COPY2MV(s_src.lmv, s_src.mv);
                        }
                        s_src.mf = (rnd() & 0xfc) | (!g << 1) | g;
                        s_src.bs = bs_from_bwh4(w, h);
                        s_src.bx4 = rnd() % ((0x4000 >> (!wide * 7)) - w);
                        s_src.by4 = rnd() % ((0x4000 >> (!wide * 7)) - h);
                        const int widx = rnd() % 68;
                        const uint8_t *const mask = w <= 16 && h <= 16 && rnd() & 1 ?
                            WEDGE_TMVP(s_src.bs, w, h, widx) : NULL;
                        const int w_swap = mask && rnd() & 1;

                        int32_t gmv_mat[2][6], *const mat[2] = { g ? gmv_mat[0] : s_src.m, gmv_mat[g] };
                        const int range = 0x3ff >> (!wide * 4);
                        const int bias = 0x1ff >> (!wide * 4);
                        for (int n = 0; n < 2; n++) {
                            mat[n][0] = s_src.mv[n].x * (1 << 13);
                            mat[n][1] = s_src.mv[n].y * (1 << 13);
                            mat[n][2] = (((rnd() % range) - bias) * (1 << 6)) + 0x10000;
                            mat[n][3] =  ((rnd() % range) - bias) * (1 << 6);
                            mat[n][4] =  ((rnd() % range) - bias) * (1 << 6);
                            mat[n][5] = (((rnd() % range) - bias) * (1 << 6)) + 0x10000;
                        }

                        const ptrdiff_t t_off = w >= 16 ? (w >> 1) & 31 : 1;

                        memset(s_dst, -1, sizeof(*s_dst) * 64 * 128);
                        memset(c_t_dst, -1, sizeof(*c_t_dst) * 32);
                        memset(a_t_dst, -1, sizeof(*a_t_dst) * 32);
                        call_ref(c_s_dst, &s_src, t ? c_t_dst : NULL, t_off, 32,
                                 w, h, t_ref, mat[0], mat[1], t_swap, mask, w_swap);
                        call_new(a_s_dst, &s_src, t ? a_t_dst : NULL, t_off, 32,
                                 w, h, t_ref, mat[0], mat[1], t_swap, mask, w_swap);

                        if (!check_spatial_mv(c_s_dst, 128, a_s_dst, 128, w, h, !g) && t) {
                            check_temporal_mv(c_t_dst, 32, a_t_dst, 32, w, h);
                        }

                        if (w == h) {
                            bench_new(a_s_dst, &s_src, t ? a_t_dst : NULL, 0, 32,
                                      w, h, t_ref, mat[0], mat[1], t_swap,
                                      mask, w_swap);
                        }
                    }
                }
            }
        }
    report("splat_comp_warpmv");
}

static void check_splat_comp_wedgemv(const Dav2dRefmvsDSPContext *const c) {
    refmvs_block s_dst[64 * 128], s_src;
    refmvs_block *const c_s_dst = s_dst, *const a_s_dst = &s_dst[64];
    refmvs_temporal_block c_t_dst[32], a_t_dst[32];

    declare_func(void, refmvs_block *s_dst, refmvs_block *s_src,
                 refmvs_temporal_block *t_dst, ptrdiff_t off_x8,
                 ptrdiff_t t_stride, int bw4, int bh4,
                 union qmvpair mv, union refpair ref,
                 const uint8_t *wedge, intptr_t w_mask);

    for (int t = 0; t < 2; t++) {
        for (int w = 2; w <= 16; w *= 2) {
            if (check_func(c->splat_comp_wedgemv, "splat_%s_comp_wedgemv_w%d",
                           t ? "spatialtemporal" : "spatial", w * 4))
            {
                for (int h = 2; h <= 16; h *= 2) {
                    s_src.ref.ref[0] = rnd() % 7;
                    s_src.ref.ref[1] = rnd() % 7;
                    for (int n = 0; n < 2; n++) {
                        // increase chance that quantized temporal MV is invalid
                        s_src.mv[n].y = rnd() & 1 ? gen_mv(8, 12) : gen_mv(17, 3);
                        s_src.mv[n].x = gen_mv(17, 3);
                    }
                    s_src.mf = rnd() & 0xfd;
                    s_src.bs = bs_from_bwh4(w, h);
                    s_src.bx4 = rnd() % (0x4000 - w);
                    s_src.by4 = rnd() % (0x4000 - h);
                    const int widx = rnd() % 68;
                    const uint8_t *const mask = WEDGE_TMVP(s_src.bs, w, h, widx);
                    const int w_swap = rnd() & 1;

                    union refpair t_ref;
                    t_ref.pair = s_src.ref.pair;
                    union qmvpair t_mv;
                    t_mv.mv[0] = quantize_mv(s_src.mv[0]);
                    t_mv.mv[1] = quantize_mv(s_src.mv[1]);
                    const ptrdiff_t t_off = w >= 16 ? (w >> 1) & 31 : 1;

                    memset(s_dst, -1, sizeof(*s_dst) * 64 * 128);
                    memset(c_t_dst, -1, sizeof(*c_t_dst) * 32);
                    memset(a_t_dst, -1, sizeof(*a_t_dst) * 32);
                    call_ref(c_s_dst, &s_src, t ? c_t_dst : NULL, t_off, 32,
                             w, h, t_mv, t_ref, mask, w_swap);
                    call_new(a_s_dst, &s_src, t ? a_t_dst : NULL, t_off, 32,
                             w, h, t_mv, t_ref, mask, w_swap);

                    if (!check_spatial_mv(c_s_dst, 128, a_s_dst, 128, w, h, 0) && t) {
                        check_temporal_mv(c_t_dst, 32, a_t_dst, 32, w, h);
                    }

                    if (w == h) {
                        bench_new(a_s_dst, &s_src, t ? a_t_dst : NULL, 0, 32,
                                  w, h, t_mv, t_ref, mask, w_swap);
                    }
                }
            }
        }
    }
    report("splat_comp_wedgemv");
}

static void dump_tip_proj(const char *const tag,
                          const refmvs_sngl_mv_block *const a,
                          const ptrdiff_t sub_pos, const int check_all_refs)
{
    if (a->mv[sub_pos].n != INVALID_TMV) {
        fprintf(stderr, "%s: mv=y:%d,x:%d,ref:%d\n", tag,
                a->mv[sub_pos].y, a->mv[sub_pos].x, a->refdist[sub_pos]);
    } else if (check_all_refs) {
        fprintf(stderr, "%s: mv=y:0x%x[invalid],ref:%d\n", tag,
                a->mv[sub_pos].n, a->refdist[sub_pos]);
    } else {
        fprintf(stderr, "%s: mv=y:0x%x[invalid]\n", tag, a->mv[sub_pos].n);
    }
}

static int check_tip_proj(const refmvs_sngl_mv_block *const a, const ptrdiff_t as,
                          const refmvs_sngl_mv_block *const b, const ptrdiff_t bs,
                          const int col_start8, const int col_end8,
                          const int h8, const int sample_step,
                          const int check_all_refs)
{
    for (int y = 0; y < h8; y += sample_step) {
        for (int x = col_start8; x < col_end8; x += sample_step) {
            const ptrdiff_t a_pos = (y * as + x) >> 5;
            const ptrdiff_t b_pos = (y * bs + x) >> 5;
            const ptrdiff_t sub_pos = x & 31;
            if (a[a_pos].mv[sub_pos].n != b[b_pos].mv[sub_pos].n ||
                ((a[a_pos].mv[sub_pos].n != INVALID_TMV || check_all_refs) &&
                 a[a_pos].refdist[sub_pos] != b[b_pos].refdist[sub_pos]))
            {
                if (fail()) {
                    fprintf(stderr, "tip_proj y8=%d,x8=%d\n", y, x);
                    dump_tip_proj("c", &a[a_pos], sub_pos, check_all_refs);
                    dump_tip_proj("s", &b[b_pos], sub_pos, check_all_refs);
                }
                return 1;
            }
        }
    }

    return 0;
}

static void check_tip_projection_fn(const Dav2dRefmvsDSPContext *const c) {
    refmvs_sngl_mv_block c_dst[256], a_dst[256];

    declare_func(void, refmvs_sngl_mv_block *rp_proj, ptrdiff_t stride,
                 int col_start8, int col_end8, int h8,
                 int tmvp_sample_step, int tip_delta);

    for (int sample_step = 1; sample_step <= 2; sample_step++)
        if (check_func(c->tip_projection, "tip_projection_ss%d", sample_step)) {
            const int sbsz = sample_step == 1 ? rnd() % 3 : 1 + (rnd() & 1);
            const int sbsz8 = 8 << sbsz;
            const int tip_delta = 1 + (rnd() % 31);
            const ptrdiff_t stride = 256;

            const int have_right = rnd() & 1;
            const int col_start8 = (rnd() & 255) & ~(sbsz8 - 1);
            const int w8 = have_right ?
                (sbsz8 + (rnd() % (257 - sbsz8 - col_start8))) & ~(sbsz8 - 1) :
                1 + (rnd() % (256 - col_start8));
            assert(w8 > 0);
            const int col_end8 = col_start8 + w8;
            assert(col_start8 >= 0 && col_end8 <= 256 && col_start8 < col_end8);
            const int h8 = 1 + (rnd() & (sbsz8 - 1));

            for (int y = 0; y < 32; y += sample_step) {
                // initialize full rows for bench
                for (int x = 0; x < 256; x += sample_step) {
                    const ptrdiff_t pos = (y * stride + x) >> 5;
                    const ptrdiff_t sub_pos = x & 31;
                    if (rnd() & 1) {
                        a_dst[pos].mv[sub_pos].n = INVALID_TMV;
                    } else {
                        a_dst[pos].mv[sub_pos].y = gen_mv(11, 3);
                        a_dst[pos].mv[sub_pos].x = gen_mv(11, 3);
                        a_dst[pos].refdist[sub_pos] = 1 + (rnd() % 31);
                    }
                }
            }
            memcpy(c_dst, a_dst, sizeof(*a_dst) * stride);

            call_ref(c_dst, stride, col_start8, col_end8, h8,
                     sample_step, tip_delta);
            call_new(a_dst, stride, col_start8, col_end8, h8,
                     sample_step, tip_delta);
            // check one block before/after each, not just the parts
            // written to by the code, to ensure the area around it
            // was left unclobbered
            check_tip_proj(c_dst, stride, a_dst, stride,
                           imax(0, col_start8 - sample_step), have_right ?
                           imin(col_end8 + sample_step, 256) : col_end8,
                           h8, sample_step, 1);
            bench_new(alternate(c_dst, a_dst), stride,
                      0, 256, 32, sample_step, tip_delta);
        }

    report("tip_projection");
}

static void check_tip_fn(const tip_fn fn, const char *const name) {
    refmvs_sngl_mv_block c_dst[256], a_dst[256];

    declare_func(void, refmvs_sngl_mv_block *rp_proj, ptrdiff_t stride,
                 int col_start8, int col_end8, int h8, int tmvp_sample_step);

    for (int sample_step = 1; sample_step <= 2; sample_step++)
        if (check_func(fn, "%s_ss%d", name, sample_step)) {
            const int sbsz = sample_step == 1 ? rnd() % 3 : 1 + (rnd() & 1);
            const int sbsz8 = 8 << sbsz;
            const int tip_delta = 1 + (rnd() % 31);
            const ptrdiff_t stride = 256;

            const int have_right = rnd() & 1;
            const int col_start8 = (rnd() & 255) & ~(sbsz8 - 1);
            const int w8 = have_right ?
                (sbsz8 + (rnd() % (257 - sbsz8 - col_start8))) & ~(sbsz8 - 1) :
                1 + (rnd() % (256 - col_start8));
            assert(w8 > 0);
            const int col_end8 = col_start8 + w8;
            assert(col_start8 >= 0 && col_end8 <= 256 && col_start8 < col_end8);
            const int h8 = 1 + (rnd() & (sbsz8 - 1));

            for (int y = 0; y < 32; y += sample_step) {
                // initialize full rows for bench
                for (int x = 0; x < 256; x += sample_step) {
                    const ptrdiff_t pos = (y * stride + x) >> 5;
                    const ptrdiff_t sub_pos = x & 31;
                    a_dst[pos].refdist[sub_pos] = tip_delta;
                    if (rnd() & 1) {
                        a_dst[pos].mv[sub_pos].n = INVALID_TMV;
                    } else {
                        a_dst[pos].mv[sub_pos].y = gen_mv(11, 3);
                        a_dst[pos].mv[sub_pos].x = gen_mv(11, 3);
                    }
                }
            }
            memcpy(c_dst, a_dst, sizeof(*a_dst) * stride);

            call_ref(c_dst, stride, col_start8, col_end8, h8, sample_step);
            call_new(a_dst, stride, col_start8, col_end8, h8, sample_step);
            // check one block before/after each, not just the parts
            // written to by the code, to ensure the area around it
            // was left unclobbered
            check_tip_proj(c_dst, stride, a_dst, stride,
                           imax(0, col_start8 - sample_step), have_right ?
                           imin(col_end8 + sample_step, 256) : col_end8,
                           h8, sample_step, 1);
            bench_new(alternate(c_dst, a_dst), stride, 0, 256, 32, sample_step);
        }

    report("%s", name);
}

static void check_fill_gap_proj_fn(const Dav2dRefmvsDSPContext *const c) {
    refmvs_sngl_mv_block c_dst[256], a_dst[256];

    declare_func(void, refmvs_sngl_mv_block *rp_proj, ptrdiff_t stride,
                 int col_start8, int col_end8, int h8);

    if (check_func(c->fill_gap_proj, "fill_gap_proj")) {
        const int sbsz = 1 + (rnd() & 1);
        const int sbsz8 = 8 << sbsz;
        const int sample_step = 2;
        const ptrdiff_t stride = 256;

        const int have_right = rnd() & 1;
        const int col_start8 = (rnd() & 255) & ~(sbsz8 - 1);
        const int w8 = have_right ?
            (sbsz8 + (rnd() % (257 - sbsz8 - col_start8))) & ~(sbsz8 - 1) :
            1 + (rnd() % (256 - col_start8));
        assert(w8 > 0);
        const int col_end8 = col_start8 + w8;
        assert(col_start8 >= 0 && col_end8 <= 256 && col_start8 < col_end8);
        const int h8 = 1 + (rnd() & (sbsz8 - 1));

        for (int y = 0; y < 32; y += sample_step) {
            // initialize full rows for bench
            for (int x = 0; x < 256; x += sample_step) {
                const ptrdiff_t pos = (y * stride + x) >> 5;
                const ptrdiff_t sub_pos = x & 31;
                if (rnd() & 1) {
                    a_dst[pos].mv[sub_pos].n = INVALID_TMV;
                } else {
                    a_dst[pos].mv[sub_pos].y = gen_mv(11, 3);
                    a_dst[pos].mv[sub_pos].x = gen_mv(11, 3);
                    a_dst[pos].refdist[sub_pos] = 1 + (rnd() % 31);
                }
            }
        }
        memcpy(c_dst, a_dst, sizeof(*a_dst) * stride);

        call_ref(c_dst, stride, col_start8, col_end8, h8);
        call_new(a_dst, stride, col_start8, col_end8, h8);
        // check one block before/after each, not just the parts
        // written to by the code, to ensure the area around it
        // was left unclobbered
        check_tip_proj(c_dst, stride, a_dst, stride,
                       imax(0, col_start8 - sample_step), have_right ?
                       imin(col_end8 + sample_step, 256) : col_end8,
                       h8, 1, 0);
        bench_new(alternate(c_dst, a_dst), stride, 0, 256, 32);
    }

    report("fill_gap_proj");
}

static void dump_tip_traj(const char *const tag, const union tmv *const a) {
    if (a->n == INVALID_TMV) {
        fprintf(stderr, "%s: mv=y:0x%x[invalid]\n", tag, a->n);
    } else {
        fprintf(stderr, "%s: mv=y:%d,x:%d\n", tag, a->y, a->x);
    }
}

static int check_tip_traj(const union tmv *const a, const ptrdiff_t as,
                          const union tmv *const b, const ptrdiff_t bs,
                          const int col_start8, const int col_end8,
                          const int h8, const int sample_step)
{
    for (int y = 0; y < h8; y += sample_step) {
        for (int x = col_start8; x < col_end8; x += sample_step) {
            const ptrdiff_t a_pos = y * as + x;
            const ptrdiff_t b_pos = y * bs + x;
            if (a[a_pos].n != b[b_pos].n) {
                if (fail()) {
                    fprintf(stderr, "tip_traj y8=%d,x8=%d\n", y, x);
                    dump_tip_traj("c", &a[a_pos]);
                    dump_tip_traj("s", &b[b_pos]);
                }
                return 1;
            }
        }
    }

    return 0;
}

static void check_fill_gap_traj_fn(const Dav2dRefmvsDSPContext *const c) {
    ALIGN_STK_64(union tmv, c_dst, 32 * 256,);
    ALIGN_STK_64(union tmv, a_dst, 32 * 256,);

    declare_func(void, union tmv *rp_traj, ptrdiff_t stride,
                 int col_start8, int col_end8, int h8);

    if (check_func(c->fill_gap_traj, "fill_gap_traj")) {
        const int sbsz = 1 + (rnd() & 1);
        const int sbsz8 = 8 << sbsz;
        const int sample_step = 2;
        const ptrdiff_t stride = 256;

        const int have_right = rnd() & 1;
        const int col_start8 = (rnd() & 255) & ~(sbsz8 - 1);
        const int w8 = have_right ?
            (sbsz8 + (rnd() % (257 - sbsz8 - col_start8))) & ~(sbsz8 - 1) :
            1 + (rnd() % (256 - col_start8));
        assert(w8 > 0);
        const int col_end8 = col_start8 + w8;
        assert(col_start8 >= 0 && col_end8 <= 256 && col_start8 < col_end8);
        const int h8 = 1 + (rnd() & (sbsz8 - 1));

        for (int y = 0; y < 32; y += sample_step) {
            // initialize full rows for bench
            for (int x = 0; x < 256; x += sample_step) {
                const ptrdiff_t pos = y * stride + x;
                if (rnd() & 1) {
                    a_dst[pos].n = INVALID_TMV;
                } else {
                    a_dst[pos].y = gen_mv(11, 3);
                    a_dst[pos].x = gen_mv(11, 3);
                }
            }
        }
        memcpy(c_dst, a_dst, sizeof(*a_dst) * 32 * stride);

        call_ref(c_dst, stride, col_start8, col_end8, h8);
        call_new(a_dst, stride, col_start8, col_end8, h8);
        // check one block before/after each, not just the parts
        // written to by the code, to ensure the area around it
        // was left unclobbered
        check_tip_traj(c_dst, stride, a_dst, stride,
                       imax(0, col_start8 - sample_step), have_right ?
                       imin(col_end8 + sample_step, 256) : col_end8, h8, 1);
        bench_new(alternate(c_dst, a_dst), stride, 0, 256, 32);
    }

    report("fill_gap_traj");
}

static void dump_tip_traj_map(const char *const tag,
                              const refmvs_traj_map *const a)
{
    if (a->n == INVALID_TRAJ) {
        fprintf(stderr, "%s: map=n:%d[invalid]\n", tag, a->n);
    } else {
        fprintf(stderr, "%s: map=y:%d,x:%d\n", tag, a->y, a->x);
    }
}

static int check_tip_traj_map(const refmvs_traj_map *const a, const ptrdiff_t as,
                              const refmvs_traj_map *const b, const ptrdiff_t bs,
                              const int col_start8, const int col_end8,
                              const int h8, const int sample_step)
{
    for (int y = 0; y < h8; y += sample_step) {
        for (int x = col_start8; x < col_end8; x += sample_step) {
            const ptrdiff_t a_pos = y * as + x;
            const ptrdiff_t b_pos = y * bs + x;
            if (a[a_pos].n != b[b_pos].n) {
                if (fail()) {
                    fprintf(stderr, "tip_traj_map y8=%d,x8=%d\n", y, x);
                    dump_tip_traj_map("c", &a[a_pos]);
                    dump_tip_traj_map("s", &b[b_pos]);
                }
                return 1;
            }
        }
    }

    return 0;
}

static const uint16_t div_mult[32] = {
       0, 16384, 8192, 5461, 4096, 3276, 2730, 2340,
    2048,  1820, 1638, 1489, 1365, 1260, 1170, 1092,
    1024,   963,  910,  862,  819,  780,  744,  712,
     682,   655,  630,  606,  585,  564,  546,  528
};

// Generate the POCs of the current frame, its references and their references
// like in a hierarchical random access GOP of 16 frames. After decoding each
// frame, it replaces the frame in the 7 reference slots that is furthest away
// from the next frame to be decoded (unless it is itself furthest away).
static void gen_gop_pocs(int *const cur_poc, int ref_poc[7],
                         int ref_ref_poc[7][7], const unsigned mask)
{
    static const uint8_t gop_order[16] = {
        16, 8, 4, 2, 1, 3, 6, 5, 7, 12, 10, 9, 11, 14, 13, 15
    };
    int dpb_poc[7], dpb_refs[7][7], n_dpb = 1;
    const int base = rnd() & mask;
    const int cur = 16 + rnd() % 32; // decoding order index
    dpb_poc[0] = 0; // key frame
    for (int n = 0; n < 7; n++)
        dpb_refs[0][n] = 0;
    for (int i = 0;; i++) {
        const int poc = 16 * (i >> 4) + gop_order[i & 15];
        int refs[7];
        for (int n = 0; n < 7; n++)
            refs[n] = dpb_poc[n % n_dpb];
        if (i == cur) {
            *cur_poc = (base + poc) & mask;
            for (int n = 0; n < 7; n++) {
                ref_poc[n] = (base + refs[n]) & mask;
                const int slot = n % n_dpb;
                for (int m = 0; m < 7; m++)
                    ref_ref_poc[n][m] = (base + dpb_refs[slot][m]) & mask;
            }
            return;
        }
        int slot = n_dpb;
        if (n_dpb == 7) {
            const int next = 16 * ((i + 1) >> 4) + gop_order[(i + 1) & 15];
            slot = 0;
            for (int n = 1; n < 7; n++)
                if (abs(dpb_poc[n] - next) > abs(dpb_poc[slot] - next))
                    slot = n;
            if (abs(poc - next) > abs(dpb_poc[slot] - next))
                continue;
        } else {
            n_dpb++;
        }
        dpb_poc[slot] = poc;
        memcpy(dpb_refs[slot], refs, sizeof(refs));
    }
}

// Fill 32 rows of a reference frame's temporal mvs with a motion field that
// resembles a real one: a global motion with a few differently moving regions,
// coding blocks of up to 8x4 8px blocks with identical mvs/refs, mvs that
// scale with the POC distance to the referenced frame (diff2), mostly using
// the nearest reference in each direction (and sometimes one from the other
// direction), and some (or sometimes many) intra and single-reference blocks.
static void gen_tmv_field(refmvs_temporal_block *const r, const ptrdiff_t stride,
                          const int y_start, const int *const diff2)
{
    int reg[4][4], vel[4][2]; // x0, x1, y0, y1; y, x (1/8 pel per POC unit)
    const int n_reg = 1 + rnd() % 4;
    vel[0][0] = gen_mv(4, 3);
    vel[0][1] = gen_mv(5, 3);
    for (int i = 1; i < n_reg; i++) {
        reg[i][0] = rnd() % stride;
        reg[i][1] = reg[i][0] + 1 + rnd() % (stride - reg[i][0]);
        reg[i][2] = rnd() % 32;
        reg[i][3] = reg[i][2] + 1 + rnd() % (32 - reg[i][2]);
        vel[i][0] = vel[0][0] + gen_mv(3, 2);
        vel[i][1] = vel[0][1] + gen_mv(3, 2);
    }
    const int p_intra = rnd() & 3 ? rnd() % 6 : 20 + rnd() % 41;
    const int p_single = rnd() % 21, p_other_dir = rnd() % 21;

    // references per direction (0: past, 1: future), nearest first
    int cand[2][7], n_cand[2] = { 0, 0 };
    for (int m = 0; m < 7; m++) {
        const int d = diff2[m];
        if (!d || abs(d) > 31) continue;
        const int dir = d < 0;
        int i = n_cand[dir]++;
        for (; i > 0 && abs(diff2[cand[dir][i - 1]]) > abs(d); i--)
            cand[dir][i] = cand[dir][i - 1];
        cand[dir][i] = m;
    }

    for (int by = 0; by < 32;) {
        const int bh = imin(1 + rnd() % 4, 32 - by);
        for (int bx = 0; bx < stride;) {
            const int bw = imin(1 + rnd() % 8, (int) stride - bx);
            int vy = vel[0][0], vx = vel[0][1];
            for (int i = n_reg - 1; i > 0; i--)
                if (bx >= reg[i][0] && bx < reg[i][1] &&
                    by >= reg[i][2] && by < reg[i][3])
                {
                    vy = vel[i][0];
                    vx = vel[i][1];
                    break;
                }
            const int type = rnd() % 100;
            const int skip = type < p_intra ? 2 :
                             type < p_intra + p_single ? rnd() & 1 : -1;
            union qmv qmv[2];
            int8_t ref[2];
            for (int dir = 0; dir < 2; dir++) {
                qmv[dir].n = INVALID_TRAJ;
                ref[dir] = -1;
                const int cd = rnd() % 100 < p_other_dir ? !dir : dir;
                if (skip == 2 || skip == dir || !n_cand[cd]) continue;
                const int sel = rnd() % 100;
                const int c = sel < 60 || n_cand[cd] == 1 ? 0 :
                              sel < 85 || n_cand[cd] == 2 ? 1 :
                              rnd() % n_cand[cd];
                const int m = cand[cd][c];
                union mv mv;
                mv.y = -vy * diff2[m] + (rnd() & 1 ? 0 : (rnd() % 7) - 3);
                mv.x = -vx * diff2[m] + (rnd() & 1 ? 0 : (rnd() % 7) - 3);
                qmv[dir] = quantize_mv(mv);
                if (qmv[dir].n != INVALID_TRAJ) ref[dir] = m;
            }
            for (int y = y_start + by; y < y_start + by + bh; y++)
                for (int x = bx; x < bx + bw; x++) {
                    const ptrdiff_t pos = y * stride + x;
                    for (int dir = 0; dir < 2; dir++) {
                        r[pos >> 5].mv[pos & 31].mv[dir] = qmv[dir];
                        r[pos >> 5].ref[pos & 31].ref[dir] = ref[dir];
                    }
                }
            bx += bw;
        }
        by += bh;
    }
}

static void check_load_tmvs_refs_fn(const Dav2dRefmvsDSPContext *const c) {
    ALIGN_STK_64(union tmv, c_dst_traj_mem, 7, [32 * 256]);
    ALIGN_STK_64(union tmv, a_dst_traj_mem, 7, [32 * 256]);
    ALIGN_STK_64(refmvs_traj_map, c_dst_map_mem, 3, [7][32 * 256]);
    ALIGN_STK_64(refmvs_traj_map, a_dst_map_mem, 3, [7][32 * 256]);
    ALIGN_STK_64(refmvs_temporal_block, rp_ref_mem, 4, [256 * (256 >> 5)]);
    refmvs_sngl_mv_block c_dst_proj[256], a_dst_proj[256];
    refmvs_traj_map *c_dst_map[3][7], *a_dst_map[3][7];
    union tmv *c_dst_traj[7], *a_dst_traj[7];
    refmvs_frame rf;
    Dav2dFrameHeader frm_hdr;

    declare_func(void, const refmvs_frame *rf, refmvs_sngl_mv_block *rp_proj,
                 ptrdiff_t stride, union tmv *rp_traj[7], refmvs_traj_map *rp_map[3][7],
                 int col_start8, int col_end8, int row_start8, int row_end8,
                 int sample_step);

    for (int traj = 0; traj <= 1; traj++)
        for (int mfmv = 0; mfmv < 5; mfmv++)
            for (int sample_step = 1; sample_step <= 2; sample_step++)
                if (check_func(c->load_tmvs_refs,
                               "load_tmvs_refs_traj%d_mfmv%d_ss%d",
                               traj, mfmv, sample_step))
                {
                    const int sbsz = sample_step == 1 ? rnd() % 3 : 1 + (rnd() & 1);
                    const int sbsz8 = 8 << sbsz;
                    frm_hdr.tmvp_sample_step = sample_step;
                    const int mfmv_sbsz = sbsz && sample_step > 1;
                    const int mfmv_sbsz8 = rf.mfmv_sbsz8 = 8 << mfmv_sbsz;
                    const ptrdiff_t stride = rf.rp_stride = 256;

                    // each mfmv needs a unique (ref, dir) pair
                    const int min_refs = imax(1, (mfmv + 1) >> 1);
                    const int n_refs = min_refs + rnd() % (8 - min_refs);
                    frm_hdr.n_ref_frames = rf.n_refs = n_refs;
                    // unused references must not be accessed
                    for (int n = 0; n < 7; n++) {
                        const int used = n < n_refs;
                        c_dst_traj[n] = used ? c_dst_traj_mem[n] : NULL;
                        a_dst_traj[n] = used ? a_dst_traj_mem[n] : NULL;
                        for (int k = 0; k < 3; k++) {
                            c_dst_map[k][n] = used ? c_dst_map_mem[k][n] : NULL;
                            a_dst_map[k][n] = used ? a_dst_map_mem[k][n] : NULL;
                        }
                    }
                    rf.frm_hdr = &frm_hdr;
                    rf.mv_traj = traj;
                    rf.mfmv_edge = mfmv_sbsz8 >> (sample_step == 1);
                    rf.sbsz = sbsz8 << 1;
                    rf.mfmv_k_shift = 3 + mfmv_sbsz;
                    refmvs_temporal_block *rp_ref[7];
                    rf.rp_ref = rp_ref;

                    rf.iw8 = 1 + (rnd() & 0xff);
                    rf.ih8 = 1 + (rnd() & 0xff);

                    const int col_start8 = (rnd() % rf.iw8) & ~(sbsz8 - 1);
                    const int have_right = rf.iw8 - col_start8 > 2 * sbsz8 ?
                                           rnd() & 1 : 0;
                    const int w8 = have_right ?
                        (sbsz8 + (rnd() % (rf.iw8 + 1 - sbsz8 - col_start8))) & ~(sbsz8 - 1) :
                        1 + (rnd() % (rf.iw8 - col_start8));
                    assert(w8 > 0);
                    const int col_end8 = col_start8 + w8;
                    assert(col_start8 >= 0 && col_end8 <= rf.iw8 &&
                           col_start8 < col_end8);
                    const int row_start8 = (rnd() % rf.ih8) & ~(sbsz8 - 1);
                    const int row_start8_align32 = row_start8 & ~31;
                    const int row_end8 = imin(row_start8 + sbsz8, rf.ih8);
                    assert(row_start8 < row_end8 && row_end8 <= rf.ih8);

                    // first with random temporal mvs, then with a more
                    // realistic motion field (which is also used for the
                    // benchmark)
                    for (int field = 0; field < 2; field++) {
                        rf.n_mfmvs = mfmv;
                        const int order_hint_n_bits =
                            field ? 7 + rnd() % 10 : 1 + (rnd() & 15);
                        const unsigned mask = (1 << order_hint_n_bits) - 1;
                        int poc, ref_poc[7], ref_ref_poc[7][7];
                        if (field) {
                            gen_gop_pocs(&poc, ref_poc, ref_ref_poc, mask);
                        } else {
                            poc = rnd() & mask; // current frame
                            for (int n = 0; n < 7; n++) {
                                const int rpoc = (poc - 32 + (rnd() % 65)) & mask;
                                ref_poc[n] = rpoc;
                            }
                            for (int n = 0; n < 7; n++) {
                                memcpy(ref_ref_poc[n], ref_poc, sizeof(**ref_ref_poc) * 7);
                                const int rpoc = (poc - 32 + (rnd() % 65)) & mask;
                                ref_poc[n] = rpoc; // update reference list
                            }
                        }

                        // the realistic field uses one of the 4 nearest
                        // references for each mfmv
                        int cand[7], n_cand = field ? imin(4, n_refs) : n_refs;
                        for (int n = 0; n < n_refs; n++) {
                            const int d =
                                abs(get_poc_diff(order_hint_n_bits, ref_poc[n], poc));
                            int m = n;
                            for (; m > 0; m--) {
                                if (!field || abs(get_poc_diff(order_hint_n_bits,
                                                               ref_poc[cand[m - 1]],
                                                               poc)) <= d)
                                    break;
                                cand[m] = cand[m - 1];
                            }
                            cand[m] = n;
                        }

                        int i = 0;
                        uint8_t done[7][2] = {{ 0 }};
                        if (rf.n_mfmvs && n_refs > 1 && rnd() & 1) {
                            const int r0 = rf.mfmv[0].ref = cand[rnd() % n_cand];
                            int r1;
                            do {
                                r1 = rf.mfmv[0].tgt = rnd() % n_refs;
                            } while (r1 == r0);
                            const int dir = rf.mfmv[0].dir =
                                get_poc_diff(order_hint_n_bits, ref_poc[r0],
                                             ref_poc[r1]) < 0;
                            done[r0][dir] = 1;
                            i = 1;
                        }
                        for (; i < rf.n_mfmvs; i++) {
                            rf.mfmv[i].tgt = -1;
                            int r0, dir;
                            do {
                                r0 = rf.mfmv[i].ref = cand[rnd() % n_cand];
                                dir = rf.mfmv[i].dir = rnd() & 1;
                            } while (done[r0][dir]);
                            done[r0][dir] = 1;
                        }
                        for (int n = 0; n < rf.n_mfmvs; n++) {
                            const int rpoc = ref_poc[rf.mfmv[n].ref];
                            const int diff1 = get_poc_diff(order_hint_n_bits, rpoc, poc);
                            if (abs(diff1) > 31) {
                                rf.mfmv_ref2cur[n] = INVALID_REF2CUR;
                            } else {
                                rf.mfmv_ref2cur[n] = diff1;
                                for (int m = 0; m < 7; m++) {
                                    const int rrpoc = ref_ref_poc[rf.mfmv[n].ref][m];
                                    const int diff2 = get_poc_diff(order_hint_n_bits,
                                                                   rpoc, rrpoc);
                                    rf.mfmv_ref2ref[n][m] = diff2 + 31U < 63U ? diff2 : INVALID_REF2REF;
                                    int l = n_refs;
                                    if (diff2)
                                        for (l = 0; l < n_refs; l++)
                                            if (rrpoc == ref_poc[l])
                                                break;
                                    rf.mfmv_ref2idx[n][m] = l == n_refs ? -1 : l;
                                    const int d1 = rf.mfmv_ref2cur[n];
                                    const int d2 = diff2 + 31U < 63U ? diff2 : 0;
                                    const int dv = div_mult[imin(abs(d2), 31)];
                                    rf.mfmv_ref2sf[n][m][0] = imin(abs(d1), 31) * dv;
                                    if ((d1 < 0) ^ (d2 < 0)) rf.mfmv_ref2sf[n][m][0] *= -1;
                                    const int d3 = d1 - d2;
                                    rf.mfmv_ref2sf[n][m][1] = imin(abs(d3), 31) * dv;
                                    if ((d3 < 0) ^ (d2 > 0)) rf.mfmv_ref2sf[n][m][1] *= -1;
                                }
                            }
                        }

                        for (int n = 0; n < rf.n_mfmvs; n++) {
                            const int ref = rf.mfmv[n].ref;
                            refmvs_temporal_block *r = rp_ref[ref] = rp_ref_mem[n];
                            if (field) {
                                int diff2[7];
                                for (int m = 0; m < 7; m++)
                                    diff2[m] = get_poc_diff(order_hint_n_bits, ref_poc[ref],
                                                            ref_ref_poc[ref][m]);
                                gen_tmv_field(r, stride, row_start8_align32, diff2);
                                continue;
                            }
                            for (int y = row_start8_align32; y < row_start8_align32 + 32;
                                 y += sample_step)
                            {
                                for (int x = 0; x < 256; x += sample_step) {
                                    const ptrdiff_t pos = y * stride + x;
                                    for (int n = 0; n < 2; n++) {
                                        union mv mv;
                                        if (rnd() & 1) {
                                            mv.n = INVALID_MV;
                                        } else {
                                            mv.y = gen_mv(11, 3);
                                            mv.x = gen_mv(11, 3);
                                        }
                                        const union qmv tmv =
                                        r[pos >> 5].mv[pos & 31].mv[n] = quantize_mv(mv);
                                        r[pos >> 5].ref[pos & 31].ref[n] =
                                            tmv.n == INVALID_TRAJ ? -1 : rnd() % 7;
                                    }
                                }
                            }
                        }
                        // write default data (that should be unclobbered)
                        memset(c_dst_proj, 0, sizeof(*c_dst_proj) * 256);
                        memset(a_dst_proj, 0, sizeof(*a_dst_proj) * 256);
                        memset(c_dst_map_mem, 0x80, sizeof(*c_dst_map_mem) * 3); // 0x8080=INVALID_TRAJ
                        memset(a_dst_map_mem, 0x80, sizeof(*a_dst_map_mem) * 3);
                        memset(c_dst_traj_mem, 0, sizeof(*c_dst_traj_mem) * 7);
                        memset(a_dst_traj_mem, 0, sizeof(*a_dst_traj_mem) * 7);

                        call_ref(&rf, c_dst_proj, stride, c_dst_traj, c_dst_map,
                                 col_start8, col_end8, row_start8, row_end8,
                                 sample_step);
                        call_new(&rf, a_dst_proj, stride, a_dst_traj, a_dst_map,
                                 col_start8, col_end8, row_start8, row_end8,
                                 sample_step);

                        // check one block before/after each, not just the parts
                        // written to by the code, to ensure the area around it
                        // was left unclobbered
                        const int h8 = row_end8 - row_start8;
                        const int col_end8_check = have_right ?
                            imin(256, col_end8 + sample_step) : col_end8;
                        int res = check_tip_proj(c_dst_proj, stride, a_dst_proj, stride,
                                                 imax(0, col_start8 - sample_step),
                                                 col_end8_check, h8, sample_step, 0);
                        for (int n = 0; n < n_refs && !res; n++) {
                            res |= check_tip_traj(c_dst_traj[n], stride, a_dst_traj[n], stride,
                                                  imax(0, col_start8 - sample_step),
                                                  col_end8_check, h8, sample_step);
                            const int mask = mfmv_sbsz8 - 1;
                            for (int k = -1; k <= +1 && !res; k++) {
                                const int x_start =
                                    imax(0, col_start8 - k * mfmv_sbsz8 - sample_step);
                                const int x_end =
                                    imin(rf.iw8, ((col_end8 + mask) & ~mask) -
                                                 k * mfmv_sbsz8 +
                                                 have_right * sample_step);
                                res |= check_tip_traj_map(c_dst_map[k + 1][n], stride,
                                                          a_dst_map[k + 1][n], stride,
                                                          x_start, x_end, h8,
                                                          sample_step);
                            }
                        }
                    }
                    // benchmark with all 7 references
                    for (int n = n_refs; n < 7; n++) {
                        c_dst_traj[n] = c_dst_traj_mem[n];
                        a_dst_traj[n] = a_dst_traj_mem[n];
                        for (int k = 0; k < 3; k++) {
                            c_dst_map[k][n] = c_dst_map_mem[k][n];
                            a_dst_map[k][n] = a_dst_map_mem[k][n];
                        }
                    }
                    frm_hdr.n_ref_frames = rf.n_refs = 7;
                    rf.iw8 = rf.ih8 = 256;
                    bench_new(&rf, alternate(c_dst_proj, a_dst_proj), stride,
                              alternate(c_dst_traj, a_dst_traj),
                              alternate(c_dst_map, a_dst_map), 0, 256,
                              row_start8_align32, row_start8_align32 + 32, sample_step);
                }

    report("load_tmvs_refs");
}

static int gen_tmv_comp(void) {
    static const int16_t edge[] = { 0, 15, 16, 31, 32, 2047, 2048, 2049, 2175, 2176 };
    switch (rnd() & 3) {
    case 0: return (rnd() & 1 ? -1 : 1) * edge[rnd() % 10];
    case 1: return gen_mv(12, 3);
    default: return gen_mv(18, 3);
    }
}

static void check_update_temporal(const Dav2dRefmvsDSPContext *const c) {
    refmvs_temporal_block c_dst[8], a_dst[8];
    union mv mv[8][8][2];

    declare_func(void, refmvs_temporal_block *t_dst, ptrdiff_t off_x8,
                 ptrdiff_t t_stride, const union mv (*mv)[8][2], int w8, int h8,
                 int step, union refpair t_ref);

    for (int step = 1; step <= 2; step++)
        for (int w8 = 1; w8 <= 8; w8 <<= 1)
            if (check_func(c->update_temporal, "update_temporal_%dx%d_w%d",
                           step * 8, step * 8, w8 * 8))
            {
                union refpair t_ref;
                for (int h8 = 1; h8 <= 8; h8 <<= 1) {
                    int w = (w8 >> 1) + 1 + rnd() % (w8 - (w8 >> 1));
                    int h = (h8 >> 1) + 1 + rnd() % (h8 - (h8 >> 1));
                    if (w > 1) w = (w + step - 1) & -step;
                    if (h > 1) h = (h + step - 1) & -step;
                    const int w_pow2 = 1 << ulog2(2 * w - 1);
                    const int off_x8 = rnd() % (32 - w_pow2 + 1);
                    for (int y = 0; y < 8; y++)
                        for (int j = 0; j < 8; j++)
                            for (int k = 0; k < 2; k++) {
                                mv[y][j][k].x = gen_tmv_comp();
                                mv[y][j][k].y = gen_tmv_comp();
                            }
                    t_ref.ref[0] = rnd() % 7;
                    t_ref.ref[1] = rnd() & 1 ? t_ref.ref[0] : rnd() % 7;
                    memset(c_dst, 0xa5, sizeof(c_dst));
                    memset(a_dst, 0xa5, sizeof(a_dst));
                    call_ref(c_dst, off_x8, 32, (const union mv (*)[8][2]) mv,
                             w, h, step, t_ref);
                    call_new(a_dst, off_x8, 32, (const union mv (*)[8][2]) mv,
                             w, h, step, t_ref);
                    for (int y = 0; y < h; y++) {
                        memcpy(&c_dst[y].mv[off_x8 + w], &a_dst[y].mv[off_x8 + w],
                               (w_pow2 - w) * sizeof(*c_dst->mv));
                        memcpy(&c_dst[y].ref[off_x8 + w], &a_dst[y].ref[off_x8 + w],
                               (w_pow2 - w) * sizeof(*c_dst->ref));
                    }
                    if (memcmp(c_dst, a_dst, sizeof(c_dst)) && fail())
                        fprintf(stderr, "w8=%d h8=%d off_x8=%d\n", w, h, off_x8);
                }
                bench_new(a_dst, 0, 32, (const union mv (*)[8][2]) mv,
                          w8, w8, step, t_ref);
            }
    report("update_temporal");
}

void checkasm_check_refmvs(void) {
    Dav2dRefmvsDSPContext c;
    dav2d_refmvs_dsp_init(&c);

    dav2d_init_ii_wedge_masks();

    check_splat_mv(&c);
    check_splat_warpmv(&c);
    check_splat_comp_warpmv(&c);
    check_splat_comp_wedgemv(&c);
    check_update_temporal(&c);

    check_tip_projection_fn(&c);
    check_tip_fn(c.tip_fill_holes, "tip_fill_holes");
    check_tip_fn(c.tip_smoothen, "tip_smoothen");
    check_fill_gap_proj_fn(&c);
    check_fill_gap_traj_fn(&c);
    check_load_tmvs_refs_fn(&c);
}
