/*
 * Copyright © 2020-2026, VideoLAN and dav2d authors
 * Copyright © 2020-2026, Two Orioles, LLC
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

#include "config.h"

#include <limits.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>

#include "dav2d/common.h"

#include "common/frame.h"
#include "common/intops.h"

#include "src/env.h"
#include "src/mem.h"
#include "src/refmvs.h"

#define DEBUG_REFMV 0

#if DEBUG_BLOCK_INFO && DEBUG_REFMV
#define RDB_ONLY(...) __VA_ARGS__
#define DB_ARGS(...) __VA_ARGS__,
#define DEBUG_REFMV_printf(...) \
    if (DEBUG_REFMV && BLOCK_TO_DEBUG_S(rf->frm_hdr->frame_offset, by4, bx4)) { \
        printf(__VA_ARGS__); \
    }
#else
#define RDB_ONLY(...)
#define DB_ARGS(...)
#define DEBUG_REFMV_printf(...) do {} while (0)
#endif

static int add_candidate_sngl(DB_ARGS(const refmvs_frame *const rf,
                                      const int by4, const int bx4,
                                      const int y_off, const int x_off,
                                      const char *const tag, const int refidx)
                              refmvs_candidate *const mvstack,
                              int *const cnt, const int max_cnt,
                              const int weight, const mv cand_mv,
                              const int y_off_s, const int x_off_s,
                              int *const iter_cntr, const int max_iter)
{
    const int last = *cnt;
    RDB_ONLY(int did_check = 0);
    if (iter_cntr[0] < max_iter) {
        for (int m = 0; m < last; m++)
            if (mvstack[m].mv[0].n == cand_mv.n) {
                iter_cntr[0] += m + 1;
                mvstack[m].weight += weight;
                DEBUG_REFMV_printf("%s[%d:%d]: increasing[%d] y=%d,x=%d,w+=%d "
                                   "at offset y=%d,x=%d\n",
                                   tag, refidx, iter_cntr[0], m, cand_mv.y,
                                   cand_mv.x, weight, y_off, x_off);
                return 0;
            }
        RDB_ONLY(did_check = 1);
        iter_cntr[0] += last;
    }

    if (last >= max_cnt) return 0;

    mvstack[last].mv[0] = cand_mv;
    mvstack[last].weight = weight;
    mvstack[last].y_off = y_off_s;
    mvstack[last].x_off = x_off_s;
    DEBUG_REFMV_printf("%s[%d:%d]: %s[%d] y=%d,x=%d,w=%d,y_off=%d,x_off=%d at "
                       "offset y=%d,x=%d\n",
                       tag, refidx, iter_cntr[0], did_check ? "adding" : "tailing",
                       *cnt, cand_mv.y, cand_mv.x, weight,
                       y_off_s, x_off_s, y_off, x_off);
    *cnt = last + 1;
    return 1;
}

struct refmvs_sngl_mv_cache {
    mv mv[4];
    uint8_t ref[4];
};

static void add_candidate_c2s(DB_ARGS(const refmvs_frame *const rf,
                                      const int by4, const int bx4,
                                      const int y_off, const int x_off,
                                      const char *const tag, const int refidx)
                              struct refmvs_sngl_mv_cache *const mvstack,
                              int *const cnt, const int max_cnt,
                              const int ref, const mv cand_mv,
                              int *const iter_cntr, const int max_iter)
{
    const int last = *cnt;
    RDB_ONLY(int did_check = 0);
    if (*iter_cntr < max_iter) {
        for (int m = 0; m < last; m++)
            if (mvstack->mv[m].n == cand_mv.n && mvstack->ref[m] == ref) {
                *iter_cntr += m + 1;
                DEBUG_REFMV_printf("%s[%d:%d]: skipping[%d] y=%d,x=%d,r=%d "
                                   "at offset y=%d,x=%d\n",
                                   tag, refidx, *iter_cntr, m, cand_mv.y,
                                   cand_mv.x, ref, y_off, x_off);
                return;
            }
        RDB_ONLY(did_check = 1);
        *iter_cntr += last;
    }

    if (last >= max_cnt) return;

    mvstack->mv[last] = cand_mv;
    mvstack->ref[last] = ref;
    DEBUG_REFMV_printf("%s[%d:%d]: %s[%d] y=%d,x=%d,r=%d at offset y=%d,x=%d\n",
                       tag, refidx, *iter_cntr, did_check ? "adding" : "tailing",
                       *cnt, cand_mv.y, cand_mv.x, ref, y_off, x_off);
    *cnt = last + 1;
}

static int add_candidate_comp(DB_ARGS(const refmvs_frame *const rf,
                                      const int by4, const int bx4,
                                      const int y_off, const int x_off,
                                      const char *const tag)
                              refmvs_candidate *const mvstack,
                              int *const cnt, const int max_cnt,
                              const int weight, const int cwp_idx,
                              const mv cand_mv[2],
                              int *const iter_cntr, const int max_iter)
{
    const int last = *cnt;
    RDB_ONLY(int did_check = 0);
    if (iter_cntr[0] < max_iter) {
        for (int n = 0; n < last; n++)
            if (!CMP2MV(mvstack[n].mv, cand_mv)) {
                iter_cntr[0] += n + 1;
                mvstack[n].weight += weight;
                DEBUG_REFMV_printf("%s-c[%d]: increasing[%d] y=%d,x=%d,"
                                   "y2=%d,x2=%d,w+=%d at offset y=%d,x=%d\n",
                                   tag, iter_cntr[0], n, cand_mv[0].y,
                                   cand_mv[0].x, cand_mv[1].y,
                                   cand_mv[1].x, weight, y_off, x_off);
                return 0;
            }
        RDB_ONLY(did_check = 1);
        iter_cntr[0] += last;
    }

    if (last >= max_cnt) return 0;

    COPY2MV(mvstack[last].mv, cand_mv);
    mvstack[last].weight = weight;
    mvstack[last].cwp_idx = cwp_idx;
    DEBUG_REFMV_printf("%s-c[%d]: %s[%d] y=%d,x=%d,y2=%d,x2=%d,w=%d at offset "
                       "y=%d,x=%d\n",
                       tag, iter_cntr[0], did_check ? "adding" : "tailing",
                       *cnt, cand_mv[0].y, cand_mv[0].x,
                       cand_mv[1].y, cand_mv[1].x, weight, y_off, x_off);
    *cnt = last + 1;
    return 1;
}

struct refmvs_state {
    refmvs_candidate dr[6], *mv;
    struct refmvs_sngl_mv_cache sngl;
    int drvd_cnt, sngl_cnt, *cnt;
    int drvd_iter_cntr, sngl_iter_cntr, iter_cntr;
    ptrdiff_t b8x8;
    int bx4, by4;
};

static ALWAYS_INLINE mv scale_mv(const mv in, const int sf) {
    const int64_t y = in.y * (int64_t) sf, x = in.x * (int64_t) sf;
    return (mv) {
        .y = iclip((int)((y + 0x2000 - (y < 0)) >> 14), -0xffff, 0xffff),
        .x = iclip((int)((x + 0x2000 - (x < 0)) >> 14), -0xffff, 0xffff),
    };
}

static void add_spatial_candidate(const int y_off, const int x_off,
                                  const refmvs_tile *const rt,
                                  struct refmvs_state *const st,
                                  const int weight, const refmvs_block *const b,
                                  ptrdiff_t off_y_8x8, ptrdiff_t off_x_8x8,
                                  const union refpair ref, const mv gmv[2])
{
    if (*st->cnt >= 6) return;
    if (b->mv[0].n == INVALID_MV) return; // intra block, no intrabc

    const refmvs_frame *const rf = rt->rf;
    if (b->ref.ref[0] == TIP_FRAME) {
        const int tip16 = rf->frm_hdr->tip.frame_mode == DAV2D_TIP_FRAME_AS_OUTPUT ?
            !rf->seq_hdr->tip_refine_mv ||
                rf->frm_hdr->tip.subpel_filter != DAV2D_FILTER_8TAP_SHARP :
            (!rf->seq_hdr->tip_refine_mv &&
             imin(dav2d_block_dimensions[b->bs][0],
                  dav2d_block_dimensions[b->bs][1]) >= 4) || b->bs == BS_256x256;
        const int tip16m = ~tip16;
        const int cy4 = st->by4 + y_off, cx4 = st->bx4 + x_off;
        off_y_8x8 += (b->by4 >> 1) + (((cy4 - b->by4) >> 1) & tip16m) - (cy4 >> 1);
        off_x_8x8 += (b->bx4 >> 1) + (((cx4 - b->bx4) >> 1) & tip16m) - (cx4 >> 1);
    }
    const ptrdiff_t off_8x8 = rf->rp_stride * off_y_8x8 + off_x_8x8;

    if (ref.ref[1] == -1) {
        const int num = 1 + (ref.ref[0] >= 0);
        for (int n = 0; n < num; n++) {
            const int bref = b->ref.ref[0] == TIP_FRAME ? rf->tip.ref.ref[n] : b->ref.ref[n];
            if (b->ref.ref[n] == ref.ref[0]) {
                const mv cand_mv = ((b->mf & 1) && gmv[0].n != INVALID_MV) ?
                                   gmv[0] : b->mv[n];
                add_candidate_sngl(DB_ARGS(rf, st->by4, st->bx4,
                                           y_off, x_off, "spc", n)
                                   st->mv, st->cnt, 6, weight, cand_mv,
                                   y_off, x_off, &st->iter_cntr, 16);
            } else if (b->ref.ref[0] == TIP_FRAME &&
                       rf->tip.ref.ref[n] == ref.ref[0])
            {
                union tmv tmv = rt->rp_proj[off_8x8 >> 5].mv[off_8x8 & 31];
                if (tmv.n == INVALID_TMV) tmv.n = 0;
                const mv tipmv = scale_tmv(tmv, rf->tip.sf[n]);
                const mv cand_mv = (mv) {
                    .y = iclip(tipmv.y + b->mv[0].y, -0xffff, 0xffff),
                    .x = iclip(tipmv.x + b->mv[0].x, -0xffff, 0xffff),
                };
                add_candidate_sngl(DB_ARGS(rf, st->by4, st->bx4,
                                           y_off, x_off, "tip-spc", n)
                                   st->mv, st->cnt, 6, weight, cand_mv,
                                   y_off, x_off, &st->iter_cntr, 16);
            } else if (ref.ref[0] == TIP_FRAME &&
                       b->ref.pair == rf->tip.ref.pair)
            {
                const mv in_delta = (mv) {
                    .y = b->mv[0].y - b->mv[1].y,
                    .x = b->mv[0].x - b->mv[1].x,
                };
                const mv out_delta = scale_mv(in_delta, rf->tip.sf[0]);
                const mv cand_mv = (mv) {
                    .y = iclip(b->mv[0].y - out_delta.y, -0xffff, 0xffff),
                    .x = iclip(b->mv[0].x - out_delta.x, -0xffff, 0xffff),
                };
                add_candidate_sngl(DB_ARGS(rf, st->by4, st->bx4,
                                           y_off, x_off, "tip2-spc", n)
                                   st->dr, &st->drvd_cnt, 4, weight, cand_mv,
                                   0, 0, &st->drvd_iter_cntr, 2);
                break;
            } else if (rf->mv_traj && rf->frm_hdr->use_ref_frame_mvs &&
                       (unsigned) ref.ref[0] < TIP_FRAME &&
                       (unsigned) bref < TIP_FRAME &&
                       rt->rp_traj[ref.ref[0]][st->b8x8].n != INVALID_TMV &&
                       rt->rp_traj[bref][st->b8x8].n != INVALID_TMV)
            {
                union mv b_mv;
                if (b->ref.ref[0] == TIP_FRAME) {
                    union tmv tmv = rt->rp_proj[off_8x8 >> 5].mv[off_8x8 & 31];
                    if (tmv.n == INVALID_TMV) tmv.n = 0;
                    const mv tipmv = scale_tmv(tmv, rf->tip.sf[n]);
                    b_mv = (mv) {
                        .y = iclip(tipmv.y + b->mv[0].y, -0xffff, 0xffff),
                        .x = iclip(tipmv.x + b->mv[0].x, -0xffff, 0xffff),
                    };
                } else {
                    b_mv = b->mv[n];
                }
                const union tmv a_mv = rt->rp_traj[bref][st->b8x8];
                const union tmv c_mv = rt->rp_traj[ref.ref[0]][st->b8x8];
                const mv cand_mv = (mv) {
                    .y = iclip(b_mv.y + c_mv.y - a_mv.y, -0xffff, 0xffff),
                    .x = iclip(b_mv.x + c_mv.x - a_mv.x, -0xffff, 0xffff),
                };
                add_candidate_sngl(DB_ARGS(rf, st->by4, st->bx4,
                                           y_off, x_off, "mvtj-spc", n)
                                   st->dr, &st->drvd_cnt, 4, weight, cand_mv,
                                   0, 0, &st->drvd_iter_cntr, 2);
            } else if ((unsigned) ref.ref[0] < TIP_FRAME && b->ref.ref[0] >= 0 &&
                       rf->ref_sign[ref.ref[0]] == rf->ref_sign[bref] &&
                       rf->pocdiff[ref.ref[0]] && rf->pocdiff[bref])
            {
                mv cand_mv;
                if ((unsigned) b->ref.ref[0] == TIP_FRAME) {
                    union tmv tmv = rt->rp_proj[off_8x8 >> 5].mv[off_8x8 & 31];
                    if (tmv.n == INVALID_TMV) tmv.n = 0;
                    const mv tipmv = scale_tmv(tmv, rf->tip.sf[n]);
                    cand_mv = (mv) {
                        .y = iclip(tipmv.y + b->mv[0].y, -0xffff, 0xffff),
                        .x = iclip(tipmv.x + b->mv[0].x, -0xffff, 0xffff),
                    };
                } else {
                    cand_mv = b->mv[n];
                }
                cand_mv = dav2d_mv_projection(cand_mv, rf->abspocdiff[ref.ref[0]],
                                              rf->abspocdiff[bref], -0xffff, 0xffff);
                add_candidate_sngl(DB_ARGS(rf, st->by4, st->bx4,
                                           y_off, x_off, "lnr-spc", n)
                                   st->dr, &st->drvd_cnt, 4, weight, cand_mv,
                                   0, 0, &st->drvd_iter_cntr, 2);
            }
            if (b->ref.ref[1] < 0 && b->ref.ref[0] != TIP_FRAME) break;
        }
    } else if (b->ref.ref[0] == TIP_FRAME &&
               ref.pair == rf->tip.ref.pair)
    {
        union tmv tmv = rt->rp_proj[off_8x8 >> 5].mv[off_8x8 & 31];
        if (tmv.n == INVALID_TMV) tmv.n = 0;
        const mv tip0mv = scale_tmv(tmv, rf->tip.sf[0]);
        const mv tip1mv = scale_tmv(tmv, rf->tip.sf[1]);
        const union mv cand_mv[2] = {
            [0] = {
                .y = iclip(tip0mv.y + b->mv[0].y, -0xffff, 0xffff),
                .x = iclip(tip0mv.x + b->mv[0].x, -0xffff, 0xffff),
            }, [1] = {
                .y = iclip(tip1mv.y + b->mv[0].y, -0xffff, 0xffff),
                .x = iclip(tip1mv.x + b->mv[0].x, -0xffff, 0xffff),
            }
        };
        add_candidate_comp(DB_ARGS(rf, st->by4, st->bx4,
                                   y_off, x_off, "tip-spc")
                           st->mv, st->cnt, 6, weight, 8, cand_mv,
                           &st->iter_cntr, 16);
    } else if (b->ref.pair == ref.pair) {
        const union mv cand_mv[2] = {
            [0] = ((b->mf & 1) && gmv[0].n != INVALID_MV) ? gmv[0] : b->mv[0],
            [1] = ((b->mf & 1) && gmv[1].n != INVALID_MV) ? gmv[1] : b->mv[1],
        };
        add_candidate_comp(DB_ARGS(rf, st->by4, st->bx4,
                                   y_off, x_off, "spc")
                           st->mv, st->cnt, 6, weight, b->mf >> 2,
                           cand_mv, &st->iter_cntr, 16);
    } else {
        if (rf->mv_traj && rf->frm_hdr->use_ref_frame_mvs &&
            b->ref.ref[0] != TIP_FRAME && ref.ref[0] != ref.ref[1] &&
            rt->rp_traj[ref.ref[0]][st->b8x8].n != INVALID_TMV &&
            rt->rp_traj[ref.ref[1]][st->b8x8].n != INVALID_TMV)
        {
            const union tmv b1_mv = rt->rp_traj[ref.ref[0]][st->b8x8];
            const union tmv b2_mv = rt->rp_traj[ref.ref[1]][st->b8x8];
            for (int n = 0; n < 2 && b->ref.ref[n] >= 0; n++) {
                const union tmv a_mv = rt->rp_traj[b->ref.ref[n]][st->b8x8];
                if (a_mv.n == INVALID_TMV) continue;
                const union mv cand_mv[2] = {
                    [0] = {
                        .y = iclip(b->mv[n].y + b1_mv.y - a_mv.y,
                                   -0xffff, 0xffff),
                        .x = iclip(b->mv[n].x + b1_mv.x - a_mv.x,
                                   -0xffff, 0xffff),
                    }, [1] = {
                        .y = iclip(b->mv[n].y + b2_mv.y - a_mv.y,
                                   -0xffff, 0xffff),
                        .x = iclip(b->mv[n].x + b2_mv.x - a_mv.x,
                                   -0xffff, 0xffff),
                    },
                };
                add_candidate_comp(DB_ARGS(rf, st->by4, st->bx4,
                                           y_off, x_off, "mvtj-spc")
                                   st->dr, &st->drvd_cnt, 4, weight, 8,
                                   cand_mv, &st->drvd_iter_cntr, 2);
            }
        }

        int ns = 1;
        if (ref.ref[0] == b->ref.ref[0] || ref.ref[0] == b->ref.ref[1]) {
            ns = 0;
        } else if (ref.ref[1] != b->ref.ref[0] && ref.ref[1] != b->ref.ref[1])
            return;
        const int nc = ref.ref[ns] != b->ref.ref[0];
        const mv cand_mv = ((b->mf & 1) && gmv[ns].n != INVALID_MV) ?
                           gmv[ns] : b->mv[nc];
        int oidx;
        for (oidx = 0; oidx < st->sngl_cnt; oidx++)
            if (ref.ref[!ns] == st->sngl.ref[oidx])
                break;
        if (oidx < st->sngl_cnt) {
            union mv cand_mvs[2];
            cand_mvs[ns] = cand_mv;
            cand_mvs[!ns] = st->sngl.mv[oidx];
            add_candidate_comp(DB_ARGS(rf, st->by4, st->bx4,
                                       y_off, x_off, "mvxp-spc")
                               st->dr, &st->drvd_cnt, 4, weight, 8,
                               cand_mvs, &st->drvd_iter_cntr, 2);
        }
        add_candidate_c2s(DB_ARGS(rf, st->by4, st->bx4,
                                  y_off, x_off, "sngl-c", ns)
                          &st->sngl, &st->sngl_cnt, 4, b->ref.ref[nc],
                          cand_mv, &st->sngl_iter_cntr, 2);
    }
}

static void add_derived(DB_ARGS(const refmvs_frame *const rf,
                                const char *const tag)
                        struct refmvs_state *const st,
                        const int lim, const int comp)
{
    for (int n = 0; n < st->drvd_cnt && *st->cnt < 6; n++)
        if (comp) {
            add_candidate_comp(DB_ARGS(rf, st->by4, st->bx4,
                                       st->dr[n].y_off, st->dr[n].x_off, tag)
                               st->mv, st->cnt, lim, 0, 8,
                               st->dr[n].mv, &st->iter_cntr, 16);
        } else {
            add_candidate_sngl(DB_ARGS(rf, st->by4, st->bx4,
                                       st->dr[n].y_off, st->dr[n].x_off, tag, n)
                               st->mv, st->cnt, lim, 0, st->dr[n].mv[0],
                               0, 0, &st->iter_cntr, 16);
        }
}

static const uint16_t div_mult[32] = {
       0, 16384, 8192, 5461, 4096, 3276, 2730, 2340,
    2048,  1820, 1638, 1489, 1365, 1260, 1170, 1092,
    1024,   963,  910,  862,  819,  780,  744,  712,
     682,   655,  630,  606,  585,  564,  546,  528
};

mv dav2d_mv_projection(const union mv mv, const int num, const int den,
                       const int min, const int max)
{
    assert(den >= 0 && den < 32);
    assert(num > -32 && num < 32);
    const int frac = num * div_mult[den];
    return scale_mv(mv, frac);
}

static ALWAYS_INLINE mv tmv_projection(const union tmv mv,
                                       const int num, const int den)
{
    assert(den >= 0 && den < 32);
    assert(num > -32 && num < 32);
    const int frac = num * div_mult[den];
    return scale_tmv(mv, frac);
}

static ALWAYS_INLINE union tmv tmv2_projection(const union tmv mv,
                                               const int num, const int den)
{
    assert(den >= 0 && den < 32);
    assert(num > -32 && num < 32);
    const int frac = num * div_mult[den];
    const int y = mv.y * frac, x = mv.x * frac;
    return (union tmv) {
        .y = iclip((y + 8192 + (y >> 31)) >> 14, -2047, 2047),
        .x = iclip((x + 8192 + (x >> 31)) >> 14, -2047, 2047)
    };
}

static int add_temporal_candidate(const refmvs_tile *const rt,
                                  struct refmvs_state *const st,
                                  const ptrdiff_t off_8x8,
                                  DB_ARGS(const int x_off, const int y_off)
                                  const union refpair ref)
{
    const refmvs_frame *const rf = rt->rf;

    if ((unsigned) ref.ref[0] >= TIP_FRAME) return 0;
    union tmv tmv = rt->rp_traj[ref.ref[0]][off_8x8];
    union mv mv;
    if (!rf->mv_traj || tmv.n == INVALID_TMV) {
        tmv = rt->rp_proj[off_8x8 >> 5].mv[off_8x8 & 31];
        if (tmv.n == INVALID_TMV) return 0;
        mv = tmv_projection(tmv, rf->pocdiff[ref.ref[0]],
                            rt->rp_proj[off_8x8 >> 5].refdist[off_8x8 & 31]);
    } else {
        mv.x = tmv.x;
        mv.y = tmv.y;
    }

    if (ref.ref[1] == -1) {
        const int weight = 1 + (rf->abspocdiff[ref.ref[0]] <= 2);
        return add_candidate_sngl(DB_ARGS(rf, st->by4, st->bx4, y_off, x_off, "tpl", 0)
                                  st->mv, st->cnt, 6, weight, mv, 0, 0,
                                  &st->iter_cntr, 16);
    }
    union tmv tmv2 = rt->rp_traj[ref.ref[1]][off_8x8];
    union mv mv2;
    if (!rf->mv_traj || tmv2.n == INVALID_TMV) {
        tmv2 = rt->rp_proj[off_8x8 >> 5].mv[off_8x8 & 31];
        if (tmv2.n == INVALID_TMV) return 0;
        mv2 = tmv_projection(tmv2, rf->pocdiff[ref.ref[1]],
                             rt->rp_proj[off_8x8 >> 5].refdist[off_8x8 & 31]);
    } else {
        mv2.x = tmv2.x;
        mv2.y = tmv2.y;
    }
    const union mv cand_mv[2] = { [0] = mv, [1] = mv2 };
    return add_candidate_comp(DB_ARGS(rf, st->by4, st->bx4, y_off, x_off, "tpl")
                              st->mv, st->cnt, 6, 1, 8, cand_mv, &st->iter_cntr, 16);
}

static int model_from_corners(DB_ARGS(const refmvs_frame *const rf, const int by4,
                                      const int bx4, const int idx)
                              int32_t *const mat, const mv topleft_mv,
                              const mv topright_mv, const mv bottomleft_mv,
                              const int xpos, const int ypos,
                              const uint8_t *const b_dim)
{
    if (topright_mv.n == topleft_mv.n && bottomleft_mv.n == topleft_mv.n)
        return 0;
    if (imin(imin(topleft_mv.x, bottomleft_mv.x), topright_mv.x + b_dim[0] * 32) < -xpos * 8)
        return 0;
    if (imin(imin(topleft_mv.y, topright_mv.y), bottomleft_mv.y + b_dim[1] * 32) < -ypos * 8)
        return 0;

    mat[2] = iclip64to32(((topright_mv.x - topleft_mv.x) * (1LL << 11)) >> b_dim[2],
                         INT32_MIN, INT32_MAX);
    mat[4] = iclip64to32(((topright_mv.y - topleft_mv.y) * (1LL << 11)) >> b_dim[2],
                         INT32_MIN, INT32_MAX);
    mat[3] = iclip64to32(((bottomleft_mv.x - topleft_mv.x) * (1LL << 11)) >> b_dim[3],
                         INT32_MIN, INT32_MAX);
    mat[5] = iclip64to32(((bottomleft_mv.y - topleft_mv.y) * (1LL << 11)) >> b_dim[3],
                         INT32_MIN, INT32_MAX);
    mat[0] = iclip64to32(topleft_mv.x * (1LL << 13) - (int64_t) xpos * mat[2] -
                         (int64_t) ypos * mat[3], -0x8000000, 0x7ffffc0);
    mat[1] = iclip64to32(topleft_mv.y * (1LL << 13) - (int64_t) xpos * mat[4] -
                         (int64_t) ypos * mat[5], -0x8000000, 0x7ffffc0);
#define reduce(i) \
    mat[i] = iclip(mat[i], -0x7fc0, 0x7fc0); \
    mat[i] += 0x20 - (mat[i] < 0); \
    mat[i] &= ~0x3f
    reduce(2);
    reduce(3);
    reduce(4);
    reduce(5);
#undef reduce
    mat[2] += 0x10000;
    mat[5] += 0x10000;

    DEBUG_REFMV_printf("MFC[%d]: [ %d, %d | %d, %d, %d, %d ] "
                       "from tl=y:%d,x:%d,bl=y:%d,x:%d,tr=y:%d,x:%d\n",
                       idx, mat[0], mat[1], mat[2], mat[3], mat[4], mat[5],
                       topleft_mv.y, topleft_mv.x, bottomleft_mv.y,
                       bottomleft_mv.x, topright_mv.y, topright_mv.x);

    return 1;
}

static ALWAYS_INLINE mv get_warpmv_proj(const refmvs_block *const r,
                                        const int x, const int y,
                                        const int minx, const int maxx,
                                        const int miny, const int maxy)
{
    const int xc = (r->m[2] - (1 << 16)) * x + r->m[3] * y + r->m[0];
    const int yc = (r->m[5] - (1 << 16)) * y + r->m[4] * x + r->m[1];
    union mv res = (mv) {
        .y = iclip((yc + 0x1000 - (yc < 0)) >> 13, -0xffff, +0xffff),
        .x = iclip((xc + 0x1000 - (xc < 0)) >> 13, -0xffff, +0xffff),
    };
    res.y = iclip(res.y, miny, maxy);
    res.x = iclip(res.x, minx, maxx);
    return res;
}

static void add_tmvp(const refmvs_tile *const rt,
                     struct refmvs_state *const st,
                     const union refpair ref,
                     const int bw4, const int bh4,
                     const int w4, const int h4,
                     const int bx4, const int by4)
{
    const refmvs_frame *const rf = rt->rf;
    if (!rf->use_ref_frame_mvs) return;
    const ptrdiff_t stride = rf->rp_stride;
    const int bw8 = imin(bw4 >> 1, 8), bh8 = imin(bh4 >> 1, 8);
    const int step_h = bw4 >= 16 ? 2 : 1, step_v = bh4 >= 16 ? 2 : 1;
    const int x_off = 2 * bw8 - 2 * step_h, y_off = 2 * bh8 - 2 * step_v;
    const int first = (unsigned) x_off < (unsigned) w4 &&
                      (unsigned) y_off < (unsigned) h4 &&
        add_temporal_candidate(rt, st,
                               (((by4 + y_off) &
                                 (rf->sbsz - 1)) >> 1) * stride +
                               ((bx4 + x_off) >> 1),
                               DB_ARGS((bx4 + x_off) >> 1,
                                       (by4 + y_off) >> 1) ref);
    if (!first && (bw4 > 4 || bh4 > 4)) {
        add_temporal_candidate(rt, st,
                               (((by4 + bh8) & (rf->sbsz - 1)) >> 1) *
                                   stride + ((bx4 + bw8) >> 1),
                               DB_ARGS((bx4 + bw8) >> 1,
                                       (by4 + bh8) >> 1) ref);
    }
}

/*
 * refmvs_frame allocates memory for one sbrow (32 blocks high, whole frame
 * wide) of 4x4-resolution refmvs_block entries for spatial MV referencing.
 * mvrefs_tile[] keeps a list of 35 (32 + 3 above) pointers into this memory,
 * and each sbrow, the bottom entries (y=27/29/31) are exchanged with the top
 * (-5/-3/-1) pointers by calling dav2d_refmvs_tile_sbrow_init() at the start
 * of each tile/sbrow.
 *
 * For temporal MV referencing, we call dav2d_refmvs_save_tmvs() at the end of
 * each tile/sbrow (when tile column threading is enabled), or at the start of
 * each interleaved sbrow (i.e. once for all tile columns together, when tile
 * column threading is disabled). This will copy the 4x4-resolution spatial MVs
 * into 8x8-resolution refmvs_temporal_block structures. Then, for subsequent
 * frames, at the start of each tile/sbrow (when tile column threading is
 * enabled) or at the start of each interleaved sbrow (when tile column
 * threading is disabled), we call load_tmvs(), which will project the MVs to
 * their respective position in the current frame.
 */

