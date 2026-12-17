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

#ifndef DAV2D_SRC_REF_MVS_H
#define DAV2D_SRC_REF_MVS_H

#include <stdint.h>
#include <stdlib.h>

#include "dav2d/headers.h"

#include "common/intops.h"

#include "src/debug.h"
#include "src/intra_edge.h"
#include "src/tables.h"

#define INVALID_REF2CUR (-32)
#define INVALID_REF2REF INT8_MIN
#define INVALID_TRAJ 0x8080

PACKED(typedef union refmvs_traj_map {
    struct {
        int8_t y, x;
    };
    uint16_t n;
}) ALIGN(refmvs_traj_map, 2);
CHECK_SIZE(refmvs_traj_map, 2);

#define INVALID_TMV 0x2000

typedef struct refmvs_sngl_mv_block {
    union tmv {
        struct {
            int16_t x, y;
        };
        uint32_t n;
    } mv[32];
    uint8_t refdist[32];
} ALIGN(refmvs_sngl_mv_block, 32);
CHECK_SIZE(refmvs_sngl_mv_block, 32 * 5);

typedef struct refmvs_temporal_block {
    union qmvpair {
        union qmv {
            struct {
                int8_t x, y;
            };
            uint16_t n;
        } mv[2];
        uint32_t n;
    } mv[32];
    union refpair ref[32];
} ALIGN(refmvs_temporal_block, 64);
CHECK_SIZE(refmvs_temporal_block, 32 * 6);

// FIXME the size of this array can be reduced if we generate mv on-the-fly
// from the (separately stored) warp matrix.
typedef struct refmvs_block {
    union mv mv[2];
    union refpair ref;
    uint8_t bs;
    int8_t mf; // bits: 0: globalmv, 1: warp[not gmv], 2-7: cwp_idx
    uint16_t bx4, by4; // top/left coordinates (in 4px units) of this block
    union mv lmv[2]; // 2dmv for warp blocks (see #1146; mf & 2)
    int32_t m[6]; // warp matrix
} ALIGN(refmvs_block, 64);
CHECK_SIZE(refmvs_block, 64);

typedef struct refmvs_frame {
    const Dav2dSequenceHeader *seq_hdr;
    const Dav2dFrameHeader *frm_hdr;
    int iw4, ih4, iw8, ih8;
    int sbsz /* in 4px units */;
    int mfmv_sbsz8, mfmv_edge, mfmv_k_shift;
    int use_ref_frame_mvs;
    int mv_traj;
    struct {
        int32_t sf[2];
        refpair ref;
        int8_t delta;
    } tip;
    uint8_t ref_sign[7];
    int8_t pocdiff[7];
    int n_refs; // frm_hdr->n_ref_frames
    uint64_t ref_flip;
    uint8_t abspocdiff[7];
    uint8_t high_priority_tmvp_mask;
    uint8_t mfmv_mask;
    struct MfmvRef {
        uint8_t ref;
        int8_t tgt;
        uint8_t dir;
    } mfmv[4];
    int8_t mfmv_ref2cur[4];
    int8_t mfmv_ref2ref[4][7];
    int8_t mfmv_ref2idx[4][7];
    int32_t mfmv_ref2sf[4][7][2];
    int n_mfmvs;

    int n_rp_proj, n_traj, n_ra;
    refmvs_temporal_block *rp;
    ptrdiff_t rp_stride;
    /*const*/ refmvs_temporal_block *const *rp_ref;
    refmvs_sngl_mv_block *rp_proj;
    union tmv *rp_traj[7]; // FIXME we may not need 7?
    refmvs_traj_map *rp_map[3][7];
    refmvs_block *ra;
    int have_threading, have_frame_threading;
} refmvs_frame;

typedef struct refmvs_tile {
    const refmvs_frame *rf;
    refmvs_sngl_mv_block *rp_proj;
    union tmv *rp_traj[7];
    refmvs_block *ra, ra_tl;
    refmvs_block r[64 * 64 * 2]; // one sb may be enough? smaller sb sizes than 256x256?
    const uint64_t *is_coded; // Dav2dTaskContext.is_coded[0]
    struct {
        int start, end;
    } tile_col, tile_row;
    struct {
        union mv mv[9][4][2];
        int8_t cwp_idx[3 /* class-6 */][4];
        union refpair ref[4];
        uint8_t size[9], idx[9];
        uint8_t hits[2 /* sb, b */], avail;
    } bank;
    struct {
        int32_t mat[7][4][6];
        uint8_t hits, size[7], idx[7];
    } warp;
} refmvs_tile;

typedef struct refmvs_candidate {
    union mv mv[2];
    uint16_t weight;
    int8_t cwp_idx;
    int8_t y_off, x_off;
} refmvs_candidate;