void dav2d_refmvs_find(const refmvs_tile *const rt,
                       refmvs_candidate mvstack[6], int32_t (*const warp)[6],
                       int *const cnt, const union refpair ref,
                       const enum BlockSize bs, const int skip_mode,
                       const int by4, const int bx4)
{
    const refmvs_frame *const rf = rt->rf;
    const uint8_t *const b_dim = dav2d_block_dimensions[bs];
    const int bw4 = b_dim[0], w4 = imin(bw4, rt->tile_col.end - bx4);
    const int bh4 = b_dim[1], h4 = imin(bh4, rt->tile_row.end - by4);
    mv gmv[2];
    const int comp = ref.ref[1] >= 0;

    DEBUG_REFMV_printf("setup_ref_mv_list(%d,%d) for y=%d,x=%d\n",
                       ref.ref[0], ref.ref[1], by4, bx4);

    *cnt = 0;
    if (warp) cnt[1] = 0;
    assert(ref.ref[0] >= -1 && ref.ref[0] <= TIP_FRAME &&
           ref.ref[1] >= -1 && ref.ref[1] < TIP_FRAME);
    gmv[0] = (unsigned) ref.ref[0] >= TIP_FRAME ? (mv) { .n = 0 } :
             get_gmv_2d(&rf->frm_hdr->gmv.m[ref.ref[0]],
                        bx4, by4, bw4, bh4, rf->iw4, rf->ih4, rf->frm_hdr);
    if (comp) {
        gmv[1] = get_gmv_2d(&rf->frm_hdr->gmv.m[ref.ref[1]],
                            bx4, by4, bw4, bh4, rf->iw4, rf->ih4, rf->frm_hdr);
        DEBUG_REFMV_printf("Gmv2d: y=%d,x=%d, y2=%d,x2=%d\n",
                           gmv[0].y, gmv[0].x, gmv[1].y, gmv[1].x);
    } else {
        gmv[1].n = 0;
        if (ref.ref[0] >= 0)
            DEBUG_REFMV_printf("Gmv2d: y=%d,x=%d\n", gmv[0].y, gmv[0].x);
    }

    const int minx = -(bx4 + bw4 + 4) * 32;
    const int miny = -(by4 + bh4 + 4) * 32;
    const int maxx = (rf->iw4 - bx4 + 4) * 32;
    const int maxy = (rf->ih4 - by4 + 4) * 32;
    const int is_sb_boundary = !(by4 & (rf->sbsz - 1));
#define is_coded(x4, y4) ((rt->is_coded[(y4) & 63] >> ((x4) & 63)) & 1)
    const int have_left = bx4 > rt->tile_col.start;
    const refmvs_block *const bml = have_left && bh4 == h4 ?
        &rt->r[((by4 + bh4 - 1) & 63) * 128 + ((bx4 - 1) & 127)] : NULL;
    const int have_top = by4 > rt->tile_row.start;
    int x_off, abw4;
    const refmvs_block *tl = NULL, *lmt = NULL, *rmt = NULL, *tr = NULL;
    if (have_top) {
        if (is_sb_boundary) {
            x_off = bx4 & 1;
            abw4 = (bw4 + 1) & ~1;
            if (bx4 - x_off - 2 >= rt->tile_col.start)
                tl = bx4 & (rf->sbsz - 2) ? &rt->ra[(bx4 >> 1) - 1] : &rt->ra_tl;
            if (bw4 > 2) lmt = &rt->ra[bx4 >> 1];
            if (bx4 - x_off + abw4 - 2 < rt->tile_col.end)
                rmt = &rt->ra[(bx4 >> 1) + (abw4 >> 1) - 1];
            if (bx4 - x_off + abw4 < rt->tile_col.end && bw4 <= 16)
                tr = &rt->ra[(bx4 >> 1) + (abw4 >> 1)];
        } else {
            x_off = 0;
            abw4 = bw4;
            if (have_left) tl = &rt->r[((by4 - 1) & 63) * 128 + ((bx4 - 1) & 127)];
            if (bw4 > 1) lmt = &rt->r[((by4 - 1) & 63) * 128 + (bx4 & 127)];
            if (bw4 == w4) rmt = &rt->r[((by4 - 1) & 63) * 128 + ((bx4 + bw4 - 1) & 127)];
            if ((bx4 + bw4) & (rf->sbsz - 1) && bx4 + bw4 < rt->tile_col.end && bw4 <= 16) {
                tr = &rt->r[((by4 - 1) & 63) * 128 + ((bx4 + bw4) & 127)];
                // not yet coded, or intra
                if (!is_coded(bx4 + bw4, by4 - 1) || tr->mv[0].n == INVALID_MV)
                    tr = NULL;
            }
        }
    }
    if (warp) {
        DEBUG_REFMV_printf("Warp corners [%d|%d]\n", *cnt, cnt[1]);
        int bl_ref_idx;
        if (bml && (!(bl_ref_idx = (bml->ref.ref[0] != ref.ref[0])) ||
                    (bml->ref.ref[1] == ref.ref[0] && !(bml->mf & 2))))
        {
            int tl_ref_idx, tr_ref_idx;
            const mv bl_mv = !(bml->mf & 2) ? bml->mv[bl_ref_idx] :
                get_warpmv_proj(bml, bx4 * 4, (by4 + bh4) * 4,
                                minx, maxx, miny, maxy);
            if (tl && (!(tl_ref_idx = (tl->ref.ref[0] != ref.ref[0])) ||
                       (tl->ref.ref[1] == ref.ref[0] && !(tl->mf & 2))) &&
                rmt && (!(tr_ref_idx = (rmt->ref.ref[0] != ref.ref[0])) ||
                        (rmt->ref.ref[1] == ref.ref[0] && !(rmt->mf & 2))))
            {
                const mv tl_mv = !(tl->mf & 2) ? tl->mv[tl_ref_idx] :
                    get_warpmv_proj(tl, bx4 * 4, by4 * 4,
                                    minx, maxx, miny, maxy);
                const mv tr_mv = !(rmt->mf & 2) ? rmt->mv[tr_ref_idx] :
                    get_warpmv_proj(rmt, (bx4 + bw4) * 4, by4 * 4,
                                    minx, maxx, miny, maxy);
                cnt[1] = model_from_corners(DB_ARGS(rf, by4, bx4, 0)
                                            warp[0], tl_mv, tr_mv, bl_mv,
                                            bx4 * 4, by4 * 4, b_dim);
            }
            if (!cnt[1] &&
                lmt && (!(tl_ref_idx = (lmt->ref.ref[0] != ref.ref[0])) ||
                        (lmt->ref.ref[1] == ref.ref[0] && !(lmt->mf & 2))) &&
                tr && (!(tr_ref_idx = (tr->ref.ref[0] != ref.ref[0])) ||
                       (tr->ref.ref[1] == ref.ref[0] && !(tr->mf & 2))))
            {
                const mv tl_mv = !(lmt->mf & 2) ? lmt->mv[tl_ref_idx] :
                    get_warpmv_proj(lmt, bx4 * 4, by4 * 4,
                                    minx, maxx, miny, maxy);
                const mv tr_mv = !(tr->mf & 2) ? tr->mv[tr_ref_idx] :
                    get_warpmv_proj(tr, (bx4 + bw4) * 4, by4 * 4,
                                    minx, maxx, miny, maxy);
                cnt[1] = model_from_corners(DB_ARGS(rf, by4, bx4, 1)
                                            warp[0], tl_mv, tr_mv, bl_mv,
                                            bx4 * 4, by4 * 4, b_dim);
            }
        }
    }

    const ptrdiff_t stride = rf->rp_stride;
    const ptrdiff_t tms_8x8y = (by4 & (rf->sbsz - 1)) >> 1;
    const ptrdiff_t lms_8x8x = bx4 >> 1;
    struct refmvs_state st = {
        .mv = mvstack,
        .cnt = cnt,
        .drvd_cnt = 0,
        .sngl_cnt = 0,
        .iter_cntr = 0,
        .drvd_iter_cntr = 0,
        .sngl_iter_cntr = 0,
        .b8x8 = lms_8x8x + tms_8x8y * stride,
        .by4 = by4,
        .bx4 = bx4,
    };

    const int use_tmvp =
        rf->frm_hdr->use_ref_frame_mvs && (ref.ref[0] != ref.ref[1] || skip_mode);
    const int high_priority_tmvp =
        ref.ref[1] == -1 && rf->high_priority_tmvp_mask & (1 << (ref.ref[0] + 1));
    if (use_tmvp && high_priority_tmvp) {
        DEBUG_REFMV_printf("High-priority TMVP [%d|%d]\n", *cnt, warp ? cnt[1] : 0);
        add_tmvp(rt, &st, ref, bw4, bh4, w4, h4, bx4, by4);
    }

    DEBUG_REFMV_printf("Spatial MVP [%d|%d]\n", *cnt, warp ? cnt[1] : 0);

    // bottom-most left
    const ptrdiff_t bms_8x8y = ((by4 + bh4 - 1) & (rf->sbsz - 1)) >> 1;
    const ptrdiff_t left_8x8x = (bx4 - 1) >> 1;
    if (bml) {
        if (warp && bml->mf & 2 && bml->ref.ref[0] == ref.ref[0]) {
#define add_matrix(var) do { \
            DEBUG_REFMV_printf("Spatial[%d]: [ %d, %d | %d, %d, %d, %d ] from %s\n", \
                               cnt[1], var->m[0], var->m[1], var->m[2], \
                               var->m[3], var->m[4], var->m[5], #var); \
            memcpy(warp[cnt[1]++], var->m, sizeof(int32_t) * 6); \
} while (0)
            add_matrix(bml);
        }
        add_spatial_candidate(bh4 - 1, -1,
                              rt, &st, 1, bml, bms_8x8y, left_8x8x,
                              ref, gmv);
    }

    // right-most top
    const ptrdiff_t top_8x8y = by4 & (rf->sbsz - 1) ?
        ((by4 - 1) & (rf->sbsz - 1)) >> 1 : -1;
    if (rmt) {
        if (warp && rmt->mf & 2 && rmt->ref.ref[0] == ref.ref[0]) {
            add_matrix(rmt);
        }
        const int xpos = abw4 - (1 << is_sb_boundary) - x_off;
        add_spatial_candidate(-1, xpos,
                              rt, &st, xpos >= 0, rmt,
                              top_8x8y, (bx4 + xpos) >> 1, ref, gmv);
    }

    // top-most left
    const refmvs_block *tml = NULL;
    if (have_left && bh4 > 1) {
        tml = &rt->r[(by4 & 63) * 128 + ((bx4 - 1) & 127)];
        if (warp && tml->mf & 2 && tml->ref.ref[0] == ref.ref[0]) {
            add_matrix(tml);
        }
        add_spatial_candidate(0, -1,
                              rt, &st, 1, tml, tms_8x8y, left_8x8x, ref, gmv);
    }

    // left-most top
    if (lmt) {
        if (warp && cnt[1] < 4 && lmt->mf & 2 && lmt->ref.ref[0] == ref.ref[0]) {
            add_matrix(lmt);
        }
        const int xpos = -x_off;
        add_spatial_candidate(-1, xpos, rt, &st, !x_off, lmt,
                              top_8x8y, (bx4 + xpos) >> 1, ref, gmv);
    }

    // bottom-left
    if (have_left && bh4 <= 16 && (by4 + bh4) & (rf->sbsz - 1) &&
        by4 + bh4 < rt->tile_row.end &&
        (!(bx4 & (rf->sbsz - 1)) || is_coded(bx4 - 1, by4 + bh4)))
    {
        const refmvs_block *const bl = &rt->r[((by4 + bh4) & 63) * 128 + ((bx4 - 1) & 127)];
        if (warp && cnt[1] < 4 && bl->mf & 2 && bl->ref.ref[0] == ref.ref[0]) {
            add_matrix(bl);
        }
        add_spatial_candidate(bh4, -1,
                              rt, &st, 1, bl,
                              ((by4 + bh4) & (rf->sbsz - 1)) >> 1,
                              left_8x8x, ref, gmv);
    }

    // top-right
    if (tr) {
        if (warp && cnt[1] < 4 && tr->mf & 2 && tr->ref.ref[0] == ref.ref[0]) {
            add_matrix(tr);
        }
        const int xpos = abw4 - x_off;
        add_spatial_candidate(-1, xpos, rt, &st, 1, tr,
                              top_8x8y, (bx4 + xpos) >> 1, ref, gmv);
    }

    // normal priority TMVP
    if (use_tmvp && !high_priority_tmvp) {
        DEBUG_REFMV_printf("Low-priority TMVP [%d|%d]\n", *cnt, warp ? cnt[1] : 0);
        if (*cnt < 6)
            add_tmvp(rt, &st, ref, bw4, bh4, w4, h4, bx4, by4);
    }

    // top-left
    DEBUG_REFMV_printf("Extra Spatial MVP [%d|%d]\n", *cnt, warp ? cnt[1] : 0);
    if (tl) {
        if (warp && cnt[1] < 4 && tl->mf & 2 && tl->ref.ref[0] == ref.ref[0]) {
            add_matrix(tl);
        }
        const int xpos = -(1 << is_sb_boundary) - x_off;
        add_spatial_candidate(-1, xpos, rt, &st, 0, tl,
                              top_8x8y, (bx4 + xpos) >> 1, ref, gmv);
    }

    const int nearest_refmv_count = *cnt;

    if (have_left) {
        DEBUG_REFMV_printf("Spatial Ext [left] MVP [%d|%d]\n",
                           *cnt, warp ? cnt[1] : 0);
        const int adj = 3 - (bx4 & (bw4 == 1));
        if (bx4 - adj >= rt->tile_col.start) {
            if (bh4 == h4) {
                const int pos = ((by4 + bh4 - 1) & 63) * 128 + ((bx4 - adj) & 127);
                const refmvs_block *const ext_bml = &rt->r[pos];
                assert(bml);
                if (dav2d_block_dimensions[ext_bml->bs][0] < adj ||
                    ext_bml->bs != bml->bs)
                {
                    if (warp && cnt[1] < 4 && ext_bml->mf & 2 &&
                        ext_bml->ref.ref[0] == ref.ref[0])
                    {
                        add_matrix(ext_bml);
                    }
                    add_spatial_candidate(bh4 - 1, -adj,
                                          rt, &st, 0, ext_bml,
                                          bms_8x8y, (bx4 - adj) >> 1,
                                          ref, gmv);
                }
            }

            if (bh4 > 1) {
                const int pos = (by4 & 63) * 128 + ((bx4 - adj) & 127);
                const refmvs_block *const ext_tml = &rt->r[pos];
                assert(tml);
                if (dav2d_block_dimensions[ext_tml->bs][0] < adj ||
                    ext_tml->bs != tml->bs)
                {
                    if (warp && cnt[1] < 4 && ext_tml->mf & 2 &&
                        ext_tml->ref.ref[0] == ref.ref[0])
                    {
                        add_matrix(ext_tml);
                    }
                    add_spatial_candidate(0, -adj,
                                          rt, &st, 0, ext_tml,
                                          tms_8x8y, (bx4 - adj) >> 1,
                                          ref, gmv);
                }
            }
        }
    }

    // sort
    if ((rf->seq_hdr->drl_reorder == DAV2D_ON &&
         nearest_refmv_count >= 2) ||
        (rf->seq_hdr->drl_reorder == DAV2D_ADAPTIVE &&
         (!high_priority_tmvp && nearest_refmv_count >= 4)))
    {
        int maxwidx = 0, maxw = mvstack[0].weight;
        for (int n = 1; n < nearest_refmv_count; n++) {
            const int w = mvstack[n].weight;
            if (w > maxw) {
                maxw = w;
                maxwidx = n;
            }
        }
        if (maxwidx) {
            refmvs_candidate tmp = mvstack[maxwidx];
            mvstack[maxwidx] = mvstack[0];
            mvstack[0] = tmp;
        }
     }

    DEBUG_REFMV_printf("Derived Spatial MVP & refbank [%d|%d]\n",
                       *cnt, warp ? cnt[1] : 0);
    const int lim = 1 + (ref.ref[0] >= 0 ? rf->frm_hdr->max_drl_bits :
                                            rf->frm_hdr->max_bvp_drl_bits);
    if (ref.ref[1] != -1 && *cnt < lim)
        add_derived(DB_ARGS(rf, "derived") &st, lim, 1);
    if (rf->seq_hdr->refmv_bank) {
        const int c = ref.ref[1] == -1 ? ((unsigned) ref.ref[0] <= 5U ? ref.ref[0] : 8) :
                      (!ref.ref[0] && ref.ref[1] < 2) ? 6 + ref.ref[1] : 8;
        const int sz = rt->bank.size[c], idx = rt->bank.idx[c];
        const int start = sz + idx - 1;
        for (int n = 0; n < sz && *cnt < lim; n++) {
            const int bank_idx = (start - n) & 3;
            if (c == 8 && rt->bank.ref[bank_idx].pair != ref.pair) continue;
            const union mv *const mv = rt->bank.mv[c][bank_idx];
            const int last = *cnt;
            RDB_ONLY(int did_check = 0);
            if (st.iter_cntr < 16) {
                for (int m = 0; m < last; m++)
                    if (mvstack[m].mv[0].n == mv[0].n &&
                        mvstack[m].mv[comp].n == mv[comp].n)
                    {
                        st.iter_cntr += m + 1;
                        DEBUG_REFMV_printf("insert_bank[%d/%d:%d]: skipping[%d] y=%d,x=%d,y2=%d,x2=%d\n",
                                           n, sz, st.iter_cntr,
                                           m, mv[0].y, mv[0].x, comp ? mv[1].y : 0,
                                           comp ? mv[1].x : 0);
                        goto end;
                    }
                RDB_ONLY(did_check = 1);
                st.iter_cntr += last;
            }
            int i;
            for (i = 0; i <= comp; i++) {
                const int rx = bx4 * 4 + apply_sign(abs(mv[i].x) >> 3, mv[i].x);
                const int ry = by4 * 4 + apply_sign(abs(mv[i].y) >> 3, mv[i].y);
                if (rx <= -bw4 * 4 || ry <= -bh4 * 4 ||
                    rx >= rf->iw8 * 8 || ry >= rf->ih8 * 8)
                {
                    break;
                }
            }
            if (i <= comp) continue;
            DEBUG_REFMV_printf("insert_bank[%d/%d:%d]: %s[%d] y=%d,x=%d,y2=%d,x2=%d,w=%d\n",
                               n, sz, st.iter_cntr, did_check ? "adding" : "tailing",
                               last, mv[0].y, mv[0].x, comp ? mv[1].y : 0,
                               comp ? mv[1].x : 0, 0);
            COPY2MV(mvstack[last].mv, mv);
            mvstack[last].weight = 0;
            if (ref.ref[1] >= 0)
                mvstack[last].cwp_idx = rt->bank.cwp_idx[c - 6][bank_idx];
            mvstack[last].y_off = mvstack[last].x_off = 0;
            *cnt = last + 1;
        end: {}
        }
    }
    if (ref.ref[1] == -1 && *cnt < lim)
        add_derived(DB_ARGS(rf, "derived") &st, lim, 0);

    for (int n = 0; n < cnt[0]; n++) {
        union mv *const mv = mvstack[n].mv;
        mv[0].y = iclip(mv[0].y, miny, maxy);
        mv[0].x = iclip(mv[0].x, minx, maxx);
        if (ref.ref[1] >= 0) {
            mv[1].y = iclip(mv[1].y, miny, maxy);
            mv[1].x = iclip(mv[1].x, minx, maxx);
        }
    }

    DEBUG_REFMV_printf("GMVs [%d|%d]\n", *cnt, warp ? cnt[1] : 0);
    if (*cnt < 6 && ref.ref[0] >= 0) {
        int last = *cnt;
        RDB_ONLY(int did_check = 0;)
        if (st.iter_cntr < 16) {
            for (int n = 0; n < last; n++)
                if (mvstack[n].mv[0].n == gmv[0].n &&
                    mvstack[n].mv[comp].n == gmv[comp].n)
                {
                    st.iter_cntr += n + 1;
                    DEBUG_REFMV_printf("gmv_add[%d]: skipping[%d] y=%d,x=%d,"
                                       "y2=%d,x2=%d from GMV\n",
                                       st.iter_cntr, n,
                                       gmv[0].y, gmv[0].x, gmv[1].y, gmv[1].x);
                    goto end_gmv;
                }
            RDB_ONLY(did_check = 1);
            st.iter_cntr += last;
        }
        COPY2MV(mvstack[last].mv, gmv);
        mvstack[last].weight = 0;
        mvstack[last].cwp_idx = 8;
        mvstack[last].y_off = mvstack[last].x_off = 0;
        DEBUG_REFMV_printf("gmv_add[%d]: %s[%d] y=%d,x=%d,y2=%d,x2=%d,w=%d from GMV\n",
                           st.iter_cntr, did_check ? "adding" : "tailing",
                           last, gmv[0].y, gmv[0].x, gmv[1].y, gmv[1].x, 0);
        *cnt = last + 1;
    end_gmv: {}

        if (imin(bw4, bh4) > 8) {
            DEBUG_REFMV_printf("Ext MVP candidates [%d|%d]\n",
                               *cnt, warp ? cnt[1] : 0);
            if (*cnt >= 2 && *cnt < 6) {
                static const struct { uint8_t y, x; } ext_mvp[] = {
                    { .y = 0, .x = 1 }, { .y = 1, .x = 0 },
                    { .y = 0, .x = 2 }, { .y = 2, .x = 0 },
                    { .y = 1, .x = 2 }, { .y = 2, .x = 1 },
                };
                for (int c = 0, n; c < 2; c++) {
                    for (n = c * 2; n < c * 4 + 2; n++) {
                        const int yidx = ext_mvp[n].y, xidx = ext_mvp[n].x;
                        st.dr[n].mv[0].y = mvstack[yidx].mv[0].y;
                        st.dr[n].mv[0].x = mvstack[xidx].mv[0].x;
                        if (ref.ref[1] >= 0) {
                            st.dr[n].mv[1].y = mvstack[yidx].mv[1].y;
                            st.dr[n].mv[1].x = mvstack[xidx].mv[1].x;
                        }
                        RDB_ONLY(st.dr[n].x_off = xidx;
                                 st.dr[n].y_off = yidx);
                    }
                    st.drvd_cnt = n;
                    if (*cnt == 2) break;
                }
                add_derived(DB_ARGS(rf, "insert_cand") &st, 6, ref.ref[1] >= 0);
            }
        }
    }

    if (warp && cnt[1] < 4) {
        assert((unsigned) ref.ref[0] < TIP_FRAME && ref.ref[1] == -1);

        DEBUG_REFMV_printf("Warp bank [%d|%d]\n", *cnt, cnt[1]);
        const int sz = rt->warp.size[ref.ref[0]];
        const int idx = rt->warp.idx[ref.ref[0]];
        const int start = sz + idx - 1;
        for (int n = 0; n < sz && cnt[1] < 4; n++) {
            const int32_t *const mat =
                rt->warp.mat[ref.ref[0]][(start - n) & 3];
            DEBUG_REFMV_printf("Bank[%d/%d]: [ %d, %d | %d, %d, %d, %d ]\n",
                               n, cnt[1], mat[0], mat[1], mat[2],
                               mat[3], mat[4], mat[5]);
            memcpy(warp[cnt[1]++], mat, sizeof(int32_t) * 6);
        }

        DEBUG_REFMV_printf("Warp gmv [%d|%d]\n", *cnt, cnt[1]);
        if (cnt[1] < 4) {
            const int32_t *const mat = rf->frm_hdr->gmv.m[ref.ref[0]].matrix;
            DEBUG_REFMV_printf("GMV[%d]: [ %d, %d | %d, %d, %d, %d ]\n",
                               cnt[1], mat[0], mat[1], mat[2],
                               mat[3], mat[4], mat[5]);
            memcpy(warp[cnt[1]++], mat, sizeof(int32_t) * 6);
        }

        DEBUG_REFMV_printf("Warp defaults [%d|%d]\n", *cnt, cnt[1]);
        for (int n = 0; n < 2; n++) {
            if (cnt[1] >= 4) break;
            const int32_t *const mat = dav2d_default_wm_params.matrix;
            DEBUG_REFMV_printf("Defaults[%d]: [ %d, %d | %d, %d, %d, %d ]\n",
                               cnt[1], mat[0], mat[1], mat[2],
                               mat[3], mat[4], mat[5]);
            memcpy(warp[cnt[1]++], mat, sizeof(int32_t) * 6);
#undef add_matrix
        }
    }
    assert(*cnt <= 6);

    // default intrabc refs
    int n_refmvs = *cnt;
    if (ref.ref[0] == -1) {
        DEBUG_REFMV_printf("Intrabc defaults [%d|%d]\n", *cnt, warp ? cnt[1] : 0);

        if (n_refmvs < rt->rf->frm_hdr->max_bvp_drl_bits + 1) {
            const int sbsz = 64 << rt->rf->frm_hdr->sbsz;
            mvstack[n_refmvs].mv[0].x = 0;
            mvstack[n_refmvs].mv[0].y = -(sbsz * 8);
            mvstack[n_refmvs].weight = 0;
            *cnt = ++n_refmvs;
            if (n_refmvs < rt->rf->frm_hdr->max_bvp_drl_bits + 1) {
                mvstack[n_refmvs].mv[0].x = -(8 * (sbsz + 256));
                mvstack[n_refmvs].mv[0].y = 0;
                mvstack[n_refmvs].weight = 0;
                *cnt = ++n_refmvs;
                if (n_refmvs < rt->rf->frm_hdr->max_bvp_drl_bits + 1) {
                    mvstack[n_refmvs].mv[0].x = 0;
                    mvstack[n_refmvs].mv[0].y = -(bh4 * 32);
                    mvstack[n_refmvs].weight = 0;
                    *cnt = ++n_refmvs;
                    if (n_refmvs < rt->rf->frm_hdr->max_bvp_drl_bits + 1) {
                        mvstack[n_refmvs].mv[0].x = -(bw4 * 32);
                        mvstack[n_refmvs].mv[0].y = 0;
                        mvstack[n_refmvs].weight = 0;
                        *cnt = ++n_refmvs;
                    }
                }
            }
        }
    }

    for (int n = *cnt; n < 6; n++) {
        ZERO2MV(&mvstack[n].mv);
        mvstack[n].weight = 0;
        mvstack[n].cwp_idx = 8;
        mvstack[n].x_off = 0;
        mvstack[n].y_off = 0;
    }

    DEBUG_REFMV_printf("Final [%d|%d]\n", *cnt, warp ? cnt[1] : 0);
#undef is_coded
}

void dav2d_refmvs_tile_sbrow_init(refmvs_tile *const rt,
                                  const refmvs_frame *const rf,
                                  const int tile_col_start4, const int tile_col_end4,
                                  const int tile_row_start4, const int tile_row_end4,
                                  const int sby, int tile_row_idx)
{
    if (!rf->have_threading) tile_row_idx = 0;
    const ptrdiff_t off1 = rf->rp_stride * tile_row_idx;
    const int sbsz8 = rf->sbsz >> 1;
    const ptrdiff_t off2 = sbsz8 * off1;
    const ptrdiff_t off3 = rf->have_frame_threading ? (sby * sbsz8) * rf->rp_stride :
                           (sbsz8 + 2) * off1 + 2 * rf->rp_stride;
    rt->rp_proj = &rf->rp_proj[off3 >> 5];
    for (int n = 0; n < rf->n_refs; n++)
        rt->rp_traj[n] = &rf->rp_traj[n][off2];
    rt->ra = &rf->ra[off1];
    rt->rf = rf;
    rt->tile_row.start = tile_row_start4;
    rt->tile_row.end = imin(tile_row_end4, rf->ih4);
    rt->tile_col.start = tile_col_start4;
    rt->tile_col.end = imin(tile_col_end4, rf->iw4);
    memset(rt->bank.size, 0, sizeof(rt->bank.size));
    memset(rt->bank.idx, 0, sizeof(rt->bank.idx));
    memset(rt->warp.size, 0, sizeof(rt->warp.size));
    memset(rt->warp.idx, 0, sizeof(rt->warp.idx));
}