#define decl_splat_mv_fn(name) \
void (name)(refmvs_block *s_dst, refmvs_block *s_src, \
            refmvs_temporal_block *t_dst, ptrdiff_t off_x8, \
            ptrdiff_t t_stride, int bw4, int bh4, \
            union qmvpair t_mv, union refpair t_ref)
typedef decl_splat_mv_fn(*splat_mv_fn);

#define decl_splat_warpmv_fn(name) \
void (name)(refmvs_block *s_dst, refmvs_block *s_src, \
            refmvs_temporal_block *t_dst, ptrdiff_t off_x8, \
            ptrdiff_t t_stride, int bw4, int bh4, \
            union refpair t_ref, const int32_t *const matrix)
typedef decl_splat_warpmv_fn(*splat_warpmv_fn);

#define decl_splat_comp_warpmv_fn(name) \
void (name)(refmvs_block *s_dst, refmvs_block *s_src, \
            refmvs_temporal_block *t_dst, ptrdiff_t off_x8, \
            ptrdiff_t t_stride, int bw4, int bh4, union refpair t_ref, \
            const int32_t *const matrix1, const int32_t *const matrix2, \
            intptr_t t_swap, const uint8_t *wedge, intptr_t w_mask)
typedef decl_splat_comp_warpmv_fn(*splat_comp_warpmv_fn);

#define decl_splat_comp_wedgemv_fn(name) \
void (name)(refmvs_block *s_dst, refmvs_block *s_src, \
            refmvs_temporal_block *t_dst, ptrdiff_t off_x8, \
            ptrdiff_t t_stride, int bw4, int bh4, \
            union qmvpair t_mv, union refpair t_ref, \
            const uint8_t *wedge, intptr_t w_mask)
typedef decl_splat_comp_wedgemv_fn(*splat_comp_wedgemv_fn);

#define decl_update_temporal_fn(name) \
void (name)(refmvs_temporal_block *t_dst, ptrdiff_t off_x8, \
            ptrdiff_t t_stride, const union mv (*mv)[8][2], int w8, int h8, \
            int step, union refpair t_ref)
typedef decl_update_temporal_fn(*update_temporal_fn);

#define decl_load_tmvs_refs_fn(name) \
void (name)(const refmvs_frame *rf, \
            refmvs_sngl_mv_block *rp_proj, \
            const ptrdiff_t stride, union tmv *rp_traj[7], \
            refmvs_traj_map *rp_map[3][7], int col_start8, int col_end8, \
            int row_start8, int row_end8, int sample_step)
typedef decl_load_tmvs_refs_fn(*load_tmvs_refs_fn);

#define decl_tip_proj_fn(name) \
void (name)(refmvs_sngl_mv_block *rp_proj, ptrdiff_t stride, \
            int col_start8, int col_end8, int h8, \
            int tmvp_sample_step, int tip_delta)
typedef decl_tip_proj_fn(*tip_proj_fn);

#define decl_tip_fn(name) \
void (name)(refmvs_sngl_mv_block *rp_proj, ptrdiff_t stride, \
            int col_start8, int col_end8, int h8, int tmvp_sample_step)
typedef decl_tip_fn(*tip_fn);

#define decl_fill_gap_proj_fn(name) \
void (name)(refmvs_sngl_mv_block *rp_proj, ptrdiff_t stride, \
            int col_start8, int col_end8, int h8)
typedef decl_fill_gap_proj_fn(*fill_gap_proj_fn);

#define decl_fill_gap_traj_fn(name) \
void (name)(union tmv *rp_traj, ptrdiff_t stride, \
            int col_start8, int col_end8, int h8)
typedef decl_fill_gap_traj_fn(*fill_gap_traj_fn);