void dav2d_refmvs_bank_update(refmvs_tile *const rt, const enum BlockSize bs,
                              const int by4, const int bx4)
{
    const refmvs_frame *const rf = rt->rf;
    const int bsh = 1 + rf->frm_hdr->sbsz, bsz = 1 << bsh;
    if (!((by4 | bx4) & (rf->sbsz - 1))) {
        const uint8_t *const b_dim = dav2d_block_dimensions[bs];
        const int w = imax(1, b_dim[0] >> bsh) * imax(1, b_dim[1] >> bsh);
        rt->bank.hits[1] = 0;
        rt->bank.avail = imax(w, 4);
        DEBUG_REFMV_printf("Resetting refbank: remain=%d|hits=%d|%d\n",
                           rt->bank.avail, rt->bank.hits[1], rt->bank.hits[0]);
    } else if (!((by4 | bx4) & (bsz - 1))) {
        const uint8_t *const b_dim = dav2d_block_dimensions[bs];
        const int w = imax(1, b_dim[0] >> bsh) * imax(1, b_dim[1] >> bsh);
        rt->bank.hits[1] = 0;
        rt->bank.avail += w;
        DEBUG_REFMV_printf("Updating refbank availability: remain=%d|hits=%d|%d\n",
                           rt->bank.avail, rt->bank.hits[1], rt->bank.hits[0]);
    }
}

#if DEBUG_BLOCK_INFO && DEBUG_REFMV
static void debug_warpbank(const refmvs_tile *const rt, const int ref,
                           const int by4, const int bx4)
{
    const refmvs_frame *const rf = rt->rf;
    const int sz = rt->warp.size[ref], idx = rt->warp.idx[ref];
    const int start = idx + sz - 1;
    for (int n = 0; n < sz; n++) {
        const int32_t *const m = rt->warp.mat[ref][(start - n) & 3];
        DEBUG_REFMV_printf("refbank[%d/%d,r=%d]: %d,%d,%d,%d,%d,%d\n",
                           n, sz, ref, m[0], m[1], m[2], m[3], m[4], m[5]);
    }
}
#else
#define debug_warpbank(...)
#endif

int dav2d_refmvs_warp_add(refmvs_tile *const rt,
                          const int32_t *const matrix,
                          DB_ONLY(const int by4, const int bx4)
                          const int ref)
{
    RDB_ONLY(const refmvs_frame *const rf = rt->rf);
    if (rt->warp.hits >= 64) {
        DEBUG_REFMV_printf("warprefbank: ignoring further action, hits=%d\n",
                           rt->warp.hits);
        return -1;
    }
    rt->warp.hits++;
    const int sz = rt->warp.size[ref], idx = rt->warp.idx[ref];
    int n;
    for (n = 0; n < sz; n++) {
        const int32_t *const m = &rt->warp.mat[ref][(idx + n) & 3][2];
        if (!memcmp(m, &matrix[2], sizeof(int32_t) * 4))
            break;
    }
    if (n < sz) {
        const int to = sz == 4 ? (idx - 1) & 3 : sz - 1, from = (idx + n) & 3;
        DEBUG_REFMV_printf("warprefbank: reordering %d to %d [%d,%d,%d,%d,%d,%d]\n",
                           from, to,
                           matrix[0], matrix[1], matrix[2],
                           matrix[3], matrix[4], matrix[5]);
        if (from != to) {
            int32_t bak[6];
            memcpy(bak, rt->warp.mat[ref][from], sizeof(int32_t) * 6);
            for (int n1 = from, n2 = (n1 + 1) & 3; n1 != to;
                 n1 = n2, n2 = (n2 + 1) & 3)
            {
                memcpy(rt->warp.mat[ref][n1], rt->warp.mat[ref][n2],
                       sizeof(int32_t) * 6);
            }
            memcpy(rt->warp.mat[ref][to], bak, sizeof(int32_t) * 6);
        }
        debug_warpbank(rt, ref, by4, bx4);
        return 0;
    }
    const int tgt = sz == 4 ? rt->warp.idx[ref]++ & 3 : rt->warp.size[ref]++;
    memcpy(rt->warp.mat[ref][tgt], matrix, sizeof(int32_t) * 6);
    DEBUG_REFMV_printf("warprefbank: adding at %d|%d [%d,%d,%d,%d,%d,%d]\n",
                       rt->warp.size[ref], rt->warp.idx[ref],
                       matrix[0], matrix[1], matrix[2],
                       matrix[3], matrix[4], matrix[5]);
    debug_warpbank(rt, ref, by4, bx4);
    return 0;
}

#if DEBUG_BLOCK_INFO && DEBUG_REFMV
static void debug_refbank(const refmvs_tile *const rt, const int c,
                          const int by4, const int bx4)
{
    const refmvs_frame *const rf = rt->rf;
    const int sz = rt->bank.size[c], idx = rt->bank.idx[c];
    const int start = idx + sz - 1;
    for (int n = 0; n < sz; n++) {
        const int idx = (start - n) & 3;
        const union refpair ref = rt->bank.ref[idx];
        const int comp = c - 6U < 2U || (c == 8 && ref.ref[1] != -1);
        DEBUG_REFMV_printf("refbank[%d/%d,c=%d]: mv=y:%d,x:%d,y2=%d,x2=%d,r=%d,%d\n",
                           n, sz, c,
                           rt->bank.mv[c][idx][0].y,
                           rt->bank.mv[c][idx][0].x,
                           comp ? rt->bank.mv[c][idx][1].y : 0,
                           comp ? rt->bank.mv[c][idx][1].x : 0,
                           c < 6 ? c : c < 8 ? 0 : ref.ref[0],
                           c < 6 ? -1 : c < 8 ? c - 6 : ref.ref[1]);
    }
}
#else
#define debug_refbank(...)
#endif

static void refmvs_bank_add(refmvs_tile *const rt,
                            DB_ONLY(const int by4, const int bx4)
                            const union refpair ref, const union mv mv[2],
                            const int cwp_idx)
{
    RDB_ONLY(const refmvs_frame *const rf = rt->rf);

    rt->bank.hits[0]++;

    const int c = ref.ref[1] == -1 ? ((unsigned) ref.ref[0] <= 5U ? ref.ref[0] : 8) :
                  (!ref.ref[0] && ref.ref[1] <= 1) ? 6 + ref.ref[1] : 8;
    const int sz = rt->bank.size[c], idx = rt->bank.idx[c];
    const int comp = ref.ref[1] != -1;
    int n;
    for (n = 0; n < sz; n++) {
        const int i = (idx + n) & 3;
        if ((c < 8 || ref.pair == rt->bank.ref[i].pair) &&
            mv[0].n == rt->bank.mv[c][i][0].n &&
            mv[comp].n == rt->bank.mv[c][i][comp].n)
        {
            break;
        }
    }
    if (n < sz) {
        const int to = sz == 4 ? (idx - 1) & 3 : sz - 1, from = (idx + n) & 3;
        DEBUG_REFMV_printf("Moving refbank entry %d to tail %d | remain=%d|hits=%d|%d\n",
                           from, to,
                           rt->bank.avail,
                           rt->bank.hits[1],
                           rt->bank.hits[0]);
        if (from != to) {
            union mv mv_bak[2];
            COPY2MV(mv_bak, rt->bank.mv[c][from]);
            union refpair ref_bak = rt->bank.ref[from];
            const int cwp_idx = rt->bank.cwp_idx[imax(0, c - 6)][from];
            for (int n1 = from, n2 = (n1 + 1) & 3; n1 != to;
                 n1 = n2, n2 = (n2 + 1) & 3)
            {
                COPY2MV(rt->bank.mv[c][n1], rt->bank.mv[c][n2]);
                if (c == 8)
                    rt->bank.ref[n1] = rt->bank.ref[n2];
                if (c >= 6)
                    rt->bank.cwp_idx[c - 6][n1] = rt->bank.cwp_idx[c - 6][n2];
            }
            COPY2MV(rt->bank.mv[c][to], mv_bak);
            if (c == 8)
                rt->bank.ref[to] = ref_bak;
            if (c >= 6)
                rt->bank.cwp_idx[c - 6][to] = cwp_idx;
        }
        debug_refbank(rt, c, by4, bx4);
        return;
    }

    const int tgt = sz == 4 ? rt->bank.idx[c]++ & 3 : rt->bank.size[c]++;
    COPY2MV(rt->bank.mv[c][tgt], mv);
    if (c == 8)
        rt->bank.ref[tgt] = ref;
    if (ref.ref[1] != -1)
        rt->bank.cwp_idx[c - 6][tgt] = cwp_idx;
    DEBUG_REFMV_printf("Adding new refbank entry in %d | remain=%d|hits=%d|%d\n",
                       tgt, rt->bank.avail, rt->bank.hits[1], rt->bank.hits[0]);
    debug_refbank(rt, c, by4, bx4);
}

void dav2d_refmvs_bank_add(refmvs_tile *const rt, const enum BlockSize bs,
                           const int by4, const int bx4, const Av2Block *const b)
{
    RDB_ONLY(const refmvs_frame *const rf = rt->rf);

    assert(rt->rf->seq_hdr->refmv_bank);
    assert(!b->intra || b->intrabc);
    dav2d_refmvs_bank_update(rt, bs, by4, bx4);
    if (rt->bank.hits[0] >= 64 ||
        rt->bank.hits[1] >= 16 ||
        !rt->bank.avail)
    {
        DEBUG_REFMV_printf("Refbank is full: remain=%d|hits=%d|%d\n",
                           rt->bank.avail,
                           rt->bank.hits[1],
                           rt->bank.hits[0]);
        return;
    }
    rt->bank.hits[1]++;
    rt->bank.avail--;
    refmvs_bank_add(rt, DB_ONLY(by4, bx4) b->ref, b->mv,
                    b->ref.ref[1] == -1 ? 0 : b->cwp_idx);
}

void dav2d_refmvs_reset_sb(refmvs_tile *const rt, const int by, const int bx) {
    const refmvs_frame *const rf = rt->rf;
    if (rf->seq_hdr->refmv_bank) {
        rt->bank.hits[0] = 0;
        rt->bank.hits[1] = 0;
        rt->bank.avail = 0;
    }

    rt->warp.hits = 0;

    if (by == rt->tile_row.start || IS_KEY_OR_INTRA(rf->frm_hdr) ||
        rf->frm_hdr->tip.frame_mode == DAV2D_TIP_FRAME_AS_OUTPUT)
    {
        return;
    }

    const int end_x4 = imin(bx + rf->sbsz, rt->tile_col.end);
    for (int x = bx, sz4, hits = 0; x < end_x4; x += sz4) {
        const refmvs_block *const r = &rt->ra[x >> 1];
        sz4 = dav2d_block_dimensions[r->bs][0];
        if (r->mv[0].n == INVALID_MV) continue;
        if (rf->seq_hdr->refmv_bank) {
            union refpair ref = r->ref;
            refmvs_bank_add(rt, DB_ONLY(by, x) ref,
                            r->mf & 2 ? r->lmv : r->mv, r->mf >> 2);
        }
        if (r->mf & 2)
            dav2d_refmvs_warp_add(rt, r->m, DB_ONLY(by, x) r->ref.ref[0]);
        if (++hits == 4) break;
    }
}

static inline int dequantize_mv_comp(const int v) {
    const unsigned absv = abs(v);
    assert(v < 0x80);
    const int nbits = (absv >> 4) - (absv >= 16);
    const int res = (absv - nbits * 16) << nbits;
    return v < 0 ? -res : res;
}

static inline union tmv dequantize_mv(const union qmv mv) {
    if (mv.n == INVALID_TRAJ) return (union tmv) { .n = INVALID_TMV };
    return (union tmv) {
        .y = dequantize_mv_comp(mv.y),
        .x = dequantize_mv_comp(mv.x),
    };
}

static void tip_projection_c(refmvs_sngl_mv_block *const rp_proj,
                             const ptrdiff_t stride, const int col_start8,
                             const int col_end8, const int h8,
                             const int tmvp_sample_step, const int tip_delta)
{
    assert(tmvp_sample_step == 1 || tmvp_sample_step == 2);
    const int mfmv_sbsz8 = 8 * tmvp_sample_step;
    for (int sx = col_start8; sx < col_end8; sx += mfmv_sbsz8) {
        const int xend = imin(col_end8 - sx, mfmv_sbsz8);
        refmvs_sngl_mv_block *rp_proj_line = rp_proj;
        for (int y = 0; y < h8; y += tmvp_sample_step) {
            refmvs_sngl_mv_block *const rp_proj_ptr = &rp_proj_line[sx >> 5];
            const int bx8 = sx & 31;
            for (int x = 0; x < xend; x += tmvp_sample_step) {
                const ptrdiff_t pos = bx8 + x;
                const union tmv mv = rp_proj_ptr->mv[pos];
                const int ref_delta = rp_proj_ptr->refdist[pos];
                rp_proj_ptr->refdist[pos] = tip_delta;
                if (mv.n == INVALID_TMV) continue;
                rp_proj_ptr->mv[pos] = tmv2_projection(mv, tip_delta, ref_delta);
            }
            rp_proj_line += tmvp_sample_step * stride >> 5;
        }
    }
}

static void tip_fill_holes_c(refmvs_sngl_mv_block *const rp_proj,
                             const ptrdiff_t stride,
                             const int col_start8, const int col_end8,
                             const int h8, const int tmvp_sample_step)
{
    assert(tmvp_sample_step == 1 || tmvp_sample_step == 2);
    const int mfmv_sbsz8 = 8 * tmvp_sample_step;
    for (int sx = col_start8; sx < col_end8; sx += mfmv_sbsz8) {
        const int xend = imin(col_end8 - sx, mfmv_sbsz8);
        refmvs_sngl_mv_block *rp_proj_line = rp_proj;
        for (int y = 0; y < h8; y += tmvp_sample_step) {
            const int ystart = y & ~(mfmv_sbsz8 - 1);
            const int yend = imin(ystart + mfmv_sbsz8, h8);
            refmvs_sngl_mv_block *const rp_proj_ptr = &rp_proj_line[sx >> 5];
            const int bx8 = sx & 31;
            for (int x = 0; x < xend; x += tmvp_sample_step) {
                const ptrdiff_t pos = bx8 + x;
                const union tmv mv = rp_proj_ptr->mv[pos];
                if (mv.n == INVALID_TMV) continue;
#define copy(dx, dy) do { \
                if (rp_proj_ptr[dy * stride >> 5].mv[pos + dx].n == INVALID_TMV) { \
                    rp_proj_ptr[dy * stride >> 5].mv[pos + dx] = mv; \
                } \
            } while (0)
                if (x - tmvp_sample_step >= 0)
                    copy(-tmvp_sample_step, 0);
                if (x + tmvp_sample_step < xend)
                    copy(+tmvp_sample_step, 0);
                if (y - tmvp_sample_step >= ystart)
                    copy(0, -tmvp_sample_step);
                if (y + tmvp_sample_step < yend)
                    copy(0, +tmvp_sample_step);
#undef copy
            }
            rp_proj_line += tmvp_sample_step * stride >> 5;
        }
    }
}

static void tip_smoothen_c(refmvs_sngl_mv_block *const rp_proj,
                           const ptrdiff_t stride,
                           const int col_start8, const int col_end8,
                           const int h8, const int tmvp_sample_step)
{
    assert(tmvp_sample_step == 1 || tmvp_sample_step == 2);
    const int mfmv_sbsz8 = 8 * tmvp_sample_step;
    static const unsigned idiv[] = {
        65536, 32768, 21845, 16384, 13107
    };
    union tmv mv_line[32];
    for (int sx = col_start8; sx < col_end8; sx += mfmv_sbsz8) {
        const int xend = imin(col_end8 - sx, mfmv_sbsz8);
        refmvs_sngl_mv_block *rp_proj_line = rp_proj, *rp_proj_line_prev;
        int first_line = 1, y;
        for (y = 0; y < h8; y += tmvp_sample_step, first_line = 0) {
            const int ystart = y & ~(mfmv_sbsz8 - 1);
            const int yend = imin(ystart + mfmv_sbsz8, h8);
            refmvs_sngl_mv_block *const rp_proj_ptr = &rp_proj_line[sx >> 5];
            const int bx8 = sx & 31;
            for (int x = 0; x < xend; x += tmvp_sample_step) {
                const ptrdiff_t pos = bx8 + x;
                int sum_x = 0, sum_y = 0, sum_n = 0;
#define add(dx, dy) do { \
                if (rp_proj_ptr[dy * stride >> 5].mv[pos + dx].n != INVALID_TMV) { \
                    sum_x += rp_proj_ptr[dy * stride >> 5].mv[pos + dx].x; \
                    sum_y += rp_proj_ptr[dy * stride >> 5].mv[pos + dx].y; \
                    sum_n++; \
                } \
            } while (0)
                add(0, 0);
                if (x - tmvp_sample_step >= 0)
                    add(-tmvp_sample_step, 0);
                if (x + tmvp_sample_step < xend)
                    add(+tmvp_sample_step, 0);
                if (y - tmvp_sample_step >= ystart)
                    add(0, -tmvp_sample_step);
                if (y + tmvp_sample_step < yend)
                    add(0, +tmvp_sample_step);
#undef add
                if (!first_line) {
                    rp_proj_line_prev[sx >> 5].mv[pos] = mv_line[x];
                }
                if (sum_n) {
                    mv_line[x].y = (sum_y * idiv[sum_n - 1] +
                                    0x8000 - (sum_y < 0)) >> 16;
                    mv_line[x].x = (sum_x * idiv[sum_n - 1] +
                                    0x8000 - (sum_x < 0)) >> 16;
                } else {
                    mv_line[x].n = INVALID_TMV;
                }
            }
            rp_proj_line_prev = rp_proj_line;
            rp_proj_line += tmvp_sample_step * stride >> 5;
        }
        refmvs_sngl_mv_block *const rp_proj_ptr = &rp_proj_line_prev[sx >> 5];
        const int bx8 = sx & 31;
        for (int x = 0; x < xend; x += tmvp_sample_step) {
            const ptrdiff_t pos = bx8 + x;
            rp_proj_ptr->mv[pos] = mv_line[x];
        }
    }
}

static void fill_gap_proj_c(refmvs_sngl_mv_block *const rp_proj,
                            const ptrdiff_t stride,
                            const int col_start8, const int col_end8,
                            const int h8)
{
    const int mfmv_sbsz8 = 16;
    for (int sx = col_start8; sx < col_end8; sx += mfmv_sbsz8) {
        const int xend = imin(col_end8 - sx, mfmv_sbsz8);
        refmvs_sngl_mv_block *rp_proj_line = rp_proj;
        for (int y = 0; y < h8; y += 2) {
            const int ystart = y & ~(mfmv_sbsz8 - 1);
            const int yend = imin(ystart + mfmv_sbsz8, h8);
            refmvs_sngl_mv_block *const rp_proj_ptr = &rp_proj_line[sx >> 5];
            const int bx8 = sx & 31;
            for (int x = 0; x < xend; x += 2) {
                const ptrdiff_t pos = bx8 + x;
                const union tmv mv = rp_proj_ptr->mv[pos];
                if (mv.n == INVALID_TMV) {
                    rp_proj_ptr->mv[pos + 1].n =
                    rp_proj_ptr[1 * stride >> 5].mv[pos].n =
                    rp_proj_ptr[1 * stride >> 5].mv[pos + 1].n = INVALID_TMV;
                    continue;
                }
                int mvy = mv.y, mvx = mv.x, sum_y = mvy, sum_x = mvx, sum_n = 1;
                int ref_off = rp_proj_ptr->refdist[pos];

                // right
                const int have_right = x + 2 < xend;
                if (have_right && rp_proj_ptr->mv[pos + 2].n != INVALID_TMV) {
                    const int right_ref_off = rp_proj_ptr->refdist[pos + 2];
                    const union tmv right_mv =
                        tmv2_projection(rp_proj_ptr->mv[pos + 2],
                                        ref_off, right_ref_off);
                    sum_x += right_mv.x;
                    sum_y += right_mv.y;
                    rp_proj_ptr->mv[pos + 1].y = (sum_y + (sum_y > 0)) >> 1;
                    rp_proj_ptr->mv[pos + 1].x = (sum_x + (sum_x > 0)) >> 1;
                    rp_proj_ptr->refdist[pos + 1] = ref_off;
                    sum_n++;
                } else {
                    rp_proj_ptr->mv[pos + 1] = mv;
                    rp_proj_ptr->refdist[pos + 1] = ref_off;
                }

                // bottom
                const int have_bottom = y + 2 < yend;
                if (have_bottom && rp_proj_ptr[2 * stride >> 5].mv[pos].n != INVALID_TMV) {
                    const int bottom_ref_off = rp_proj_ptr[2 * stride >> 5].refdist[pos];
                    const union tmv bottom_mv =
                        tmv2_projection(rp_proj_ptr[2 * stride >> 5].mv[pos],
                                        ref_off, bottom_ref_off);
                    sum_x += bottom_mv.x;
                    const int mx = mvx + bottom_mv.x;
                    sum_y += bottom_mv.y;
                    const int my = mvy + bottom_mv.y;
                    rp_proj_ptr[1 * stride >> 5].mv[pos].y = (my + (my > 0)) >> 1;
                    rp_proj_ptr[1 * stride >> 5].mv[pos].x = (mx + (mx > 0)) >> 1;
                    rp_proj_ptr[1 * stride >> 5].refdist[pos] = ref_off;
                    sum_n++;
                } else {
                    rp_proj_ptr[1 * stride >> 5].mv[pos] = mv;
                    rp_proj_ptr[1 * stride >> 5].refdist[pos] = ref_off;
                }

                // bottom/right
                if (have_right && have_bottom) {
                    union tmv bottom_right_mv = rp_proj_ptr[2 * stride >> 5].mv[pos + 2];
                    if (bottom_right_mv.n != INVALID_TMV) {
                        const int bottom_right_ref_off =
                            rp_proj_ptr[2 * stride >> 5].refdist[pos + 2];
                        bottom_right_mv = tmv2_projection(bottom_right_mv, ref_off,
                                                          bottom_right_ref_off);
                        sum_x += bottom_right_mv.x;
                        sum_y += bottom_right_mv.y;
                        sum_n++;
                    }
                }
                union tmv *const dst_mv = &rp_proj_ptr[1 * stride >> 5].mv[pos + 1];
                switch (sum_n) {
                default: dav2d_unreachable();
                case 1:
                    *dst_mv = mv;
                    break;
                case 2:
                    dst_mv->y = (sum_y + (sum_y > 0)) >> 1;
                    dst_mv->x = (sum_x + (sum_x > 0)) >> 1;
                    break;
                case 3:
                    dst_mv->y = (sum_y * 85 + 128 - (sum_y < 0)) >> 8;
                    dst_mv->x = (sum_x * 85 + 128 - (sum_x < 0)) >> 8;
                    break;
                case 4:
                    dst_mv->y = (sum_y + 1 + (sum_y > 0)) >> 2;
                    dst_mv->x = (sum_x + 1 + (sum_x > 0)) >> 2;
                    break;
                }
                rp_proj_ptr[1 * stride >> 5].refdist[pos + 1] = ref_off;
            }
            rp_proj_line += 2 * stride >> 5;
        }
    }
}

static void fill_gap_traj_c(union tmv *const rp_traj, const ptrdiff_t stride,
                            const int col_start8, const int col_end8,
                            const int h8)
{
    const int mfmv_sbsz8 = 16;
    for (int sx = col_start8; sx < col_end8; sx += mfmv_sbsz8) {
        const int xend = imin(col_end8, sx + mfmv_sbsz8);
        ptrdiff_t pos_base = 0;
        for (int y = 0; y < h8; y += 2) {
            const int ystart = y & ~(mfmv_sbsz8 - 1);
            const int yend = imin(ystart + mfmv_sbsz8, h8);
            for (int x = sx; x < xend; x += 2) {
                const ptrdiff_t pos = pos_base + x;
                const union tmv mv = rp_traj[pos];
                if (mv.n == INVALID_TMV) {
                    rp_traj[pos + stride].n =
                    rp_traj[pos + 1].n =
                    rp_traj[pos + 1 + stride].n = INVALID_TMV;
                    continue;
                }
                int mvy = mv.y, mvx = mv.x, sum_y = mvy, sum_x = mvx, sum_n = 1;

                // bottom
                const int have_bottom = y + 2 < yend;
                if (have_bottom && rp_traj[pos + 2 * stride].n != INVALID_TMV) {
                    const union tmv bottom_mv = rp_traj[pos + 2 * stride];
                    sum_x += bottom_mv.x;
                    sum_y += bottom_mv.y;
                    rp_traj[pos + stride].y = (sum_y + (sum_y > 0)) >> 1;
                    rp_traj[pos + stride].x = (sum_x + (sum_x > 0)) >> 1;
                    sum_n++;
                } else {
                    rp_traj[pos + stride] = mv;
                }

                // right
                const int have_right = x + 2 < xend;
                if (have_right && rp_traj[pos + 2].n != INVALID_TMV) {
                    const union tmv right_mv = rp_traj[pos + 2];
                    sum_x += right_mv.x;
                    const int mx = mvx + right_mv.x;
                    sum_y += right_mv.y;
                    const int my = mvy + right_mv.y;
                    rp_traj[pos + 1].y = (my + (my > 0)) >> 1;
                    rp_traj[pos + 1].x = (mx + (mx > 0)) >> 1;
                    sum_n++;
                } else {
                    rp_traj[pos + 1] = mv;
                }

                // bottom/right
                if (have_right && have_bottom) {
                    const union tmv bottom_right_mv = rp_traj[pos + 2 * (1 + stride)];
                    if (bottom_right_mv.n != INVALID_TMV) {
                        sum_x += bottom_right_mv.x;
                        sum_y += bottom_right_mv.y;
                        sum_n++;
                    }
                }
                switch (sum_n) {
                default: dav2d_unreachable();
                case 1:
                    rp_traj[pos + 1 + stride] = mv;
                    break;
                case 2:
                    rp_traj[pos + 1 + stride].y = (sum_y + (sum_y > 0)) >> 1;
                    rp_traj[pos + 1 + stride].x = (sum_x + (sum_x > 0)) >> 1;
                    break;
                case 3:
                    rp_traj[pos + 1 + stride].y = (sum_y * 85 + 128 - (sum_y < 0)) >> 8;
                    rp_traj[pos + 1 + stride].x = (sum_x * 85 + 128 - (sum_x < 0)) >> 8;
                    break;
                case 4:
                    rp_traj[pos + 1 + stride].y = (sum_y + 1 + (sum_y > 0)) >> 2;
                    rp_traj[pos + 1 + stride].x = (sum_x + 1 + (sum_x > 0)) >> 2;
                    break;
                }
            }
            pos_base += 2 * stride;
        }
    }
}