typedef struct Dav2dRefmvsDSPContext {
    // for each of these functions, t_dst can be NULL to only write the
    // spatial portions. For s_dst, only the bottom line and right-most 3
    // columns are written out, since the rest is unused.
    splat_mv_fn splat_mv;
    // in splat_warpmv, 3 possible scenarios:
    // a) (s_src->flags & 3) == 1: globalmv. In this case, the temporal buffer
    //    (if present) should be warped, but the spatial should not. In this
    //    case, matrix is never NULL.
    // b) (s_src->flags & 3) == 2: warpmv, and matrix != NULL. This is the regular
    //    motion_mode = warp case, in which case spatial and temporal buffers
    //    should both be warped.
    // c) (s_src->flags & 3) == 2: warpmv, and matrix == NULL. This is the fullpel
    //    motion_mode = warp case, in which case the spatial buffer is warped,
    //    but the temporal buffer is not.
    splat_warpmv_fn splat_warpmv;
    // in splat_comp_warpmv, fullpel-warp is not possible, so only scenario
    // (a) and (b) from above apply. If wedge != NULL, you also may need to
    // take reference elimination into account for the temporal buffer writes.
    splat_comp_warpmv_fn splat_comp_warpmv;
    // splat_comp_wedgemv() is a slightly simplified version (non-warp) of
    // splat_comp_warpmv(). Based on wedges, one reference can be eliminated
    // per 8x8 block in the temporal buffer. Spatial is same as splat_mv().
    splat_comp_wedgemv_fn splat_comp_wedgemv;
    // update_temporal() writes w8 x h8 temporal blocks, starting at
    // t_dst->mv/ref[off_x8], from quantized mv pairs (in t_ref order, rows
    // of 8) that each cover step x step (1 or 2) temporal blocks. If w8 is
    // clipped at the frame edge, it may write up to the next power of 2.
    update_temporal_fn update_temporal;

    // tip motion field & mv projection
    load_tmvs_refs_fn load_tmvs_refs;
    tip_proj_fn tip_projection;
    tip_fn tip_fill_holes, tip_smoothen;
    fill_gap_proj_fn fill_gap_proj;
    fill_gap_traj_fn fill_gap_traj;
} Dav2dRefmvsDSPContext;

// call once per frame
int dav2d_refmvs_init_frame(refmvs_frame *rf,
                            const Dav2dSequenceHeader *seq_hdr,
                            const Dav2dFrameHeader *frm_hdr,
                            const int ref_poc[7],
                            refmvs_temporal_block *rp,
                            const int ref_ref_poc[7][7],
                            const uint8_t refcnt[7], unsigned inter_mask,
                            /*const*/ refmvs_temporal_block *const rp_ref[7],
                            int have_threading, int have_frame_threading);

// cache the current superblock's bottom spatial values into into a "top"
// buffer to act as "top" across superblock boundaries for the next sbrow
void dav2d_refmvs_save_tmvs(refmvs_tile *rt,
                            int col_start8, int col_end8,
                            int row_start8, int row_end8);

// load temporal MVs for current tile or frame's superblock-row
void dav2d_refmvs_load_tmvs(const Dav2dRefmvsDSPContext *dsp,
                            const refmvs_frame *const rf, int tile_row_idx,
                            const int col_start8, const int col_end8,
                            const int row_start8, int row_end8);

mv dav2d_mv_projection(mv in, int num, int den, int min, int max);
static ALWAYS_INLINE mv scale_tmv(const union tmv in, const int sf) {
    const int y = in.y * sf, x = in.x * sf;
    return (mv) {
        .y = iclip((y + 0x2000 - (y < 0)) >> 14, -0xffff, 0xffff),
        .x = iclip((x + 0x2000 - (x < 0)) >> 14, -0xffff, 0xffff),
    };
}

static ALWAYS_INLINE unsigned quantize_mv_comp(const unsigned absv) {
    assert(absv < 2048);
    const int nbits = ulog2(absv | 16) - 4;
    assert((unsigned) nbits <= 6U);
    return (absv >> nbits) + 16 * nbits;
}

static ALWAYS_INLINE union qmv quantize_mv(const union mv mv) {
    const int absy = abs(mv.y), absx = abs(mv.x);
    if ((absy | absx) < 32) return (union qmv) { .y = mv.y, .x = mv.x };
    if ((absy | absx) >= 2048) return (union qmv) { .n = INVALID_TRAJ };
    return (union qmv) {
        .y = apply_sign(quantize_mv_comp(absy), mv.y),
        .x = apply_sign(quantize_mv_comp(absx), mv.x),
    };
}

// initialize tile boundaries and refmvs_block pointers for one tile/sbrow
void dav2d_refmvs_tile_sbrow_init(refmvs_tile *rt, const refmvs_frame *rf,
                                  int tile_col_start4, int tile_col_end4,
                                  int tile_row_start4, int tile_row_end4,
                                  int sby, int tile_row_idx);
void dav2d_refmvs_reset_sb(refmvs_tile *rt, int by, int bx);
void dav2d_refmvs_bank_update(refmvs_tile *rt, enum BlockSize bs, int by, int bx);
void dav2d_refmvs_bank_add(refmvs_tile *rt, enum BlockSize bs, int by, int bx,
                           const Av2Block *b);
int dav2d_refmvs_warp_add(refmvs_tile *rt, const int32_t *const m,
                          DB_ONLY(int by4, int bx4) int ref);

// call for each block
void dav2d_refmvs_find(const refmvs_tile *rt, refmvs_candidate mvstack[6],
                       int32_t (*warp)[6], int *cnt, const union refpair ref,
                       enum BlockSize bs, int skip_mode, int by4, int bx4);

void dav2d_refmvs_dsp_init(Dav2dRefmvsDSPContext *dsp);

#endif /* DAV2D_SRC_REF_MVS_H */