static void check_traj_intersect(const refmvs_frame *const rf,
                                 union tmv *rp_traj[7],
                                 refmvs_traj_map *map[3][7],
                                 const int ref1 /* src */,
                                 const int ref2 /* dst */,
                                 const int y, const int x,
                                 const union tmv mv_in,
                                 const int col_start8_shifted,
                                 const int col_end8_shifted)
{
    assert(ref2 != -1);
    assert(ref1 != ref2);
    const unsigned sbsz8 = rf->sbsz >> 1;
    const int mfmv_sbsz8 = rf->mfmv_sbsz8;
    const int mfmv_edge = rf->mfmv_edge;
    const int shift = rf->mfmv_k_shift, mask = ~(rf->frm_hdr->tmvp_sample_step - 1);
    const ptrdiff_t stride = rf->rp_stride;
    const ptrdiff_t pos = (y & (sbsz8 - 1)) * stride + x;
    const int min_k = imax(-1, col_start8_shifted - (x >> shift));
    const int max_k = imin(+1, col_end8_shifted - (x >> shift));
    for (int k = min_k + 1; k <= max_k + 1; k++) {
        refmvs_traj_map *const map1 = &map[k][ref1][pos];
        if (map1->n == INVALID_TRAJ) continue;
        const int x1 = x + map1->x;
        assert((x1 >> shift) - (x >> shift) + 1 == k);
        const int x_sb_align = x1 & ~(mfmv_sbsz8 - 1);
        const int x_proj_start = imax(x_sb_align - mfmv_edge, 0);
        const int x_proj_end =
            imin(x_sb_align + mfmv_sbsz8 + rf->mfmv_edge, rf->iw8);
        assert(x >= x_proj_start && x < x_proj_end);
        const int y1 = y + map1->y;
        const int y_proj_start = y1 & ~(mfmv_sbsz8 - 1);
        const int y_proj_end = imin(y_proj_start + mfmv_sbsz8, rf->ih8);
        assert(y >= y_proj_start && y < y_proj_end);
        const ptrdiff_t pos1 = (y1 & (sbsz8 - 1)) * stride + x1;
        union tmv *const mv_dst = &rp_traj[ref2][pos1];
        if (mv_dst->n != INVALID_TMV) continue;
        const union tmv *const mv_src = &rp_traj[ref1][pos1];
        const int py = mv_dst->y = iclip(mv_src->y + mv_in.y, -2047, 2047);
        const int px = mv_dst->x = iclip(mv_src->x + mv_in.x, -2047, 2047);
        int y2 = y1 + apply_sign(abs(py) >> 6, py);
        int x2 = x1 + apply_sign(abs(px) >> 6, px);
        if (x2 < x_proj_start || x2 >= x_proj_end) continue;
        if (y2 < y_proj_start || y2 >= y_proj_end) continue;
        y2 &= mask;
        x2 &= mask;
        const ptrdiff_t pos2 = (y2 & (sbsz8 - 1)) * stride + x2;
        const int k2 = (x1 >> shift) - (x2 >> shift);
        assert(k2 >= -1 && k2 <= +1);
        refmvs_traj_map *const map2 = &map[k2 + 1][ref2][pos2];
        map2->y = y1 - y2;
        map2->x = x1 - x2;
    }

    int y1 = y + apply_sign(abs(mv_in.y) >> 6, mv_in.y);
    int x1 = x + apply_sign(abs(mv_in.x) >> 6, mv_in.x);
    if (imin(y1, x1) < 0 || y1 >= rf->ih8 || x1 >= rf->iw8) return;
    if ((y1 ^ y) & ~(mfmv_sbsz8 - 1)) return;
    y1 &= mask;
    x1 &= mask;
    const int min_k1 = imax(-1, col_start8_shifted - (x1 >> shift));
    const int max_k1 = imin(+1, col_end8_shifted - (x1 >> shift));
    for (int k = min_k1 + 1; k <= max_k1 + 1; k++) {
        const ptrdiff_t pos1 = (y1 & (sbsz8 - 1)) * stride + x1;
        refmvs_traj_map *const map1 = &map[k][ref2][pos1];
        if (map1->n == INVALID_TRAJ) continue;
        const int x2 = x1 + map1->x;
        assert((x2 >> shift) - (x1 >> shift) + 1 == k);
        const int y2 = y1 + map1->y;
        const ptrdiff_t pos2 = (y2 & (sbsz8 - 1)) * stride + x2;
        union tmv *const mv_dst = &rp_traj[ref1][pos2];
        if (mv_dst->n != INVALID_TMV) continue;
        const int x_sb_align = x2 & ~(mfmv_sbsz8 - 1);
        const int x_proj_start = imax(x_sb_align - mfmv_edge, 0);
        const int x_proj_end =
            imin(x_sb_align + mfmv_sbsz8 + rf->mfmv_edge, rf->iw8);
        assert(x1 >= x_proj_start && x1 < x_proj_end);
        if (x < x_proj_start || x >= x_proj_end) continue;
        const int y_proj_start = y2 & ~(mfmv_sbsz8 - 1);
        const int y_proj_end = imin(y_proj_start + mfmv_sbsz8, rf->ih8);
        assert(y1 >= y_proj_start && y1 < y_proj_end);
        assert(y >= y_proj_start && y < y_proj_end);
        const union tmv *const mv_src = &rp_traj[ref2][pos2];
        const int py = mv_dst->y = iclip(mv_src->y - mv_in.y, -0xffff, 0xffff);
        const int px = mv_dst->x = iclip(mv_src->x - mv_in.x, -0xffff, 0xffff);
        int y3 = y2 + apply_sign(abs(py) >> 6, py);
        int x3 = x2 + apply_sign(abs(px) >> 6, px);
        if (x3 < x_proj_start || x3 >= x_proj_end) continue;
        if (y3 < y_proj_start || y3 >= y_proj_end) continue;
        y3 &= mask;
        x3 &= mask;
        const ptrdiff_t pos3 = (y3 & (sbsz8 - 1)) * stride + x3;
        const int k3 = (x2 >> shift) - (x3 >> shift);
        assert(k3 >= -1 && k3 <= +1);
        refmvs_traj_map *const map2 = &map[k3 + 1][ref1][pos3];
        map2->y = y2 - y3;
        map2->x = x2 - x3;
    }
}

static void load_tmvs_refs_c(const refmvs_frame *const rf,
                             refmvs_sngl_mv_block *rp_proj,
                             const ptrdiff_t stride, union tmv *rp_traj[7],
                             refmvs_traj_map *rp_map[3][7],
                             const int col_start8, const int col_end8,
                             const int row_start8, int row_end8,
                             const int sample_step)
{
    const int mfmv_edge = rf->mfmv_edge;
    const int col_start8i = imax(col_start8 - mfmv_edge, 0);
    const int col_end8i = imin(col_end8 + mfmv_edge, rf->iw8);
    const int shift = rf->mfmv_k_shift, mask = ~(sample_step - 1);
    const int col_start8_shifted = col_start8 >> shift;
    const int col_end8_shifted = (col_end8 - 1) >> shift;

    assert(sample_step == 1 || sample_step == 2);
    const int mfmv_sbsz8 = 8 * sample_step;

    refmvs_sngl_mv_block *rp_proj_ptr = rp_proj;
    for (int y = row_start8; y < row_end8; y += sample_step) {
        for (int x = col_start8; x < col_end8; x += sample_step)
            rp_proj_ptr[x >> 5].mv[x & 31].n = INVALID_TMV;
        rp_proj_ptr += sample_step * stride >> 5;
    }
    if (rf->mv_traj) {
        const int mask = mfmv_sbsz8 - 1;
        for (int n = 0; n < rf->n_refs; n++) {
            union tmv *tj = rp_traj[n];
            for (int y = row_start8; y < row_end8; y += sample_step) {
                for (int x = col_start8; x < col_end8; x += sample_step)
                    tj[x].n = INVALID_TMV;
                tj += stride * sample_step;
            }
            for (int k = -1; k <= +1; k++) {
                const int x_start = imax(0, col_start8 - k * mfmv_sbsz8);
                const int x_end =
                    imin(rf->iw8, ((col_end8 + mask) & ~mask) - k * mfmv_sbsz8);
                refmvs_traj_map *map = rp_map[k + 1][n];
                for (int y = row_start8; y < row_end8; y += sample_step) {
                    for (int x = x_start; x < x_end; x += sample_step)
                        map[x].n = INVALID_TRAJ;
                    map += stride * sample_step;
                }
            }
        }
    }

    int traj_intersect = 0;
    for (int n = 0; n < rf->n_mfmvs; n++) {
        const int ref2cur = rf->mfmv_ref2cur[n];
        if (ref2cur == INVALID_REF2CUR) continue;

        const int ref = rf->mfmv[n].ref;
        const int tgt = rf->mfmv[n].tgt;
        const int ref_sign = rf->mfmv[n].dir;
        const refmvs_temporal_block *r = &rf->rp_ref[ref][row_start8 * stride >> 5];

        for (int y = row_start8; y < row_end8; y += sample_step) {
            for (int x = col_start8i; x < col_end8i; x += sample_step) {
                const ptrdiff_t pos = (y - row_start8) * stride + x;
                const refmvs_temporal_block *rb = &r[pos >> 5];
                const int b_ref = rb->ref[pos & 31].ref[ref_sign];
                if (b_ref == -1) continue;
                const int ref2idx = rf->mfmv_ref2idx[n][b_ref];
                union tmv b_mv = dequantize_mv(rb->mv[pos & 31].mv[ref_sign]);
                if (b_mv.n == INVALID_TMV) continue;
                if (traj_intersect && ref2idx != -1)
                    check_traj_intersect(rf, rp_traj, rp_map,
                                         ref, ref2idx, y, x, b_mv,
                                         col_start8_shifted, col_end8_shifted);
                int ref2ref = rf->mfmv_ref2ref[n][b_ref];
                if (ref2ref == INVALID_REF2REF ||
                    (ref2ref && (ref2ref < 0) != ref_sign))
                {
                    continue;
                }
                const union mv mv1 = scale_tmv(b_mv, -rf->mfmv_ref2sf[n][b_ref][0]);
                int y1 = y - apply_sign(abs(mv1.y) >> 6, mv1.y);
                if (y1 < 0 || y1 >= rf->ih8) continue;
                y1 &= mask;
                int x1 = x - apply_sign(abs(mv1.x) >> 6, mv1.x);
                if (x1 < col_start8 || x1 >= col_end8) continue;
                x1 &= mask;
                const int y_proj_start = y1 & ~(mfmv_sbsz8 - 1);
                const int y_proj_end = imin(y_proj_start + mfmv_sbsz8, row_end8);
                if (y < y_proj_start || y >= y_proj_end) continue;
                const int x_sb_align = x1 & ~(mfmv_sbsz8 - 1);
                const int x_proj_start = imax(x_sb_align - mfmv_edge, 0);
                const int x_proj_end =
                    imin(x_sb_align + mfmv_sbsz8 + rf->mfmv_edge, rf->iw8);
                if (x < x_proj_start || x >= x_proj_end) continue;
                const ptrdiff_t pos1 = (y1 - row_start8) * stride + x1;
                if (rp_proj[pos1 >> 5].mv[pos1 & 31].n != INVALID_TMV &&
                    (tgt == -1 || ref2idx != tgt ||
                     rp_proj[pos1 >> 5].refdist[pos1 & 31] == abs(ref2ref)))
                {
                    continue;
                }
                if (rf->mv_traj) {
                    const int k1 = (x1 >> shift) - (x >> shift);
                    assert(k1 >= -1 && k1 <= +1);
                    rp_traj[ref][pos1].y = iclip(mv1.y, -2047, 2047);
                    rp_traj[ref][pos1].x = iclip(mv1.x, -2047, 2047);
                    rp_map[k1 + 1][ref][pos].y = y1 - y;
                    rp_map[k1 + 1][ref][pos].x = x1 - x;
                    assert((x >> shift) + k1 >= col_start8_shifted &&
                           (x >> shift) + k1 <= col_end8_shifted);
                    do /* so we can "break" out of it, saves indentation */ {
                        if (ref2idx < 0) break;
                        const mv mv2 =
                            scale_tmv(b_mv, rf->mfmv_ref2sf[n][b_ref][1]);
                        rp_traj[ref2idx][pos1].y = iclip(mv2.y, -2047, 2047);
                        rp_traj[ref2idx][pos1].x = iclip(mv2.x, -2047, 2047);
                        int y2 = y + apply_sign(abs(b_mv.y) >> 6, b_mv.y);
                        if (y2 < y_proj_start || y2 >= y_proj_end) break;
                        y2 &= mask;
                        int x2 = x + apply_sign(abs(b_mv.x) >> 6, b_mv.x);
                        if (x2 < x_proj_start || x2 >= x_proj_end) break;
                        x2 &= mask;
                        const ptrdiff_t pos2 = (y2 - row_start8) * stride + x2;
                        const int k2 = (x1 >> shift) - (x2 >> shift);
                        assert(k2 >= -1 && k2 <= +1);
                        rp_map[k2 + 1][ref2idx][pos2].y = y1 - y2;
                        rp_map[k2 + 1][ref2idx][pos2].x = x1 - x2;
                        assert((x2 >> shift) + k2 >= col_start8_shifted &&
                               (x2 >> shift) + k2 <= col_end8_shifted);
                    } while (0);
                }
                if (ref2ref < 0) {
                    b_mv.y = -b_mv.y;
                    b_mv.x = -b_mv.x;
                }
                rp_proj[pos1 >> 5].mv[pos1 & 31] = b_mv;
                rp_proj[pos1 >> 5].refdist[pos1 & 31] = abs(ref2ref);
            }
        }
        traj_intersect = rf->mv_traj;
    }
}

void dav2d_refmvs_load_tmvs(const Dav2dRefmvsDSPContext *dsp,
                            const refmvs_frame *const rf, int tile_row_idx,
                            const int col_start8, const int col_end8,
                            const int row_start8, int row_end8)
{
    if (!rf->have_threading) tile_row_idx = 0;
    assert(row_start8 >= 0);
    const unsigned sbsz8 = rf->sbsz >> 1;
    assert((unsigned) (row_end8 - row_start8) <= sbsz8);
    assert(!(row_start8 & (sbsz8 - 1)));
    row_end8 = imin(row_end8, rf->ih8);

    const int sample_step = rf->frm_hdr->tmvp_sample_step;
    const ptrdiff_t stride = rf->rp_stride;
    const ptrdiff_t offset = sbsz8 * stride * tile_row_idx;
    const ptrdiff_t poffset = rf->have_frame_threading ? row_start8 * stride :
                              (int) (sbsz8 + 2) * stride * tile_row_idx + 2 * stride;
    refmvs_sngl_mv_block *rp_proj = &rf->rp_proj[poffset >> 5];
    if (!rf->have_frame_threading) {
        int x = col_start8;
        if (x & 31) {
            int w = 32 - (x & 31);
            w = imin(w, col_end8 - x);
            const int bx8 = x & 31;
            memcpy(&rp_proj[(x - 2 * stride) >> 5].mv[bx8],
                   &rp_proj[(x + (sbsz8 - 2) * stride) >> 5].mv[bx8],
                   w * sizeof(*rp_proj->mv));
            memcpy(&rp_proj[(x - 2 * stride) >> 5].refdist[bx8],
                   &rp_proj[(x + (sbsz8 - 2) * stride) >> 5].refdist[bx8], w);
            memcpy(&rp_proj[(x - 1 * stride) >> 5].mv[bx8],
                   &rp_proj[(x + (sbsz8 - 1) * stride) >> 5].mv[bx8],
                   w * sizeof(*rp_proj->mv));
            memcpy(&rp_proj[(x - 1 * stride) >> 5].refdist[bx8],
                   &rp_proj[(x + (sbsz8 - 1) * stride) >> 5].refdist[bx8], w);
            x += w;
        }
        const int w = (col_end8 & ~31) - x;
        if (w > 0) {
            memcpy(&rp_proj[(x - 2 * stride) >> 5],
                   &rp_proj[(x + (sbsz8 - 2) * stride) >> 5],
                   w * sizeof(*rp_proj) >> 5);
            memcpy(&rp_proj[(x - 1 * stride) >> 5],
                   &rp_proj[(x + (sbsz8 - 1) * stride) >> 5],
                   w * sizeof(*rp_proj) >> 5);
            x += w;
        }
        if (x < col_end8) {
            assert(!(x & 31));
            int w = col_end8 - x;
            memcpy(rp_proj[(x - 2 * stride) >> 5].mv,
                   rp_proj[(x + (sbsz8 - 2) * stride) >> 5].mv,
                   w * sizeof(*rp_proj->mv));
            memcpy(rp_proj[(x - 2 * stride) >> 5].refdist,
                   rp_proj[(x + (sbsz8 - 2) * stride) >> 5].refdist, w);
            memcpy(rp_proj[(x - 1 * stride) >> 5].mv,
                   rp_proj[(x + (sbsz8 - 1) * stride) >> 5].mv,
                   w * sizeof(*rp_proj->mv));
            memcpy(rp_proj[(x - 1 * stride) >> 5].refdist,
                   rp_proj[(x + (sbsz8 - 1) * stride) >> 5].refdist, w);
        }
    }
    union tmv *rp_traj[7];
    refmvs_traj_map *rp_map[3][7];
    if (rf->mv_traj) {
        for (int n = 0; n < rf->n_refs; n++) {
            rp_traj[n] = &rf->rp_traj[n][offset];
            for (int k = -1; k <= +1; k++)
                rp_map[k + 1][n] = &rf->rp_map[k + 1][n][offset];
        }
    }
    dsp->load_tmvs_refs(rf, rp_proj, stride, rp_traj, rp_map,
                        col_start8, col_end8, row_start8, row_end8,
                        sample_step);

    const int h8 = row_end8 - row_start8;
    if (rf->frm_hdr->tip.frame_mode) {
        const int tip_delta = rf->tip.delta;
        dsp->tip_projection(rp_proj, stride, col_start8, col_end8,
                            h8, sample_step, tip_delta);
        if (rf->frm_hdr->tip.hole_fill) {
            dsp->tip_fill_holes(rp_proj, stride, col_start8, col_end8,
                                h8, sample_step);
            dsp->tip_smoothen(rp_proj, stride, col_start8, col_end8,
                              h8, sample_step);
        }
    }
    if (sample_step > 1) {
        if (rf->mv_traj) {
            for (int n = 0; n < rf->n_refs; n++)
                dsp->fill_gap_traj(rp_traj[n], stride, col_start8, col_end8, h8);
        }
        dsp->fill_gap_proj(rp_proj, stride, col_start8, col_end8, h8);
    }
}

// cache the current tile/sbrow (or frame/sbrow)'s projectable motion vectors
// into buffers for use in future frame's temporal MV prediction
void dav2d_refmvs_save_tmvs(refmvs_tile *const rt,
                            const int col_start8, int col_end8,
                            const int row_start8, int row_end8)
{
    const refmvs_frame *const rf = rt->rf;

    assert(row_start8 >= 0);
    assert((unsigned) (row_end8 - row_start8) <= 32U &&
           (unsigned) (col_end8 - col_start8) <= 32U);
    row_end8 = imin(row_end8, rf->ih8);
    col_end8 = imin(col_end8, rf->iw8);

    // keep a backup of top (at 8x8 resolution) for next sbrow
    const refmvs_block *const b = &rt->r[(((row_end8 - 1) & 31) * 2 + 1) * 128];
    rt->ra_tl = rt->ra[col_end8 - 1];
    for (int x = col_start8; x < col_end8; x++) {
        const refmvs_block *const cand_b = &b[((x * 2) & 127) + 0];
        rt->ra[x] = *cand_b;
    }
}

static unsigned abs_closest_ref(const int8_t *const ref2ref,
                                const int8_t *const cur2ref, const int cnt,
                                const int dir)
{
    int b = 0xff;
    for (int n = 0; n < cnt; n++) {
        const int a = abs(ref2ref[n]);
        if (((cur2ref[n] > 0 && ref2ref[n] > 0 && dir) ||
             (cur2ref[n] < 0 && ref2ref[n] < 0 && !dir)) && a < b)
        {
            b = a;
        }
    }
    return b;
}

static int topo_insert(int cnt, const int idx, int8_t *const order,
                       int8_t *const rev_order, const int8_t (*const cnv)[7],
                       const uint8_t refcnt[7])
{
    if (rev_order[idx] != -1) return cnt;
    rev_order[idx] = 0; // dummy
    for (int n = 0; n < refcnt[idx]; n++) {
        const int r_idx = cnv[idx][n];
        if (r_idx == -1) continue;
        cnt = topo_insert(cnt, r_idx, order, rev_order, cnv, refcnt);
    }
    order[cnt] = idx;
    rev_order[idx] = cnt;
    return cnt + 1;
}

int dav2d_refmvs_init_frame(refmvs_frame *const rf,
                            const Dav2dSequenceHeader *const seq_hdr,
                            const Dav2dFrameHeader *const frm_hdr,
                            const int ref_poc[7],
                            refmvs_temporal_block *const rp,
                            const int ref_ref_poc[7][7],
                            const uint8_t refcnt[7],
                            const unsigned inter_mask,
                            /*const*/ refmvs_temporal_block *const rp_ref[7],
                            const int have_threading,
                            const int have_frame_threading)
{
    const int rp_stride = ((frm_hdr->width + 255) & ~255) >> 3;
    const int n_tile_rows = have_threading ? frm_hdr->tiling.t.rows : 1;
    const int n_blocks = rp_stride * n_tile_rows;

    rf->sbsz = 16 << frm_hdr->sbsz;
    const int mfmv_sbsz = frm_hdr->sbsz && frm_hdr->tmvp_sample_step > 1;
    rf->mfmv_k_shift = 3 + mfmv_sbsz;
    rf->mfmv_sbsz8 = 8 << mfmv_sbsz;
    rf->mfmv_edge = rf->mfmv_sbsz8 >> (frm_hdr->tmvp_sample_step == 1);
    rf->seq_hdr = seq_hdr;
    rf->mv_traj = seq_hdr->mv_traj && frm_hdr->tip.frame_mode != DAV2D_TIP_FRAME_AS_OUTPUT;
    rf->frm_hdr = frm_hdr;
    rf->n_refs = frm_hdr->n_ref_frames;
    rf->iw8 = (frm_hdr->width + 7) >> 3;
    rf->ih8 = (frm_hdr->height + 7) >> 3;
    rf->iw4 = rf->iw8 << 1;
    rf->ih4 = rf->ih8 << 1;
    rf->rp = rp;
    rf->rp_stride = rp_stride;
    rf->have_threading = have_threading;
    rf->have_frame_threading = have_frame_threading;

    const int n_rp_proj = have_frame_threading ?
        ((rf->ih8 + 31) & ~31) * (rp_stride >> 5) :
        (2 + (rf->sbsz >> 1)) * (n_blocks >> 5);
    if (n_rp_proj != rf->n_rp_proj) {
        dav2d_free_aligned(rf->rp_proj);
        rf->rp_proj = dav2d_alloc_aligned(ALLOC_REFMVS,
                                          sizeof(*rf->rp_proj) * n_rp_proj, 64);
        if (!rf->rp_proj) {
            rf->n_rp_proj = 0;
            return DAV2D_ERR(ENOMEM);
        }
        memset(rf->rp_proj, 0, sizeof(*rf->rp_proj) * n_rp_proj);
        rf->n_rp_proj = n_rp_proj;
    }

    const int n_traj = rf->sbsz * n_blocks;
    if (n_traj != rf->n_traj) {
        const size_t rp_traj_sz = sizeof(**rf->rp_traj) * n_traj >> 1;
        const size_t rp_map_sz = sizeof(***rf->rp_map) * n_traj >> 1;
        dav2d_free_aligned(rf->rp_traj[0]);
        uint8_t *mem = dav2d_alloc_aligned(ALLOC_REFMVS, 7 * rp_traj_sz +
                                           7 * 3 * rp_map_sz, 64);
        if (!mem) {
            rf->rp_traj[0] = NULL;
            rf->n_traj = 0;
            return DAV2D_ERR(ENOMEM);
        }
        for (int n = 0; n < 7; n++) {
            rf->rp_traj[n] = (union tmv *) mem;
            mem += rp_traj_sz;
        }
        for (int n = 0; n < 3; n++)
            for (int m = 0; m < 7; m++) {
                rf->rp_map[n][m] = (refmvs_traj_map *) mem;
                mem += rp_map_sz;
            }
        memset(rf->rp_map[0][0], 0x80, 3 * 7 * rp_map_sz); // 0x8080=INVALID_TRAJ
        rf->n_traj = n_traj;
    }

    if (n_blocks != rf->n_ra) {
        dav2d_free_aligned(rf->ra);
        rf->ra = dav2d_alloc_aligned(ALLOC_REFMVS, sizeof(*rf->ra) * n_blocks, 64);
        if (!rf->ra) {
            rf->n_ra = 0;
            return DAV2D_ERR(ENOMEM);
        }
        rf->n_ra = n_blocks;
    }

    const int poc = frm_hdr->frame_offset;
    int8_t ref2ref[7][7], ref2cur[7][7], refref2curref_idx[7][7];
    uint8_t have_ref_sign[7][2] = { { 0 } };
    uint8_t is_overlay[7] = { 0 };
    for (int i = 0; i < frm_hdr->n_ref_frames; i++)
        for (int n = 0; n < refcnt[i]; n++)
            if (ref_ref_poc[i][n] == ref_poc[i])
                is_overlay[i] = 1;
    for (int i = 0; i < frm_hdr->n_ref_frames; i++) {
        const int poc_diff = get_poc_diff(seq_hdr->order_hint_n_bits,
                                          ref_poc[i], poc);
        rf->ref_sign[i] = poc_diff < 0;
        rf->pocdiff[i] = iclip(get_poc_diff(seq_hdr->order_hint_n_bits,
                                            poc, ref_poc[i]), -31, 31);
        rf->abspocdiff[i] = abs(rf->pocdiff[i]);
        for (int n = 0; n < refcnt[i]; n++) {
            ref2ref[i][n] = get_poc_diff(seq_hdr->order_hint_n_bits,
                                         ref_poc[i], ref_ref_poc[i][n]);
            if (ref2ref[i][n] > 0) have_ref_sign[i][0] = 1;
            if (ref2ref[i][n] < 0) have_ref_sign[i][1] = 1;
            ref2cur[i][n] = get_poc_diff(seq_hdr->order_hint_n_bits,
                                         poc, ref_ref_poc[i][n]);
            int m;
            for (m = 0; m < frm_hdr->n_ref_frames; m++)
                if (ref_ref_poc[i][n] == ref_poc[m] && !is_overlay[m]) break;
            refref2curref_idx[i][n] =
                m == frm_hdr->n_ref_frames || !(inter_mask & (1 << i)) ? -1 : m;
        }
    }
    rf->high_priority_tmvp_mask = 0;
    if (seq_hdr->drl_reorder != DAV2D_ON &&
        frm_hdr->use_ref_frame_mvs && !frm_hdr->has_bothside_refs)
    {
        for (int i = 0; i < frm_hdr->n_ref_frames; i++) {
            if (rf->abspocdiff[i] <= 2)
                rf->high_priority_tmvp_mask |= 2 << i;
        }
    }
    uint64_t flipmask = 0;
    for (int i = 0; i < frm_hdr->n_ref_frames; i++) {
        for (int n = 0; n < frm_hdr->n_ref_frames; n++) {
            const int sign_i = rf->pocdiff[i] > 0, sign_n = rf->pocdiff[n] > 0;
            const int flip = rf->pocdiff[i] && rf->pocdiff[n] && sign_i == sign_n ?
                             get_poc_diff(seq_hdr->order_hint_n_bits,
                                          ref_poc[i], ref_poc[n]) < 0 :
                             rf->pocdiff[i] < 0 && sign_n;
            flipmask |= ((uint64_t) flip) << (i * 8 + n);
        }
    }
    rf->ref_flip = flipmask;

    // tip setup
    memcpy(rf->tip.ref.ref, frm_hdr->tip.ref, 2);
    if (rf->frm_hdr->tip.frame_mode) {
        const int bothsiderefs = rf->frm_hdr->has_bothside_refs;
        const unsigned tip0poc = ref_poc[rf->tip.ref.ref[0]];
        const unsigned tip1poc = ref_poc[rf->tip.ref.ref[1]];
        const int d2 = get_poc_diff(seq_hdr->order_hint_n_bits,
                                    bothsiderefs ? tip1poc : tip0poc,
                                    bothsiderefs ? tip0poc : tip1poc);
        rf->tip.delta = imin(abs(d2), 31);
        const int d1 = rf->pocdiff[rf->tip.ref.ref[0]];
        const int dv = div_mult[rf->tip.delta];
        rf->tip.sf[0] = imin(abs(d1), 31) * dv;
        if ((d1 < 0) ^ (d2 < 0)) rf->tip.sf[0] *= -1;
        const int d3 = rf->pocdiff[rf->tip.ref.ref[1]];
        rf->tip.sf[1] = imin(abs(d3), 31) * dv;
        if ((d3 < 0) ^ (d2 < 0)) rf->tip.sf[1] *= -1;
    }

    // temporal MV setup
    rf->n_mfmvs = 0;
    rf->rp_ref = rp_ref;
    rf->mfmv_mask = 0;
    if (frm_hdr->use_ref_frame_mvs && seq_hdr->order_hint_n_bits) {
        // sort refs
        uint8_t order[7];
        for (int n = 0; n < frm_hdr->n_ref_frames; n++) {
            int cur = n;
            for (int m = 0; m < n; m++)
                if (rf->pocdiff[cur] > rf->pocdiff[order[m]]) {
                    const int tmp = order[m];
                    order[m] = cur;
                    cur = tmp;
                }
            order[n] = cur;
        }
        // find bwd/fwd ref split point
        int first_fut;
        for (first_fut = 0; first_fut < frm_hdr->n_ref_frames &&
             rf->ref_sign[order[first_fut]]; first_fut++)
        {
            /* empty */
        }
        // dependency ordering
        int8_t topo_order[7], rev_topo_order[7];
        memset(rev_topo_order, -1, sizeof(rev_topo_order));
        int topo_cnt = 0;
        for (int n = 0; n < frm_hdr->n_ref_frames; n++)
            topo_cnt = topo_insert(topo_cnt, n, topo_order, rev_topo_order,
                                   refref2curref_idx, refcnt);
        if (topo_cnt <= 1) goto end;

        uint8_t ref_done[7][2] = {{ 0 }};
        // mark keyframes as done since they don't have MVs
        for (int n = 0; n < frm_hdr->n_ref_frames; n++) {
            assert(n < 7);
            if (!rp_ref[n]) ref_done[n][0] = ref_done[n][1] = 1;
        }

        if (seq_hdr->tip && (frm_hdr->has_bothside_refs || first_fut >= 2)) {
            const int o = rev_topo_order[rf->tip.ref.ref[0]] >
                              rev_topo_order[rf->tip.ref.ref[1]];
            const int dir = get_poc_diff(seq_hdr->order_hint_n_bits,
                                         ref_poc[rf->tip.ref.ref[!o]],
                                         ref_poc[rf->tip.ref.ref[o]]) < 0;
            // refs without (usable) motion field, e.g. intra frames or refs
            // of a different size, are not projected
            if (rp_ref[rf->tip.ref.ref[!o]]) {
                rf->mfmv[rf->n_mfmvs++] = (struct MfmvRef) {
                    .ref = rf->tip.ref.ref[!o],
                    .tgt = rf->tip.ref.ref[o],
                    .dir = dir,
                };
                ref_done[rf->tip.ref.ref[!o]][dir] = 1;
            }
        }
        int mfmv_lim = rf->seq_hdr->reduced_ref_frame_mvs_mode ? 1 : 3;
        // adjacent refs
        if (rf->n_mfmvs < mfmv_lim) for (int n = 0; n < 2; n++) {
            int ref1 = -1, ref2 = -1;
            if (first_fut - n > 0) {
                ref1 = order[first_fut - n - 1];
                if (!have_ref_sign[ref1][1])
                    ref1 = -1;
            }
            if (first_fut + n < frm_hdr->n_ref_frames) {
                ref2 = order[first_fut + n];
                if (!have_ref_sign[ref2][0])
                    ref2 = -1;
            }
            int order = 0;
            if (ref1 >= 0 && ref2 >= 0) {
                const unsigned acr1 = rp_ref[ref1] ?
                    abs_closest_ref(ref2ref[ref1], ref2cur[ref1], refcnt[ref1], 0) : 0xff;
                const unsigned acr2 = rp_ref[ref2] ?
                    abs_closest_ref(ref2ref[ref2], ref2cur[ref2], refcnt[ref2], 1) : 0xff;
                order = acr1 <= acr2;
            }
            if (order && !ref_done[ref1][1]) {
                assert(ref1 >= 0);
                rf->mfmv[rf->n_mfmvs++] = (struct MfmvRef) {
                    .ref = ref1,
                    .tgt = -1,
                    .dir = 1,
                };
                ref_done[ref1][1] = 1;
                if (rf->n_mfmvs == mfmv_lim) break;
            }
            if (ref2 >= 0 && !ref_done[ref2][0]) {
                rf->mfmv[rf->n_mfmvs++] = (struct MfmvRef) {
                    .ref = ref2,
                    .tgt = -1,
                    .dir = 0,
                };
                ref_done[ref2][0] = 1;
                if (rf->n_mfmvs == mfmv_lim) break;
            }
            if (!order && ref1 >= 0 && !ref_done[ref1][1]) {
                rf->mfmv[rf->n_mfmvs++] = (struct MfmvRef) {
                    .ref = ref1,
                    .tgt = -1,
                    .dir = 1,
                };
                ref_done[ref1][1] = 1;
                if (rf->n_mfmvs == mfmv_lim) break;
            }
        }
        // bwd adjacent refs, opposite direction
        if (rf->n_mfmvs < mfmv_lim && first_fut > 0) {
            const int ref = order[first_fut - 1];
            if (!ref_done[ref][0]) {
                rf->mfmv[rf->n_mfmvs++] = (struct MfmvRef) {
                    .ref = ref,
                    .tgt = -1,
                    .dir = 0,
                };
                ref_done[ref][0] = 1;
            }
            if (rf->n_mfmvs < mfmv_lim && first_fut > 1) {
                const int ref2 = order[first_fut - 2];
                if (!ref_done[ref2][0]) {
                    rf->mfmv[rf->n_mfmvs++] = (struct MfmvRef) {
                        .ref = ref2,
                        .tgt = -1,
                        .dir = 0,
                    };
                    ref_done[ref2][0] = 1;
                }
            }
        }
        mfmv_lim = rf->seq_hdr->reduced_ref_frame_mvs_mode ? 1 : 4;
        if (rf->n_mfmvs < mfmv_lim) for (int n = topo_cnt - 1; n > 0; n--) {
            const int ref = topo_order[n];
            const int dir = rf->pocdiff[ref] > 0;
            if (!ref_done[ref][dir]) {
                rf->mfmv[rf->n_mfmvs++] = (struct MfmvRef) {
                    .ref = ref,
                    .tgt = -1,
                    .dir = dir,
                };
                ref_done[ref][dir] = 1;
                if (rf->n_mfmvs == mfmv_lim) break;
            }
            if (!ref_done[ref][!dir]) {
                rf->mfmv[rf->n_mfmvs++] = (struct MfmvRef) {
                    .ref = ref,
                    .tgt = -1,
                    .dir = !dir,
                };
                ref_done[ref][!dir] = 1;
                if (rf->n_mfmvs == mfmv_lim) break;
            }
        }
        for (int n = 0; n < frm_hdr->n_ref_frames; n++)
            if (rp_ref[n] && (ref_done[n][0] || ref_done[n][1]))
                rf->mfmv_mask |= 1 << n;

        for (int n = 0; n < rf->n_mfmvs; n++) {
            const int rpoc = ref_poc[rf->mfmv[n].ref];
            const int diff1 = get_poc_diff(seq_hdr->order_hint_n_bits,
                                           rpoc, frm_hdr->frame_offset);
            if (abs(diff1) > 31) {
                rf->mfmv_ref2cur[n] = INVALID_REF2CUR;
            } else {
                rf->mfmv_ref2cur[n] = diff1;
                for (int m = 0; m < refcnt[rf->mfmv[n].ref]; m++) {
                    const int rrpoc = ref_ref_poc[rf->mfmv[n].ref][m];
                    const int diff2 = get_poc_diff(seq_hdr->order_hint_n_bits,
                                                   rpoc, rrpoc);
                    rf->mfmv_ref2ref[n][m] = diff2 + 31U < 63U ? diff2 : INVALID_REF2REF;
                    // refs at the same POC as the projected ref don't have
                    // a trajectory endpoint (overlays, inter-layer refs)
                    int l = frm_hdr->n_ref_frames;
                    if (diff2)
                        for (l = 0; l < frm_hdr->n_ref_frames; l++)
                            if (rrpoc == ref_poc[l])
                                break;
                    rf->mfmv_ref2idx[n][m] = l == frm_hdr->n_ref_frames ? -1 : l;
                    const int d1 = rf->mfmv_ref2cur[n];
                    const int d2 = diff2 + 31U < 63U ? diff2 : 0;
                    const int dv = div_mult[imin(abs(d2), 31)];
                    rf->mfmv_ref2sf[n][m][0] = imin(abs(d1), 31) * dv;
                    if ((d1 < 0) ^ (d2 < 0)) rf->mfmv_ref2sf[n][m][0] *= -1;
                    const int d3 = d1 - d2;
                    rf->mfmv_ref2sf[n][m][1] = imin(abs(d3), 31) * dv;
                    if ((d3 < 0) ^ (d2 > 0)) rf->mfmv_ref2sf[n][m][1] *= -1;
                }
            }
        }
    }
end:
    rf->use_ref_frame_mvs = rf->n_mfmvs > 0;

    return 0;
}

static void splat_mv_c(refmvs_block *s_dst, refmvs_block *const s_src,
                       refmvs_temporal_block *t_dst, const ptrdiff_t off_x8,
                       const ptrdiff_t t_stride, const int bw4, int bh4,
                       const union qmvpair t_mv, const union refpair t_ref)
{
    do {
        for (int x = 0; x < bw4; x += 2) {
            if (bh4 == 1 || x >= bw4 - 3)
                memcpy(&s_dst[x], s_src, offsetof(refmvs_block, lmv));
            if (bw4 > 1 && (bh4 == 1 || x + 1 >= bw4 - 3))
                memcpy(&s_dst[x + 1], s_src, offsetof(refmvs_block, lmv));
            if (bh4 > 1) {
                if (bh4 == 2 || x >= bw4 - 3)
                    memcpy(&s_dst[x + 128], s_src, offsetof(refmvs_block, lmv));
                if (bw4 > 1 && (bh4 == 2 || x + 1 >= bw4 - 3))
                    memcpy(&s_dst[x + 129], s_src, offsetof(refmvs_block, lmv));
            }
            if (t_dst) {
                t_dst->mv[off_x8 + (x >> 1)] = t_mv;
                t_dst->ref[off_x8 + (x >> 1)] = t_ref;
            }
        }
        s_dst += 128 * 2;
        if (t_dst) t_dst += t_stride >> 5;
        bh4 -= 2;
    } while (bh4 > 0);
}

static void splat_warpmv_c(refmvs_block *s_dst, refmvs_block *const s_src,
                           refmvs_temporal_block *t_dst, const ptrdiff_t off_x8,
                           const ptrdiff_t t_stride, const int bw4, int bh4,
                           const union refpair t_ref, const int32_t *tmatrix)
{
    const int32_t *const matrix = tmatrix ? tmatrix : s_src->m;
    const int bx = s_src->bx4, by = s_src->by4;
    assert(!((matrix[0] | matrix[1]) & 3));
    int mvx = (matrix[2] - 0x10000) * (bx + 1) +
              matrix[3] * (by + 1) + (matrix[0] >> 2);
    int mvy = matrix[4] * (bx + 1) + (matrix[1] >> 2) +
              (matrix[5] - 0x10000) * (by + 1);
    assert(bw4 > 1 && bh4 > 1);
    do {
        int mvxi = mvx, mvyi = mvy;
        for (int x = 0; x < bw4; x += 2) {
            const union mv warpmv = (union mv) {
                .y = iclip(apply_sign((abs(mvyi) + 1024) >> 11, mvyi),
                           -0xffff, 0xffff),
                .x = iclip(apply_sign((abs(mvxi) + 1024) >> 11, mvxi),
                           -0xffff, 0xffff),
            };
            if (s_src->mf & 2)
                s_src->mv[0] = warpmv;
            if (x >= bw4 - 3)
                s_dst[x] = *s_src;
            if (x + 1 >= bw4 - 3)
                s_dst[x + 1] = *s_src;
            if (bh4 == 2 || x + 1 >= bw4 - 3)
                s_dst[x + 129] = *s_src;
            if (bh4 == 2 || x >= bw4 - 3)
                s_dst[x + 128] = *s_src;
            if (t_dst) {
                union qmvpair *const dst_tmv = &t_dst->mv[off_x8 + (x >> 1)];
                dst_tmv->mv[0] = dst_tmv->mv[1] =
                    quantize_mv(tmatrix ? warpmv : s_src->lmv[0]);
                t_dst->ref[off_x8 + (x >> 1)].pair =
                    dst_tmv->mv[0].n == INVALID_TRAJ ? -1 : t_ref.pair;
            }
            mvxi += (matrix[2] - 0x10000) * 2;
            mvyi += matrix[4] * 2;
        }
        mvx += matrix[3] * 2;
        mvy += (matrix[5] - 0x10000) * 2;
        s_dst += 2 * 128;
        if (t_dst) t_dst += t_stride >> 5;
        bh4 -= 2;
    } while (bh4);
}

static void splat_comp_warpmv_c(refmvs_block *s_dst, refmvs_block *const s_src,
                                refmvs_temporal_block *t_dst, const ptrdiff_t off_x8,
                                const ptrdiff_t t_stride, const int bw4, int bh4,
                                const union refpair t_ref, const int32_t *const matrix1,
                                const int32_t *const matrix2, const intptr_t t_swap,
                                const uint8_t *mask, const intptr_t w_swap)
{
    const int bx = s_src->bx4, by = s_src->by4;
    assert(!((matrix1[0] | matrix1[1]) & 3));
    assert(!((matrix2[0] | matrix2[1]) & 3));
    int mvx1 = (matrix1[2] - 0x10000) * (bx + 1) +
               matrix1[3] * (by + 1) + (matrix1[0] >> 2);
    int mvy1 = matrix1[4] * (bx + 1) + (matrix1[1] >> 2) +
               (matrix1[5] - 0x10000) * (by + 1);
    int mvx2 = (matrix2[2] - 0x10000) * (bx + 1) +
               matrix2[3] * (by + 1) + (matrix2[0] >> 2);
    int mvy2 = matrix2[4] * (bx + 1) + (matrix2[1] >> 2) +
               (matrix2[5] - 0x10000) * (by + 1);

    assert(bw4 > 1 && bh4 > 1);
    assert(!mask || (bw4 <= 16 && bh4 <= 16));
    do {
        int mvxi1 = mvx1, mvyi1 = mvy1, mvxi2 = mvx2, mvyi2 = mvy2;
        for (int x = 0; x < bw4; x += 2) {
            const union mv warpmv1 = (union mv) {
                .y = iclip(apply_sign((abs(mvyi1) + 1024) >> 11, mvyi1),
                           -0xffff, 0xffff),
                .x = iclip(apply_sign((abs(mvxi1) + 1024) >> 11, mvxi1),
                           -0xffff, 0xffff),
            };
            if (s_src->mf & 2)
                s_src->mv[0] = warpmv1;
            const union mv warpmv2 = (union mv) {
                .y = iclip(apply_sign((abs(mvyi2) + 1024) >> 11, mvyi2),
                           -0xffff, 0xffff),
                .x = iclip(apply_sign((abs(mvxi2) + 1024) >> 11, mvxi2),
                           -0xffff, 0xffff),
            };
            if (s_src->mf & 2)
                s_src->mv[1] = warpmv2;
            if (x >= bw4 - 3)
                s_dst[x] = *s_src;
            if (x + 1 >= bw4 - 3)
                s_dst[x + 1] = *s_src;
            if (bh4 == 2 || x + 1 >= bw4 - 3)
                s_dst[x + 129] = *s_src;
            if (bh4 == 2 || x >= bw4 - 3)
                s_dst[x + 128] = *s_src;
            if (t_dst) {
                union qmvpair *const dst_tmv = &t_dst->mv[off_x8 + (x >> 1)];
                union refpair *const dst_tref = &t_dst->ref[off_x8 + (x >> 1)];
                dst_tmv->mv[t_swap] = quantize_mv(warpmv1);
                dst_tmv->mv[!t_swap] = quantize_mv(warpmv2);
                if (mask) {
                    const int d = mask[x >> 1];
                    if (d != 2) dst_tmv->mv[d ^ w_swap].n = INVALID_TRAJ;
                }
                if (dst_tmv->mv[0].n == INVALID_TRAJ) {
                    if (dst_tmv->mv[1].n == INVALID_TRAJ) {
                        dst_tmv->n = INVALID_TRAJ * 0x10001U;
                        dst_tref->pair = -1;
                    } else {
                        dst_tmv->mv[0] = dst_tmv->mv[1];
                        dst_tref->pair = 0x101 * (uint8_t) t_ref.ref[1];
                    }
                } else if (dst_tmv->mv[1].n == INVALID_TRAJ) {
                    dst_tmv->mv[1] = dst_tmv->mv[0];
                    dst_tref->pair = 0x101 * (uint8_t) t_ref.ref[0];
                } else {
                    *dst_tref = t_ref;
                }
            }
            mvxi1 += (matrix1[2] - 0x10000) * 2;
            mvyi1 += matrix1[4] * 2;
            mvxi2 += (matrix2[2] - 0x10000) * 2;
            mvyi2 += matrix2[4] * 2;
        }
        mvx1 += matrix1[3] * 2;
        mvy1 += (matrix1[5] - 0x10000) * 2;
        mvx2 += matrix2[3] * 2;
        mvy2 += (matrix2[5] - 0x10000) * 2;
        if (mask) mask += bw4 >> 1;
        s_dst += 2 * 128;
        if (t_dst) t_dst += t_stride >> 5;
        bh4 -= 2;
    } while (bh4);
}

static void splat_comp_wedgemv_c(refmvs_block *s_dst, refmvs_block *const s_src,
                                 refmvs_temporal_block *t_dst, const ptrdiff_t off_x8,
                                 const ptrdiff_t t_stride, const int bw4, int bh4,
                                 const union qmvpair t_mv, const union refpair t_ref,
                                 const uint8_t *mask, const intptr_t w_swap)
{
    assert(bw4 > 1 && bh4 > 1 && bw4 <= 16 && bh4 <= 16 && mask);
    do {
        for (int x = 0; x < bw4; x += 2) {
            if (x >= bw4 - 3)
                memcpy(&s_dst[x], s_src, offsetof(refmvs_block, lmv));
            if (x + 1 >= bw4 - 3)
                memcpy(&s_dst[x + 1], s_src, offsetof(refmvs_block, lmv));
            if (bh4 == 2 || x + 1 >= bw4 - 3)
                memcpy(&s_dst[x + 129], s_src, offsetof(refmvs_block, lmv));
            if (bh4 == 2 || x >= bw4 - 3)
                memcpy(&s_dst[x + 128], s_src, offsetof(refmvs_block, lmv));
            if (t_dst) {
                union qmvpair *const dst_tmv = &t_dst->mv[off_x8 + (x >> 1)];
                union refpair *const dst_tref = &t_dst->ref[off_x8 + (x >> 1)];
                const int d = mask[x >> 1];
                if (d != 2) {
                    const int idx = !(d ^ w_swap);
                    const int m = t_mv.mv[idx].n;
                    dst_tmv->n = m * 0x10001U;
                    dst_tref->pair = (m == INVALID_TRAJ) ? -1 :
                        (uint8_t) t_ref.ref[idx] * 0x101;
                } else if (t_mv.mv[0].n == INVALID_TRAJ) {
                    if (t_mv.mv[1].n == INVALID_TRAJ) {
                        dst_tmv->n = INVALID_TRAJ * 0x10001U;
                        dst_tref->pair = -1;
                    } else {
                        dst_tmv->n = t_mv.mv[1].n * 0x10001U;
                        dst_tref->pair = (uint8_t) t_ref.ref[1] * 0x101;
                    }
                } else if (t_mv.mv[1].n == INVALID_TRAJ) {
                    dst_tmv->n = t_mv.mv[0].n * 0x10001U;
                    dst_tref->pair = (uint8_t) t_ref.ref[0] * 0x101;
                } else {
                    *dst_tmv = t_mv;
                    *dst_tref = t_ref;
                }
            }
        }
        s_dst += 128 * 2;
        if (t_dst) t_dst += t_stride >> 5;
        mask += bw4 >> 1;
        bh4 -= 2;
    } while (bh4 > 0);
}

static void update_temporal_c(refmvs_temporal_block *t_dst,
                              const ptrdiff_t off_x8, const ptrdiff_t t_stride,
                              const union mv (*const mv)[8][2], const int w8,
                              const int h8, const int step,
                              const union refpair t_ref)
{
    assert(step == 1 || step == 2);
    assert(w8 > 0 && w8 <= 8 && off_x8 + w8 <= 32);
    assert(h8 > 0 && h8 <= 8);
    for (int y = 0; y < h8; y += step) {
        union qmvpair *const mv_dst = &t_dst->mv[off_x8];
        union refpair *const ref_dst = &t_dst->ref[off_x8];
        for (int x = 0; x < w8; x += step) {
            const union mv *const src = mv[y >> (step - 1)][x >> (step - 1)];
            union qmvpair t_mv = { .mv = { quantize_mv(src[0]), quantize_mv(src[1]) } };
            union refpair ref = t_ref;
            if (t_mv.mv[0].n == INVALID_TRAJ) {
                if (t_mv.mv[1].n == INVALID_TRAJ) {
                    ref.pair = -1;
                } else {
                    t_mv.mv[0] = t_mv.mv[1];
                    ref.ref[0] = ref.ref[1];
                }
            } else if (t_mv.mv[1].n == INVALID_TRAJ) {
                t_mv.mv[1] = t_mv.mv[0];
                ref.ref[1] = ref.ref[0];
            }
            mv_dst[x] = t_mv;
            ref_dst[x] = ref;
            if (step == 2 && x + 1 < w8) {
                mv_dst[x + 1] = t_mv;
                ref_dst[x + 1] = ref;
            }
        }
        t_dst += t_stride >> 5;
        if (step == 2 && y + 1 < h8) {
            memcpy(&t_dst->mv[off_x8], mv_dst, w8 * sizeof(*mv_dst));
            memcpy(&t_dst->ref[off_x8], ref_dst, w8 * sizeof(*ref_dst));
            t_dst += t_stride >> 5;
        }
    }
}

#if HAVE_ASM && ARCH_X86
#include "src/x86/refmvs.h"
#endif

COLD void dav2d_refmvs_dsp_init(Dav2dRefmvsDSPContext *const c) {
    c->splat_mv = splat_mv_c;
    c->splat_warpmv = splat_warpmv_c;
    c->splat_comp_warpmv = splat_comp_warpmv_c;
    c->splat_comp_wedgemv = splat_comp_wedgemv_c;
    c->update_temporal = update_temporal_c;

    c->load_tmvs_refs = load_tmvs_refs_c;
    c->tip_projection = tip_projection_c;
    c->tip_fill_holes = tip_fill_holes_c;
    c->tip_smoothen = tip_smoothen_c;
    c->fill_gap_proj = fill_gap_proj_c;
    c->fill_gap_traj = fill_gap_traj_c;

#if HAVE_ASM && ARCH_X86
    refmvs_dsp_init_x86(c);
#endif
}
