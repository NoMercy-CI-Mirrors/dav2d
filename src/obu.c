/*
 * Copyright © 2018-2026, VideoLAN and dav2d authors
 * Copyright © 2018-2026, Two Orioles, LLC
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

#include <errno.h>
#include <inttypes.h>
#include <limits.h>
#include <stdio.h>

#include "dav2d/data.h"
#include "dav2d/headers.h"

#include "common/frame.h"
#include "common/intops.h"
#include "common/validate.h"

#include "src/decode.h"
#include "src/getbits.h"
#include "src/levels.h"
#include "src/log.h"
#include "src/obu.h"
#include "src/ref.h"
#include "src/thread_task.h"
#include "src/warpmv.h"

static int read_extension_bits(GetBits *const gb, ptrdiff_t *extension_bits) {
    // extension is all following bits except trailing one & any following zeroes
    const uint8_t *ptr = &gb->ptr_end[-1], *cur = &gb->ptr[-(1 + (gb->bits_left >> 3))];
    while (ptr >= cur && !*ptr) ptr--;
    if (ptr < cur) goto error;
    const int byte = *ptr, n = ctz(byte) + 1;
    *extension_bits = (&ptr[1] - gb->ptr) * 8 + gb->bits_left - n;
    // the last set bit is the extension flag itself
    if (*extension_bits < 0) goto error;

    // set up bitreader to skip all extension bits, but not the trailing one
    // and any following zeroes
    gb->ptr = &ptr[1];
    gb->state = (uint64_t) byte << (64 - n);
    gb->bits_left = n;

    return 0;
error:
    return DAV2D_ERR(EINVAL);
}

static int check_trailing_bits(GetBits *const gb,
                               const int strict_std_compliance)
{
    const int trailing_one_bit = dav2d_get_bit(gb);

    if (gb->error)
        return DAV2D_ERR(EINVAL);

    if (!strict_std_compliance)
        return 0;

    if (!trailing_one_bit || gb->state)
        return DAV2D_ERR(EINVAL);

    ptrdiff_t size = gb->ptr_end - gb->ptr;
    while (size > 0 && gb->ptr[size - 1] == 0)
        size--;

    if (size)
        return DAV2D_ERR(EINVAL);

    return 0;
}

static inline int tile_log2(const int sz, const int tgt) {
    int k;
    for (k = 0; (sz << k) < tgt; k++) ;
    return k;
}

// The (uniform) tile distribution is done based on "full" SBs only, which
// can be less than the rounded-up frame size in SBs. Also, this is done based
// on the sequence header's sbsz (not the frame's), which can be different
// for keyframes. "sz" is the frame width or height in pixels.
static uint8_t calc_uniform_tiles(uint16_t *const start_sb, uint8_t *const log2_n,
                                  const int sbmul, const int seq_sbsz,
                                  const int sz)
{
    const int seq_sbsz_log2 = 6 + seq_sbsz;
    // size in full SBs, aka rounded down (but +7 so it's in luma bw/bh units,
    // not pixel units)
    const int fsb = imax(1, (sz + 7) >> seq_sbsz_log2);
    // size in extended SBs, aka rounded up
    const int ssb = 1 + ((sz - 1) >> seq_sbsz_log2);
    const int tile_sz = fsb >> *log2_n;
    int extra = imax(0, fsb - (tile_sz << *log2_n));
    if (tile_sz == 0) extra += ssb - fsb;
    const int max_n = 1 << *log2_n;
    int n = 0;
    for (int sb = 0; sb < ssb && n < max_n;
         sb += tile_sz + (extra > 0), n++, extra--)
    {
        start_sb[n] = sb * sbmul;
    }
    *log2_n = tile_log2(1, n);
    return n;
}

static NOINLINE void parse_tile_info(Dav2dTileInfo *const thdr,
                                     GetBits *const gb, const int sbmul,
                                     const int sbsz, const int seq_sbsz,
                                     const int w, const int h,
                                     const int level, const int tier)
{
    thdr->uniform = dav2d_get_bit(gb);

    // the limits are calculated based on a frame's sbsz, and rounded-up
    // width/height variables (aligned to sbsz)
    const int sbsz_min1 = (64 << sbsz) - 1;
    const int sbsz_log2 = 6 + sbsz;
    const int sbw = (w + sbsz_min1) >> sbsz_log2;
    const int sbh = (h + sbsz_min1) >> sbsz_log2;
    const int w_adj = (level >= 18) + (level >= 14 && tier);
    const int sz_adj = (level >= 14) + (level >= 18) + (level >= 14 && tier);
    // seq_level_idx 31 (maximum parameters) has no tile size limits
    const int max_tile_width_sb = level == 31 ? sbw : 4096 >> (sbsz_log2 - w_adj);
    const int max_tile_area_sb = level == 31 ? sbw * sbh :
                                 4096 * 2304 >> (2 * sbsz_log2 - sz_adj);
    thdr->min_log2_cols = tile_log2(max_tile_width_sb, sbw);
    thdr->max_log2_cols = tile_log2(1, imin(sbw, DAV2D_MAX_TILE_COLS));
    thdr->max_log2_rows = tile_log2(1, imin(sbh, DAV2D_MAX_TILE_ROWS));
    const int min_log2_tiles = imax(tile_log2(max_tile_area_sb, sbw * sbh),
                                    thdr->min_log2_cols);

    if (thdr->uniform) {
        for (thdr->log2_cols = thdr->min_log2_cols;
             thdr->log2_cols < thdr->max_log2_cols && dav2d_get_bit(gb);
             thdr->log2_cols++) ;
        thdr->cols = calc_uniform_tiles(thdr->col_start_sb, &thdr->log2_cols,
                                        sbmul, seq_sbsz, w);
        thdr->min_log2_rows =
            imax(min_log2_tiles - thdr->log2_cols, 0);

        for (thdr->log2_rows = thdr->min_log2_rows;
             thdr->log2_rows < thdr->max_log2_rows && dav2d_get_bit(gb);
             thdr->log2_rows++) ;
        thdr->rows = calc_uniform_tiles(thdr->row_start_sb, &thdr->log2_rows,
                                        sbmul, seq_sbsz, h);
    } else {
        thdr->cols = 0;
        int widest_tile = 0, max_tile_area_sb = sbw * sbh;
        for (int sbx = 0; sbx < sbw && thdr->cols < DAV2D_MAX_TILE_COLS; thdr->cols++) {
            const int tile_width_sb = imin(sbw - sbx, max_tile_width_sb);
            const int tile_w = (tile_width_sb > 1) ? 1 + dav2d_get_uniform(gb, tile_width_sb) : 1;
            thdr->col_start_sb[thdr->cols] = sbx;
            sbx += tile_w;
            widest_tile = imax(widest_tile, tile_w);
        }
        thdr->log2_cols = tile_log2(1, thdr->cols);
        if (min_log2_tiles) max_tile_area_sb >>= min_log2_tiles + 1;
        const int max_tile_height_sb = imax(max_tile_area_sb / widest_tile, 1);

        thdr->rows = 0;
        for (int sby = 0; sby < sbh && thdr->rows < DAV2D_MAX_TILE_ROWS; thdr->rows++) {
            const int tile_height_sb = imin(sbh - sby, max_tile_height_sb);
            const int tile_h = (tile_height_sb > 1) ? 1 + dav2d_get_uniform(gb, tile_height_sb) : 1;
            thdr->row_start_sb[thdr->rows] = sby;
            sby += tile_h;
        }
        thdr->log2_rows = tile_log2(1, thdr->rows);
    }
    thdr->col_start_sb[thdr->cols] = sbw;
    thdr->row_start_sb[thdr->rows] = sbh;
}

static ALWAYS_INLINE void parse_seg_info(Dav2dSegmentationDataSet *const seg,
                                         GetBits *const gb, const int ext)
{
    const int n_seg = 8 << ext;
    for (int n = 0, m = 1; n < n_seg; n++, m <<= 1) {
        if (dav2d_get_bit(gb)) {
            seg->delta_q_mask |= m;
            seg->delta_q[n] = iclip(dav2d_get_sbits(gb, 10), -351, 351);
        }
        seg->skip_mask |= m * dav2d_get_bit(gb);
        seg->globalmv_mask |= m * dav2d_get_bit(gb);
    }
}

static NOINLINE int parse_seq_hdr(Dav2dSequenceHeader *const hdr,
                                  GetBits *const gb,
                                  const int strict_std_compliance)
{
#define DEBUG_SEQ_HDR 0

#if DEBUG_SEQ_HDR
    const unsigned init_bit_pos = dav2d_get_bits_pos(gb);
#endif

    memset(hdr, 0, sizeof(*hdr));
    const unsigned seq_hdr_id = dav2d_get_vlc(gb);
    if (seq_hdr_id >= DAV2D_MAX_SEQ_NUM) goto error;
    hdr->id = seq_hdr_id;
    hdr->profile = dav2d_get_bits(gb, 5);
    hdr->reduced_still_picture_header = dav2d_get_bit(gb);
    hdr->level = dav2d_get_bits(gb, 5);
    if (hdr->level >= DAV2D_LEVEL_4_0 && !hdr->reduced_still_picture_header)
        hdr->tier = dav2d_get_bit(gb);
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-profile_stillpic_level_tier[profile:%d,reducedhdr:%d,"
           "level:%d,tier:%d]: off=%u\n",
           hdr->profile, hdr->reduced_still_picture_header,
           hdr->level, hdr->tier,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    const unsigned chroma_idc = dav2d_get_vlc(gb);
    if (chroma_idc > 3) goto error;
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-layout[%d]: off=%u\n",
           chroma_idc, dav2d_get_bits_pos(gb) - init_bit_pos);
#endif
    hdr->layout = dav2d_layouts[chroma_idc];
    switch (hdr->layout) {
    case DAV2D_PIXEL_LAYOUT_I420:
    case DAV2D_PIXEL_LAYOUT_I400:
        hdr->ss_hor = hdr->ss_ver = 1;
        break;
    case DAV2D_PIXEL_LAYOUT_I422:
        hdr->ss_hor = 1;
        hdr->ss_ver = 0;
    default: break;
    }

    const unsigned bit_depth_idc = dav2d_get_vlc(gb);
    if (bit_depth_idc > 2) goto error;
    hdr->hbd = bit_depth_idc ^ (bit_depth_idc < 2);
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-bitdepth[%d]: off=%u\n",
           8 + 2 * hdr->hbd,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    if (hdr->reduced_still_picture_header) {
        hdr->still_picture = 1;
        hdr->monotonic = 1;
    } else {
        hdr->lcr_id = dav2d_get_bits(gb, 3);
        hdr->still_picture = dav2d_get_bit(gb);
        hdr->max_tlayer_id = dav2d_get_bits(gb, 2);
        hdr->max_mlayer_id = dav2d_get_bits(gb, 3);
        hdr->max_mlayer_cnt = 1;
        if (hdr->max_mlayer_id) {
            hdr->max_mlayer_cnt =
                dav2d_get_bits(gb, ulog2(hdr->max_mlayer_id) + 1) + 1;
            if (hdr->max_mlayer_cnt > hdr->max_mlayer_id + 1) goto error;
        }
        hdr->monotonic = dav2d_get_bit(gb);
    }
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-seqlcrid_stillpic_maxtmlayerid[lcrid:%d,stillpic:%d,"
           "maxtlayerid:%d,maxmlayerid:%d,monotonic:%d]: off=%u\n",
           hdr->lcr_id, hdr->still_picture,
           hdr->max_tlayer_id, hdr->max_mlayer_id, hdr->monotonic,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    hdr->width_n_bits = dav2d_get_bits(gb, 4) + 1;
    hdr->height_n_bits = dav2d_get_bits(gb, 4) + 1;
    hdr->max_width = dav2d_get_bits(gb, hdr->width_n_bits) + 1;
    hdr->max_height = dav2d_get_bits(gb, hdr->height_n_bits) + 1;
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-size[bits:%dx%d,max:%dx%d]: off=%u\n",
           hdr->width_n_bits, hdr->height_n_bits,
           hdr->max_width, hdr->max_height,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    hdr->crop.enabled = dav2d_get_bit(gb);
    if (hdr->crop.enabled) {
        hdr->crop.left = dav2d_get_vlc(gb);
        hdr->crop.right = dav2d_get_vlc(gb);
        hdr->crop.top = dav2d_get_vlc(gb);
        hdr->crop.bottom = dav2d_get_vlc(gb);
    }
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-cropwindow[%d,l:%d,r:%d,t:%d,b:%d]: off=%u\n",
           hdr->crop.enabled,
           hdr->crop.left, hdr->crop.right,
           hdr->crop.top, hdr->crop.bottom,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    if (!hdr->reduced_still_picture_header) {
        hdr->max_display_model_info_present = dav2d_get_bit(gb);
        if (hdr->max_display_model_info_present)
            hdr->max_initial_display_delay = dav2d_get_bits(gb, 4);
        hdr->decoder_model_info_present = dav2d_get_bit(gb);
        hdr->max_decoder_buffer_delay = 70000;
        hdr->max_encoder_buffer_delay = 20000;
        if (hdr->decoder_model_info_present) {
            hdr->num_units_in_decoding_tick = dav2d_get_bits(gb, 32);
            hdr->max_decoder_model_present = dav2d_get_bit(gb);
            if (hdr->max_decoder_model_present) {
                hdr->max_decoder_buffer_delay = dav2d_get_vlc(gb);
                hdr->max_encoder_buffer_delay = dav2d_get_vlc(gb);
                hdr->max_low_delay_mode = dav2d_get_bit(gb);
            }
        } else
            hdr->num_units_in_decoding_tick = 1;
#if DEBUG_SEQ_HDR
        printf("SEQHDR: post-decodermodel[maxdisplaymodel:%d,decodermodel:%d]: off=%u\n",
               hdr->max_display_model_info_present,
               hdr->decoder_model_info_present,
               dav2d_get_bits_pos(gb) - init_bit_pos);
#endif
    }

    // by default, each layer can reference itself and all lower layers
    for (int m = 0; m <= hdr->max_mlayer_id; m++) {
        hdr->mlayer_dependencies[m] = (2 << m) - 1;
        for (int t = 0; t <= hdr->max_tlayer_id; t++)
            hdr->tlayer_dependencies[m][t] = (2 << t) - 1;
    }
    if (hdr->max_mlayer_id) {
        hdr->mlayer_dependency_present = dav2d_get_bit(gb);
        if (hdr->mlayer_dependency_present) {
            for (int m = 1; m <= hdr->max_mlayer_id; m++)
                hdr->mlayer_dependencies[m] = dav2d_get_bits(gb, m + 1);
        }
    }
    if (hdr->max_tlayer_id) {
        hdr->tlayer_dependency_present = dav2d_get_bit(gb);
        if (hdr->tlayer_dependency_present) {
            if (hdr->max_mlayer_id)
                hdr->multi_tlayer_dependency_map_present = dav2d_get_bit(gb);
            for (int m = 0; m <= hdr->max_mlayer_id; m++) {
                for (int t = 1; t <= hdr->max_tlayer_id; t++)
                    hdr->tlayer_dependencies[m][t] =
                        m && !hdr->multi_tlayer_dependency_map_present ?
                            hdr->tlayer_dependencies[0][t] : dav2d_get_bits(gb, t + 1);
            }
        }
    }

#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-layerdesc[%d]: off=%u\n",
           hdr->mlayer_dependency_present,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    hdr->sbsz = dav2d_get_bit(gb) ? DAV2D_SB_SIZE_256 :
                 dav2d_get_bit(gb) ? DAV2D_SB_SIZE_128 : DAV2D_SB_SIZE_64;
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-sbsz[%dx%d]: off=%u\n",
           64 << hdr->sbsz, 64 << hdr->sbsz,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    if (hdr->layout != DAV2D_PIXEL_LAYOUT_I400) {
        hdr->sdp = dav2d_get_bit(gb);
        if (hdr->sdp && !hdr->reduced_still_picture_header)
            hdr->ext_sdp = dav2d_get_bit(gb);
    }
    hdr->ext_partitions = dav2d_get_bit(gb);
    if (hdr->ext_partitions)
        hdr->uneven_4way_partitions = dav2d_get_bit(gb);
    hdr->max_pb_aspect_ratio_log2 = dav2d_get_bit(gb) ? 1 + dav2d_get_bit(gb) : 3;
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-partition[sdp:%d,extsdp:%d,extpart:%d,"
           "uneven4way:%d,maxpbaspectratio:%d]: off=%u\n",
           hdr->sdp, hdr->ext_sdp,
           hdr->ext_partitions, hdr->uneven_4way_partitions,
           hdr->max_pb_aspect_ratio_log2,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    hdr->segmentation.ext = dav2d_get_bit(gb);
    hdr->segmentation.info_present = dav2d_get_bit(gb);
    if (hdr->segmentation.info_present) {
        hdr->segmentation.adaptive = dav2d_get_bit(gb);
        parse_seg_info(&hdr->segmentation.d, gb, hdr->segmentation.ext);
    }
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-segmentation[extseg:%d,seginfo:%d]: off=%u\n",
           hdr->segmentation.ext, hdr->segmentation.info_present,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    hdr->intra_dip = dav2d_get_bit(gb); // data-driven intra prediction
    hdr->intra_edge_filter = dav2d_get_bit(gb);
    hdr->mrls = dav2d_get_bit(gb);
    hdr->cfl = dav2d_get_bit(gb);
    if (hdr->layout != DAV2D_PIXEL_LAYOUT_I400) {
        hdr->cfl_ds_filter_index = dav2d_get_bits(gb, 2);
        if (hdr->cfl_ds_filter_index == 3) hdr->cfl_ds_filter_index = 0;
    }
    hdr->mhccp = dav2d_get_bit(gb);
    hdr->ibp = dav2d_get_bit(gb);
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-intratools[dip:%d,edgefilter:%d,mrl:%d,cfl:%d,"
           "cfldsfilter:%d,mhccp:%d,ibp:%d]: off=%u\n",
           hdr->intra_dip,
           hdr->intra_edge_filter,
           hdr->mrls,
           hdr->cfl,
           hdr->cfl_ds_filter_index,
           hdr->mhccp,
           hdr->ibp,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    if (hdr->reduced_still_picture_header) {
        hdr->motion_modes = 1 << MM_TRANSLATION;
    } else {
        hdr->motion_modes = (1 << MM_TRANSLATION);
        for (int n = 2; n <= 16; n <<= 1)
            hdr->motion_modes |= n * dav2d_get_bit(gb);
        if (hdr->motion_modes & ~(1 << MM_TRANSLATION))
            hdr->frame_motion_modes_present = dav2d_get_bit(gb);
        if (hdr->motion_modes & (1 << MM_WARP_DELTA))
            hdr->six_param_warp_delta = dav2d_get_bit(gb);
        hdr->masked_compound = dav2d_get_bit(gb);
        hdr->ref_frame_mvs = dav2d_get_bit(gb);
        if (hdr->ref_frame_mvs)
            hdr->reduced_ref_frame_mvs_mode = dav2d_get_bit(gb);
        hdr->order_hint_n_bits = dav2d_get_bits(gb, 4) + 1;
#if DEBUG_SEQ_HDR
        printf("SEQHDR: post-interframetools[mm:%x,fmm:%d,6pwarp:%d,"
               "maskcomp:%d,refmvs:%d,redrefmvs:%d,pocbits:%d]: off=%u\n",
               hdr->motion_modes,
               hdr->frame_motion_modes_present,
               hdr->six_param_warp_delta,
               hdr->masked_compound,
               hdr->ref_frame_mvs,
               hdr->reduced_ref_frame_mvs_mode,
               hdr->order_hint_n_bits,
               dav2d_get_bits_pos(gb) - init_bit_pos);
#endif
    }

    hdr->refmv_bank = dav2d_get_bit(gb);
    hdr->drl_reorder = dav2d_get_bit(gb) ? DAV2D_OFF :
                       dav2d_get_bit(gb) ? DAV2D_ADAPTIVE : DAV2D_ON;
    if (hdr->reduced_still_picture_header) {
        hdr->ref_frames = 2;
        hdr->def_max_drl_bits = 1;
    } else {
        hdr->explicit_ref_frame_map = dav2d_get_bit(gb);
        hdr->ref_frames = dav2d_get_bit(gb) ? dav2d_get_bits(gb, 4) + 1 : 8;
        hdr->ref_frames_log2 = hdr->ref_frames <= 2 ? hdr->ref_frames - 1 :
                               1 + ulog2(hdr->ref_frames - 1);
        hdr->number_of_bits_for_lt_frame_id = dav2d_get_bits(gb, 3);
        hdr->def_max_drl_bits = dav2d_get_uniform(gb, 5) + 1;
        hdr->allow_frame_max_drl_bits = dav2d_get_bit(gb);
    }
    hdr->def_max_bvp_drl_bits = dav2d_get_uniform(gb, 3) + 1;
    hdr->allow_max_bvp_drl_bits = dav2d_get_bit(gb);
    if (!hdr->reduced_still_picture_header)
        hdr->num_same_ref_comp = dav2d_get_bits(gb, 2);
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-refs[bank:%d,drlreorder:%d,explrefmap:%d,"
           "nrefs:%d,nbitsltfid:%d,drlbits:%d,fdrlbits:%d,bvpdrlbits:%d,"
           "fbvpdrlbits:%d,numsamerefcomp:%d]: off=%u\n",
           hdr->refmv_bank,
           hdr->drl_reorder == DAV2D_ADAPTIVE ? 1 : 2 * hdr->drl_reorder,
           hdr->explicit_ref_frame_map,
           hdr->ref_frames,
           hdr->number_of_bits_for_lt_frame_id,
           hdr->def_max_drl_bits,
           hdr->allow_frame_max_drl_bits,
           hdr->def_max_bvp_drl_bits,
           hdr->allow_max_bvp_drl_bits,
           hdr->num_same_ref_comp,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    if (!hdr->reduced_still_picture_header) {
        hdr->tip = !dav2d_get_bit(gb) ? DAV2D_TIP_DISABLED :
                   !dav2d_get_bit(gb) ? DAV2D_TIP_REF_AND_OUTPUT :
                                        DAV2D_TIP_REF_ONLY;
        if (hdr->tip)
            hdr->tip_hole_fill = dav2d_get_bit(gb);
        hdr->mv_traj = dav2d_get_bit(gb);
    }
    hdr->bawp = dav2d_get_bit(gb);
    if (!hdr->reduced_still_picture_header) {
        hdr->cwp = dav2d_get_bit(gb);
        hdr->imp_msk_bld = dav2d_get_bit(gb);
        hdr->db_sub_pu = dav2d_get_bit(gb);
        if (hdr->tip == DAV2D_TIP_REF_AND_OUTPUT && hdr->db_sub_pu)
            hdr->tip_explicit_qp = dav2d_get_bit(gb);
    }
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-intertools1[tip:%d,tipholefill:%d,mvtraj:%d,bawp:%d,"
           "cwp:%d,impmskbld:%d,lfsubpu:%d,tipqp:%d]: off=%u\n",
           hdr->tip,
           hdr->tip_hole_fill,
           hdr->mv_traj,
           hdr->bawp,
           hdr->cwp,
           hdr->imp_msk_bld,
           hdr->db_sub_pu,
           hdr->tip_explicit_qp,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    if (!hdr->reduced_still_picture_header) {
        hdr->opfl_refine = dav2d_get_bits(gb, 2);
        hdr->refine_mv = dav2d_get_bit(gb);
        if (hdr->tip && (hdr->opfl_refine || hdr->refine_mv))
            hdr->tip_refine_mv = dav2d_get_bit(gb);
        hdr->bru = dav2d_get_bit(gb);
        hdr->adaptive_mvd = dav2d_get_bit(gb);
        hdr->mvd_sign_derive = dav2d_get_bit(gb);
        hdr->flex_mvres = dav2d_get_bit(gb);
        hdr->global_motion = dav2d_get_bit(gb);
        hdr->short_refresh_frame_flags = dav2d_get_bit(gb);
    }
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-intertools2[opflrefine:%d,refinemv:%d,tiprefinemv:%d,"
           "bru:%d,adaptivemvd:%d,mvdsignderive:%d,flexmvres:%d,gmv:%d,"
           "shortrefeshmsk:%d]: off=%u\n",
           hdr->opfl_refine,
           hdr->refine_mv,
           hdr->tip_refine_mv,
           hdr->bru,
           hdr->adaptive_mvd,
           hdr->mvd_sign_derive,
           hdr->flex_mvres,
           hdr->global_motion,
           hdr->short_refresh_frame_flags,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    if (hdr->reduced_still_picture_header) {
        hdr->screen_content_tools = DAV2D_ADAPTIVE;
        hdr->force_integer_mv = DAV2D_ADAPTIVE;
    } else {
        hdr->screen_content_tools =
            dav2d_get_bit(gb) ? DAV2D_ADAPTIVE : dav2d_get_bit(gb);
        hdr->force_integer_mv = hdr->screen_content_tools ?
                                dav2d_get_bit(gb) ? DAV2D_ADAPTIVE :
                                dav2d_get_bit(gb) : DAV2D_ADAPTIVE;
#if DEBUG_SEQ_HDR
        printf("SEQHDR: post-screentools[scc:%d,forceintmv:%d]: off=%u\n",
               hdr->screen_content_tools, hdr->force_integer_mv,
               dav2d_get_bits_pos(gb) - init_bit_pos);
#endif
    }

    hdr->fsc = dav2d_get_bit(gb);
    hdr->idtx_intra = hdr->fsc || dav2d_get_bit(gb);
    hdr->ist[0] = dav2d_get_bit(gb);
    hdr->ist[1] = dav2d_get_bit(gb);
    if (hdr->layout != DAV2D_PIXEL_LAYOUT_I400)
        hdr->chroma_dctonly = dav2d_get_bit(gb);
    if (!hdr->reduced_still_picture_header)
        hdr->inter_ddt = dav2d_get_bit(gb);
    hdr->reduced_tx_part_set = dav2d_get_bit(gb);
    if (hdr->layout != DAV2D_PIXEL_LAYOUT_I400)
        hdr->cctx = dav2d_get_bit(gb);
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-txgrptools[fsc:%d,idtxintra:%d,ist:%d,interist:%d,"
           "chromadctonly:%d,interddt:%d,reducedtxtpset:%d,cctx:%d]: off=%u\n",
           hdr->fsc,
           hdr->idtx_intra,
           hdr->ist[0],
           hdr->ist[1],
           hdr->chroma_dctonly,
           hdr->inter_ddt,
           hdr->reduced_tx_part_set,
           hdr->cctx,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    hdr->tcq = dav2d_get_bit(gb);
    if (hdr->tcq && !hdr->reduced_still_picture_header)
        hdr->tcq += dav2d_get_bit(gb);
    if (hdr->tcq != 1)
        hdr->parity_hiding = dav2d_get_bit(gb);
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-coef[tcq:%d,parityhiding:%d]: off=%u\n",
           hdr->tcq,
           hdr->parity_hiding,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    hdr->avg_cdf = hdr->reduced_still_picture_header || dav2d_get_bit(gb);
    if (hdr->avg_cdf)
        hdr->avg_cdf_type = hdr->reduced_still_picture_header || dav2d_get_bit(gb);
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-cdfbits[avgcdf:%d,cdftype:%d]: off=%u\n",
           hdr->avg_cdf, hdr->avg_cdf_type,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    if (hdr->layout != DAV2D_PIXEL_LAYOUT_I400)
        hdr->separate_uv_delta_q = dav2d_get_bit(gb);
    hdr->equal_ac_dc_q = dav2d_get_bit(gb);
    if (!hdr->equal_ac_dc_q) {
        hdr->base_ydc_dq = dav2d_get_bits(gb, 5) - 23;
        hdr->ydc_dq_enabled = dav2d_get_bit(gb);
    }
    if (hdr->layout != DAV2D_PIXEL_LAYOUT_I400) {
        if (!hdr->equal_ac_dc_q) {
            hdr->base_uvdc_dq = dav2d_get_bits(gb, 5) - 23;
            hdr->uvdc_dq_enabled = dav2d_get_bit(gb);
        }
        hdr->base_uvac_dq = dav2d_get_bits(gb, 5) - 23;
        hdr->uvac_dq_enabled = dav2d_get_bit(gb);
        if (hdr->equal_ac_dc_q)
            hdr->base_uvdc_dq = hdr->base_uvac_dq;
    }
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-quantflags[sepuvdq:%d,aceqdc:%d,ydcdq:%d,"
           "fydcdq:%d,uvdcdq:%d,fuvdcdq:%d,uvacdq:%d,fuvacdq:%d]: off=%u\n",
           hdr->separate_uv_delta_q,
           hdr->equal_ac_dc_q,
           hdr->base_ydc_dq,
           hdr->ydc_dq_enabled,
           hdr->base_uvdc_dq,
           hdr->uvdc_dq_enabled,
           hdr->base_uvac_dq,
           hdr->uvac_dq_enabled,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    hdr->disable_loopfilters_across_tiles = dav2d_get_bit(gb);
    hdr->cdef = dav2d_get_bit(gb);
    hdr->gdf = dav2d_get_bit(gb);
    if (hdr->gdf && !hdr->sbsz)
        hdr->gdf_unit_matches_sbsz = dav2d_get_bit(gb);
    hdr->restoration = dav2d_get_bit(gb);

    if (hdr->restoration) {
        unsigned no_pc_wiener = dav2d_get_bit(gb);
        unsigned no_ns_wiener_y = dav2d_get_bit(gb);
        hdr->rst_disable_mask[0] = (no_ns_wiener_y << 1) | no_pc_wiener;
        if (dav2d_get_bit(gb)) {
            hdr->rst_disable_mask[1] = (dav2d_get_bit(gb) << 1) | 1;
        } else {
            hdr->rst_disable_mask[1] = hdr->rst_disable_mask[0] | 1;
        }
    }
    hdr->ccso = dav2d_get_bit(gb);
    if (hdr->ccso)
        hdr->ccso_unit_matches_sbsz = dav2d_get_bit(gb);
    hdr->cdef_on_skiptx = hdr->reduced_still_picture_header ? DAV2D_ADAPTIVE :
                          dav2d_get_bit(gb) ? 1 :
                          dav2d_get_bit(gb) ? 0 : DAV2D_ADAPTIVE;
    hdr->df_par_bits = 2 + dav2d_get_bits(gb, 2);
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-inloopfilters[disablelfacrosstiles:%d,cdef:%d,gdf:%d,rst:%d,"
           "lrdisablemsk:%d,%d,cccso:%d,cdefonskiptxfm:%d,dfparbits:%d]: off=%u\n",
           hdr->disable_loopfilters_across_tiles,
           hdr->cdef,
           hdr->gdf,
           hdr->restoration,
           hdr->rst_disable_mask[0] << 1,
           hdr->rst_disable_mask[1] << 1,
           hdr->ccso,
           hdr->cdef_on_skiptx,
           hdr->df_par_bits,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    hdr->tiling.present = dav2d_get_bit(gb);
    if (hdr->tiling.present) {
        hdr->tiling.present += dav2d_get_bit(gb);
        parse_tile_info(&hdr->tiling.t, gb, 1, hdr->sbsz, hdr->sbsz,
                        hdr->max_width, hdr->max_height, hdr->level, hdr->tier);
    }
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-tileinfo[%d,%dx%d]: off=%u\n",
           hdr->tiling.present,
           hdr->tiling.t.cols,
           hdr->tiling.t.rows,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    hdr->film_grain_present = dav2d_get_bit(gb);
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-filmgrain[%d]: off=%u\n",
           hdr->film_grain_present,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    // extension is all bits until the trailing one, so
    // since we don't care about the contents anyway, we
    // can skip & ignore it if we don't care about strict
    // conformance
    if (!gb->error && !strict_std_compliance && !DEBUG_SEQ_HDR) return 0;

    const int has_extension = dav2d_get_bit(gb);
    ptrdiff_t extension_bits = 0;
    if (has_extension && read_extension_bits(gb, &extension_bits))
        goto error;
#if DEBUG_SEQ_HDR
    printf("SEQHDR: post-extension[%d,nbits=%td]: off=%u\n",
           has_extension, extension_bits,
           dav2d_get_bits_pos(gb) - init_bit_pos);
#endif

    return check_trailing_bits(gb, strict_std_compliance);

error:
    return DAV2D_ERR(EINVAL);
}

int dav2d_parse_sequence_header(Dav2dSequenceHeader *const out,
                                const uint8_t *const ptr, const size_t sz)
{
    validate_input_or_ret(out != NULL, DAV2D_ERR(EINVAL));
    validate_input_or_ret(ptr != NULL, DAV2D_ERR(EINVAL));
    validate_input_or_ret(sz > 0 && sz <= SIZE_MAX / 2, DAV2D_ERR(EINVAL));

    GetBits gb;
    dav2d_init_get_bits(&gb, ptr, sz);
    int res = DAV2D_ERR(ENOENT);

    do {
        const size_t len = dav2d_get_uleb128(&gb);
        if (len > (size_t)(gb.ptr_end - gb.ptr)) return DAV2D_ERR(EINVAL);
        const uint8_t *const obu_end = gb.ptr + len;

        const int has_extension = dav2d_get_bit(&gb);
        const enum Dav2dObuType type = dav2d_get_bits(&gb, 5);
        dav2d_get_bits(&gb, 2 + 8 * has_extension); // tlayer_id, mlayer_id, xlayer_id

        if (type == DAV2D_OBU_SEQ_HDR) {
            if ((res = parse_seq_hdr(out, &gb, 0)) < 0) return res;
            dav2d_bytealign_get_bits(&gb);
        }

        if (gb.error || gb.ptr > obu_end) return DAV2D_ERR(EINVAL);
        assert(gb.state == 0 && gb.bits_left == 0);
        gb.ptr = obu_end;
    } while (gb.ptr < gb.ptr_end);

    return res;
}

static int read_frame_size(Dav2dContext *const c, GetBits *const gb) {
    Dav2dFrameHeader *const hdr = c->frame_hdr;

    if (hdr->frame_size_override && hdr->frame_type == DAV2D_FRAME_TYPE_INTER) {
        for (int i = 0; i < hdr->n_ref_frames; i++) {
            if (dav2d_get_bit(gb)) {
                const Dav2dThreadPicture *const ref = &c->refs[hdr->refidx[i]].p;
                if (!ref->p.frame_hdr) return -1;
                const Dav2dFrameHeader *const refhdr = ref->p.frame_hdr;
                hdr->width = refhdr->width;
                hdr->height = refhdr->height;
                return 0;
            }
        }
    }

    const Dav2dSequenceHeader *const seqhdr = c->seq_hdr;
    const Dav2dMultiFrameHeader *const mfh = hdr->multi_frame_hdr_id ?
        c->multi_frame_hdrs[hdr->multi_frame_hdr_id] : NULL;
    if (hdr->frame_size_override) {
        hdr->width = dav2d_get_bits(gb, seqhdr->width_n_bits) + 1;
        hdr->height = dav2d_get_bits(gb, seqhdr->height_n_bits) + 1;
    } else if (mfh && mfh->size.present) {
        hdr->width = mfh->size.width;
        hdr->height = mfh->size.height;
    } else {
        hdr->width = seqhdr->max_width;
        hdr->height = seqhdr->max_height;
    }
    return 0;
}

static int mlayer_depends_on(const Dav2dSequenceHeader *const seqhdr,
                             const int a, const int b)
{
    if (a == b) return 1;
    if (!seqhdr->mlayer_dependency_present) return a > b;
    unsigned seen = 1U << a, todo = seen;
    while (todo) {
        const int m = ctz(todo);
        if (m == b) return 1;
        const unsigned deps = seqhdr->mlayer_dependencies[m] & ~seen;
        seen |= deps;
        todo = (todo & (todo - 1)) | deps;
    }
    return 0;
}

static int is_ltr_ref(const Dav2dFrameHeader *const hdr,
                      const Dav2dFrameHeader *const refhdr)
{
    for (int n = 0; n < hdr->n_ltr_refs; n++)
        if (refhdr->ltr_id == hdr->ltr_refs[n]) return 1;
    return 0;
}

static int get_ref_frames(Dav2dContext *const c, const int have_resolution) {
    const Dav2dSequenceHeader *const seqhdr = c->seq_hdr;
    Dav2dFrameHeader *const hdr = c->frame_hdr;
    struct Score {
        int score;
        int poc;
        int pocdiff;
        uint16_t qidx;
        uint8_t mlayer;
        int8_t res_ratio_log2;
    } ref_info[DAV2D_NUM_REF_FRAMES];
    uint8_t sort_idx[DAV2D_NUM_REF_FRAMES];
    int n_refs = 0, have_fwd_refs = 0;
    const unsigned poc = hdr->frame_offset;
    for (int n = 0; n < DAV2D_NUM_REF_FRAMES && !have_fwd_refs; n++) {
        if (!c->refs[n].p.p.frame_hdr) continue;
        have_fwd_refs = get_poc_diff(seqhdr->order_hint_n_bits, poc,
                                     c->refs[n].p.p.frame_hdr->frame_offset) < 0;
    }
    const int mlayer = hdr->mlayer_id, tlayer = hdr->tlayer_id;
    const int w = hdr->width, h = hdr->height;
    int minq = 512, maxq = -1;
    const Dav2dFrameHeader *last_refhdr = NULL;
    for (int n = 0; n < DAV2D_NUM_REF_FRAMES; n++) {
        struct Score *const r = &ref_info[n];
        const Dav2dFrameHeader *const refhdr = c->refs[n].p.p.frame_hdr;
        if (!refhdr || refhdr == last_refhdr) continue;
        if (seqhdr->tlayer_dependency_present) {
            if (!(seqhdr->tlayer_dependencies[mlayer][tlayer] & (1 << refhdr->tlayer_id)))
                continue;
        } else {
            if (tlayer < refhdr->tlayer_id) continue;
        }
        r->mlayer = refhdr->mlayer_id;
        if (seqhdr->mlayer_dependency_present) {
            if (!(seqhdr->mlayer_dependencies[mlayer] & (1 << r->mlayer)))
                continue;
        } else {
            if (mlayer < r->mlayer) continue;
        }
        if (have_resolution &&
            (2 * w < refhdr->width || 2 * h < refhdr->height ||
             w > 16 * refhdr->width || h > 16 * refhdr->height))
        {
            continue;
        }
        r->res_ratio_log2 = -ulog2(refhdr->width * refhdr->height);
        r->poc = refhdr->frame_offset;
        r->pocdiff = get_poc_diff(seqhdr->order_hint_n_bits, poc, r->poc);
        r->qidx = refhdr->quant.yac;
        const int tdist = abs(r->pocdiff) + mlayer - r->mlayer;
        r->score = have_fwd_refs ? (tdist << 6) :
                   128 - (128 >> (imin(tdist, 6))) + imax(tdist - 6, 0);
        r->score += r->res_ratio_log2 * (1 << 5) + r->qidx;
        int m;
        for (m = 0; m < n_refs; m++) {
            const struct Score *const r2 = &ref_info[sort_idx[m]];
            if (r->score == r2->score && r->poc == r2->poc &&
                r->mlayer == r2->mlayer)
            {
                break;
            }
        }
        if (m < n_refs) continue; // ref already exists
        maxq = imax(r->qidx, maxq);
        minq = imin(r->qidx, minq);
        for (; m > 0; m--) {
            const int idx = sort_idx[m - 1];
            const struct Score *const r2 = &ref_info[idx];
            if (r2->score <= r->score) break;
            sort_idx[m] = idx;
        }
        sort_idx[m] = n;
        last_refhdr = refhdr;
        n_refs++;
    }

    if (n_refs > 7) {
        const int q_thr = (maxq + minq + 1) >> 1;
        int maxpocdiff[2] = { 0, 0 }, num[2] = { 0, 0 };
        int furthest_idx[2] = { 7, 7 };
        for (int n = 0; n < n_refs; n++) {
            const struct Score *const r = &ref_info[sort_idx[n]];
            if (r->qidx < q_thr) continue;
            if (r->pocdiff > 0) {
                if (r->pocdiff > maxpocdiff[0]) {
                    maxpocdiff[0] = r->pocdiff;
                    furthest_idx[0] = n;
                }
                num[0]++;
            } else if (r->pocdiff < 0) {
                if (r->pocdiff < maxpocdiff[1]) {
                    maxpocdiff[1] = r->pocdiff;
                    furthest_idx[1] = n;
                }
                num[1]++;
            }
        }
        const int idx = num[0] > num[1] ? furthest_idx[0] :
                        num[0] < num[1] ? furthest_idx[1] :
                        furthest_idx[maxpocdiff[0] < -maxpocdiff[1]];
        if (idx < 7) {
            memmove(&sort_idx[idx], &sort_idx[idx + 1], 7 - idx);
            sort_idx[7] = idx;
        }
    }

    const int n_total = imin(7, n_refs);
    for (int n = 0; n < n_total; n++)
        hdr->refidx[n] = sort_idx[n];

    return n_total;
}

static void find_tip_ref_frames(const Dav2dContext *const c,
                                Dav2dFrameHeader *const hdr,
                                const Dav2dSequenceHeader *const seqhdr)
{
    // tip
    const int n_refs = hdr->n_ref_frames;
    if (n_refs == 1) {
        hdr->tip.ref[0] = hdr->tip.ref[1] = 0;
        return;
    }

    const unsigned poc = hdr->frame_offset;
    const int nbits = seqhdr->order_hint_n_bits;
    uint8_t order[7];
    unsigned refpoc[7];
    int n_past = 0, n_future = 0;
    for (int n = 0; n < n_refs; n++) {
        refpoc[n] = c->refs[hdr->refidx[n]].p.p.frame_hdr->frame_offset;
        const int dist = get_poc_diff(nbits, refpoc[n], poc);
        n_past += dist < 0;
        n_future += dist > 0;
        int cur = n;
        for (int m = 0; m < n; m++)
            if (get_poc_diff(nbits, refpoc[cur], refpoc[order[m]]) < 0) {
                const int tmp = order[m];
                order[m] = cur;
                cur = tmp;
            }
        order[n] = cur;
    }
    if (n_past && n_future) {
        // temporally mixed refs, select the closest past and the next one
        hdr->tip.ref[0] = order[n_past - 1];
        hdr->tip.ref[1] = order[n_past];
    } else if (n_past >= 2) {
        // select the nearest 2 past refs
        hdr->tip.ref[0] = order[n_past - 1];
        hdr->tip.ref[1] = order[n_past - 2];
    } else {
        // all refs are in the future (or have the same POC), select the
        // nearest (first) 2
        hdr->tip.ref[0] = order[0];
        hdr->tip.ref[1] = order[1];
    }
}

static int derive_pri_sec_ref(const Dav2dContext *const c) {
    const Dav2dSequenceHeader *const seqhdr = c->seq_hdr;
    Dav2dFrameHeader *const hdr = c->frame_hdr;
    struct {
        int poc;
        int16_t qdiff;
        uint8_t idx, res_log2;
    } cand[2] = {
        { -1, INT16_MAX, DAV2D_PRIMARY_REF_NONE, 0 },
        { -1, INT16_MAX, DAV2D_PRIMARY_REF_NONE, 0 },
    };
    const int qidx = hdr->quant.yac, poc = hdr->frame_offset;
    const int nbits = seqhdr->order_hint_n_bits;
    for (int i = 0; i < hdr->n_ref_frames; i++) {
        const Dav2dFrameHeader *const refhdr = c->refs[hdr->refidx[i]].p.p.frame_hdr;
        if (!refhdr || refhdr->frame_type != DAV2D_FRAME_TYPE_INTER) continue;
        int j; // only the first slot holding a frame is a candidate
        for (j = 0; j < hdr->refidx[i]; j++)
            if (c->refs[j].p.p.frame_hdr == refhdr) break;
        if (j < hdr->refidx[i]) continue;
        const int qdiff = abs(refhdr->quant.yac - qidx);
        const int ref_poc = refhdr->frame_offset;
        const int res_log2 = ulog2(refhdr->width * refhdr->height);
        for (int n = 0; n < 2; n++) {
            if (qdiff > cand[n].qdiff) continue;
            if (qdiff == cand[n].qdiff) {
                const int score = abs(get_poc_diff(nbits, poc, ref_poc)) -
                                  abs(get_poc_diff(nbits, poc, cand[n].poc)) +
                                  (cand[n].res_log2 - res_log2) * 2;
                if (score > 0 ||
                    (!score && get_poc_diff(nbits, ref_poc, cand[n].poc) <= 0))
                {
                    continue;
                }
            }
            if (!n) cand[1] = cand[0];
            cand[n].poc = ref_poc;
            cand[n].qdiff = qdiff;
            cand[n].idx = i;
            cand[n].res_log2 = res_log2;
            break;
        }
    }
    const int refs[2] = { cand[0].idx, cand[1].idx };

    if (!hdr->primary_ref_signaled) {
        hdr->primary_ref_frame = refs[0];
    } else if (hdr->primary_ref_frame != DAV2D_PRIMARY_REF_NONE &&
               hdr->primary_ref_frame >= hdr->n_ref_frames)
    {
        return DAV2D_ERR(EINVAL);
    }
    const int pri = hdr->primary_ref_frame;
    hdr->secondary_ref_frame = pri == DAV2D_PRIMARY_REF_NONE ? DAV2D_PRIMARY_REF_NONE :
        pri == refs[0] || (refs[1] != pri && refs[1] != DAV2D_PRIMARY_REF_NONE) ?
        refs[1] : refs[0];
    return 0;
}

static NOINLINE void parse_tile_info_frmhdr(Dav2dFrameHeader *const hdr,
                                            const Dav2dSequenceHeader *const seqhdr,
                                            GetBits *const gb)
{
    // tile data
    hdr->sbsz = IS_INTER_OR_SWITCH(hdr) ? seqhdr->sbsz : !!seqhdr->sbsz;
    int sbmul, reuse_allowed = 0;
    const int sbsz_min1 = (64 << hdr->sbsz) - 1;
    const int sbsz_log2 = 6 + hdr->sbsz;
    const int sbw = (hdr->width + sbsz_min1) >> sbsz_log2;
    const int sbh = (hdr->height + sbsz_min1) >> sbsz_log2;
    if (seqhdr->tiling.present) {
        if (!seqhdr->tiling.t.uniform) {
            const int seq_sbsz_min1 = (64 << seqhdr->sbsz) - 1;
            const int seq_sbsz_log2 = 6 + seqhdr->sbsz;
            const int seq_sbw = (seqhdr->max_width + seq_sbsz_min1) >> seq_sbsz_log2;
            const int seq_sbh = (seqhdr->max_height + seq_sbsz_min1) >> seq_sbsz_log2;
            reuse_allowed = seq_sbw == sbw && seq_sbh == sbh;
        } else {
            const int log2_cols = seqhdr->tiling.t.log2_cols, cols = 1 << log2_cols;
            const int log2_rows = seqhdr->tiling.t.log2_rows, rows = 1 << log2_rows;
            const int tile_w = (sbw + cols - 1) >> log2_cols;
            const int tile_h = (sbh + rows - 1) >> log2_rows;
            reuse_allowed = tile_w * (cols - 1) < sbw && tile_h * (rows - 1) < sbh;

        }
    }
    if (reuse_allowed && (seqhdr->tiling.present == 1 ||
                          (seqhdr->tiling.present == DAV2D_ADAPTIVE &&
                           dav2d_get_bit(gb))))
    {
        hdr->tiling.t = seqhdr->tiling.t;
        sbmul = 1 + (hdr->sbsz != seqhdr->sbsz);
        assert(sbmul == 1 || (hdr->sbsz == DAV2D_SB_SIZE_128 &&
                              seqhdr->sbsz == DAV2D_SB_SIZE_256 &&
                              IS_KEY_OR_INTRA(hdr)));
        if (hdr->tiling.t.uniform) {
            // only the number of tiles is reused; the tile distribution is
            // recalculated based on the (possibly scaled) frame size
            Dav2dTileInfo *const t = &hdr->tiling.t;
            t->cols = calc_uniform_tiles(t->col_start_sb, &t->log2_cols,
                                         sbmul, seqhdr->sbsz, hdr->width);
            t->rows = calc_uniform_tiles(t->row_start_sb, &t->log2_rows,
                                         sbmul, seqhdr->sbsz, hdr->height);
            t->col_start_sb[t->cols] = sbw;
            t->row_start_sb[t->rows] = sbh;
        }
    } else {
        sbmul = seqhdr->sbsz == DAV2D_SB_SIZE_256 && IS_KEY_OR_INTRA(hdr) ? 2 : 1;
        parse_tile_info(&hdr->tiling.t, gb, sbmul, hdr->sbsz, seqhdr->sbsz,
                        hdr->width, hdr->height, seqhdr->level, seqhdr->tier);
    }
    if (sbmul == 2) {
        hdr->tiling.t.row_start_sb[hdr->tiling.t.rows] = (hdr->height + 127) >> 7;
        hdr->tiling.t.col_start_sb[hdr->tiling.t.cols] = (hdr->width + 127) >> 7;
    }
}

static void rescale_matrix(int32_t *const dm, const int32_t *const sm,
                           int in_dist, int out_dist)
{
    if (!in_dist) {
        memcpy(dm, dav2d_default_wm_params.matrix, sizeof(int32_t) * 6);
        return;
    }
    int shift, inv_in_dist = dav2d_resolve_divisor_32(abs(in_dist), &shift);
    if (inv_in_dist >= 512) {
        inv_in_dist >>= 1;
        shift--;
    }
    if (in_dist < 0) inv_in_dist = -inv_in_dist;
    const int rnd = (1 << shift) >> 1;
    for (int n = 0; n < 2; n++) {
        const int r = iclip(sm[n], -0x400000, 0x400000) * inv_in_dist;
        const int t = ((r + rnd - (r < 0)) >> shift) * out_dist;
        const int d = (t + 0x1000 - (t < 0)) & ~0x1fff;
        dm[n] = iclip(d, -0x7ffe000, +0x7ffe000);
    }
    for (int n = 2; n < 6; n++) {
        const int b = 0x10000 * ((unsigned) (n - 3) > 1U);
        const int r = (sm[n] - b) * inv_in_dist;
        const int t = ((r + rnd - (r < 0)) >> shift) * out_dist;
        const int d = (t + 32 - (t < 0)) & ~63;
        dm[n] = b + iclip(d, -0x7fc0, +0x7fc0);
    }
}

static int parse_frame_hdr(Dav2dContext *const c, GetBits *const gb,
                           const enum Dav2dObuType obu_type)
{
#define DEBUG_FRAME_HDR 0

#if DEBUG_FRAME_HDR
    const uint8_t *const init_ptr = &gb->ptr[-!!(gb->bits_left & 7)];
#endif
    const Dav2dSequenceHeader *const seqhdr = c->seq_hdr;
    Dav2dFrameHeader *const hdr = c->frame_hdr;

    if (seqhdr->reduced_still_picture_header &&
        obu_type != DAV2D_OBU_CLOSED_LOOP_KF)
    {
        goto error;
    }

    const unsigned mfh_id = obu_type == DAV2D_OBU_BRIDGE ? 0 : dav2d_get_vlc(gb);
    if (mfh_id >= DAV2D_MAX_MFH_NUM) goto error;
    hdr->multi_frame_hdr_id = mfh_id;

    const Dav2dMultiFrameHeader *mfh = NULL;
    int seqhdr_idx;
    if (hdr->multi_frame_hdr_id) {
        mfh = c->multi_frame_hdrs[hdr->multi_frame_hdr_id];
        if (!mfh) goto error;
        seqhdr_idx = mfh->seq_hdr_id;
    }
    else seqhdr_idx = dav2d_get_vlc(gb);

    if (seqhdr_idx != seqhdr->id) goto error;
#if DEBUG_FRAME_HDR
    printf("HDR: post-ids[f:%d,s:%d]: off=%td\n",
           hdr->multi_frame_hdr_id, seqhdr->id,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    hdr->show_existing_frame = obu_type == DAV2D_OBU_SEF ||
                               obu_type == DAV2D_OBU_LEADING_SEF;
    if (hdr->show_existing_frame) {
        hdr->existing_frame_idx = dav2d_get_bits0(gb, seqhdr->ref_frames_log2);
        if (hdr->existing_frame_idx >= seqhdr->ref_frames ||
            !c->refs[hdr->existing_frame_idx].p.p.frame_hdr)
        {
            goto error;
        }
        const int poc =
            c->refs[hdr->existing_frame_idx].p.p.frame_hdr->frame_offset;
        if (!dav2d_get_bit(gb)) {
            const int cpoc = dav2d_get_bits(gb, seqhdr->order_hint_n_bits);
            if (cpoc != poc) goto error;
        }
#if DEBUG_FRAME_HDR
        printf("HDR: post-existing_frame_idx[%d,poc=%d]: off=%td\n",
               hdr->existing_frame_idx, poc,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
        if (seqhdr->film_grain_present) {
            hdr->film_grain.present = seqhdr->reduced_still_picture_header ||
                                      dav2d_get_bit(gb);
            if (hdr->film_grain.present) {
                hdr->film_grain.id = dav2d_get_bits(gb, 3);
                hdr->film_grain.seed = dav2d_get_bits(gb, 16);
                if (c->strict_std_compliance && !c->fgm[hdr->film_grain.id])
                    goto error;
            }
#if DEBUG_FRAME_HDR
            printf("HDR: post-filmgrain[%d]: off=%td\n",
                   hdr->film_grain.present,
                   (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
        }
        return 0;
    }

    if (seqhdr->reduced_still_picture_header) {
        hdr->frame_type = DAV2D_FRAME_TYPE_KEY;
        hdr->show_immediate = 1;
    } else {
        switch (obu_type) {
        case DAV2D_OBU_CLOSED_LOOP_KF:
        case DAV2D_OBU_OPEN_LOOP_KF:
            hdr->frame_type = DAV2D_FRAME_TYPE_KEY;
            break;
        case DAV2D_OBU_RAS:
        case DAV2D_OBU_SWITCH:
            hdr->frame_type = DAV2D_FRAME_TYPE_SWITCH;
            hdr->restricted_prediction_switch = dav2d_get_bit(gb);
            break;
        default:
            if (!dav2d_get_bit(gb)) {
                hdr->frame_type = DAV2D_FRAME_TYPE_INTRA;
                break;
            }
            // fall-through
        case DAV2D_OBU_LEADING_TIP:
        case DAV2D_OBU_TIP:
        case DAV2D_OBU_BRIDGE:
            hdr->frame_type = DAV2D_FRAME_TYPE_INTER;
            break;
        }
        hdr->ltr_id = -1;
        if (hdr->frame_type == DAV2D_FRAME_TYPE_KEY) {
            if (seqhdr->number_of_bits_for_lt_frame_id)
                hdr->ltr_id =
                    dav2d_get_bits(gb, seqhdr->number_of_bits_for_lt_frame_id) - 1;
        }
        if (obu_type == DAV2D_OBU_RAS || obu_type == DAV2D_OBU_OPEN_LOOP_KF) {
            if (seqhdr->number_of_bits_for_lt_frame_id) {
                hdr->n_ltr_refs = dav2d_get_bits(gb, 3);
                for (int n = 0; n < hdr->n_ltr_refs; n++) {
                    assert(n < (int)ARRAY_SIZE(hdr->ltr_refs));
                    hdr->ltr_refs[n] =
                        dav2d_get_bits(gb, seqhdr->number_of_bits_for_lt_frame_id);
                    int found = 0;
                    for (int i = 0; i < seqhdr->ref_frames && !found; i++) {
                        const Dav2dFrameHeader *const refhdr = c->refs[i].p.p.frame_hdr;
                        found = refhdr && refhdr->ltr_id == hdr->ltr_refs[n];
                    }
                    if (!found) goto error;
                }
            }
        }
        if (obu_type != DAV2D_OBU_BRIDGE) {
            if (obu_type != DAV2D_OBU_OPEN_LOOP_KF)
                hdr->show_immediate = dav2d_get_bit(gb);
            if (!hdr->show_immediate && !seqhdr->monotonic)
                hdr->show_implicit = dav2d_get_bit(gb);
        }
#if DEBUG_FRAME_HDR
        printf("HDR: post-frametype_bits[type:%d,ltrid:%d,show:%d|%d]: off=%td\n",
               hdr->frame_type, hdr->ltr_id,
               hdr->show_immediate, hdr->show_implicit,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }

    hdr->primary_ref_frame = DAV2D_PRIMARY_REF_NONE;
    if (!seqhdr->reduced_still_picture_header) {
        hdr->frame_size_override = hdr->frame_type == DAV2D_FRAME_TYPE_SWITCH ?
                                   1 : dav2d_get_bit(gb);
        hdr->coded_frame_offset = dav2d_get_bits(gb, seqhdr->order_hint_n_bits);
        int this_poc = hdr->coded_frame_offset;
        if (obu_type != DAV2D_OBU_CLOSED_LOOP_KF) {
            int max_poc = 0;
            for (int n = 0; n < DAV2D_NUM_REF_FRAMES; n++) {
                const Dav2dFrameHeader *const ref_hdr = c->refs[n].p.p.frame_hdr;
                if (!ref_hdr ||
                    !(ref_hdr->show_immediate || ref_hdr->show_implicit))
                {
                    continue;
                }
                max_poc = umax(max_poc, ref_hdr->frame_offset);
            }
            const int range = 1 << seqhdr->order_hint_n_bits;
            const int hrange = range >> 1;
            if (max_poc - this_poc >= hrange)
                this_poc += (max_poc - this_poc + hrange) & ~(range - 1);
        }
        hdr->frame_offset = this_poc;
        if (this_poc >= (1 << 30)) goto error; // limit copied from AVM

        int did_signal_pri_ref = -1;
        if (hdr->frame_type == DAV2D_FRAME_TYPE_INTER) {
            hdr->primary_ref_signaled = did_signal_pri_ref = dav2d_get_bit(gb);
            if (obu_type != DAV2D_OBU_LEADING_TIP && obu_type != DAV2D_OBU_TIP)
                hdr->no_cross_frame_context = dav2d_get_bit(gb);
            if (did_signal_pri_ref)
                hdr->primary_ref_frame = dav2d_get_bits(gb, 3);
        }
#if DEBUG_FRAME_HDR
        printf("HDR: post-frame_size_override_flag[%d,poc:%d,p_ref:%d|%d]: off=%td\n",
               hdr->frame_size_override, hdr->coded_frame_offset, did_signal_pri_ref,
               hdr->primary_ref_frame, (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }

    // FIXME special cases for bridge frames
    if (obu_type == DAV2D_OBU_RAS && !seqhdr->max_mlayer_id) {
        hdr->refresh_frame_flags = (1 << seqhdr->ref_frames) - 1;
        for (int i = 0; i < seqhdr->ref_frames; i++) {
            const Dav2dFrameHeader *const refhdr = c->refs[i].p.p.frame_hdr;
            if (refhdr && is_ltr_ref(hdr, refhdr))
                hdr->refresh_frame_flags &= ~(1 << i);
        }
    } else if (obu_type == DAV2D_OBU_CLOSED_LOOP_KF && !seqhdr->max_mlayer_id) {
        hdr->refresh_frame_flags = (1 << seqhdr->ref_frames) - 1;
    } else if (obu_type == DAV2D_OBU_OPEN_LOOP_KF || obu_type == DAV2D_OBU_CLOSED_LOOP_KF) {
        if (seqhdr->short_refresh_frame_flags) {
            const int refresh_idx = dav2d_get_bits0(gb, seqhdr->ref_frames_log2);
            if (refresh_idx >= seqhdr->ref_frames) goto error;
            hdr->refresh_frame_flags = 1 << refresh_idx;
        } else {
            hdr->refresh_frame_flags = dav2d_get_bits(gb, seqhdr->ref_frames);
        }
    } else if (hdr->frame_type != DAV2D_FRAME_TYPE_SWITCH &&
               seqhdr->short_refresh_frame_flags)
    {
        const int refresh = dav2d_get_bit(gb);
        if (refresh) {
            const int refresh_idx = dav2d_get_bits0(gb, seqhdr->ref_frames_log2);
            if (refresh_idx >= seqhdr->ref_frames) goto error;
            hdr->refresh_frame_flags = 1 << refresh_idx;
        }
    } else {
        hdr->refresh_frame_flags = dav2d_get_bits(gb, seqhdr->ref_frames);
    }
#if DEBUG_FRAME_HDR
    printf("HDR: post-refresh_frame_flags[%x]: off=%td\n",
           hdr->refresh_frame_flags,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    if (obu_type == DAV2D_OBU_RAS) {
        for (int i = 0; i < seqhdr->ref_frames; i++) {
            const Dav2dFrameHeader *const refhdr = c->refs[i].p.p.frame_hdr;
            if (refhdr && !mlayer_depends_on(seqhdr, refhdr->mlayer_id, hdr->mlayer_id))
                continue;
            if (refhdr && is_ltr_ref(hdr, refhdr))
                c->invalid_refs &= ~(1 << i);
            else
                c->invalid_refs |= 1 << i;
        }
    }

    int explicit_ref_frame_map;
    if (IS_INTER_OR_SWITCH(hdr)) {
        explicit_ref_frame_map = obu_type == DAV2D_OBU_BRIDGE ? 0 :
            hdr->frame_type == DAV2D_FRAME_TYPE_SWITCH ||
            (seqhdr->explicit_ref_frame_map && dav2d_get_bit(gb));

        if (explicit_ref_frame_map) {
            // explicit ref frame signaling
            hdr->n_ref_frames = dav2d_get_bits(gb, 3);
            if (hdr->n_ref_frames > imin(7, seqhdr->ref_frames)) goto error;
            for (unsigned n = 0; n < hdr->n_ref_frames; n++) {
                assert(n < ARRAY_SIZE(hdr->refidx)); // fixes a compiler warning
                hdr->refidx[n] = dav2d_get_bits0(gb, seqhdr->ref_frames_log2);
                if (hdr->refidx[n] >= seqhdr->ref_frames) goto error;
            }
        } else {
            // implicit ref frame scoring (this will fill hdr->refidx[])
            hdr->n_ref_frames = get_ref_frames(c, 0);
        }
        if (!hdr->n_ref_frames) goto error;
        const unsigned poc = hdr->frame_offset;
        for (int n = 0; n < hdr->n_ref_frames; n++) {
            if (!c->refs[hdr->refidx[n]].p.p.frame_hdr) goto error;
            const int pocdiff =
                get_poc_diff(seqhdr->order_hint_n_bits, poc,
                             c->refs[hdr->refidx[n]].p.p.frame_hdr->frame_offset);
            hdr->has_future_refs |= pocdiff < 0;
            hdr->has_past_refs |= pocdiff > 0;
        }
        hdr->has_bothside_refs = hdr->has_future_refs && hdr->has_past_refs;
#if DEBUG_FRAME_HDR
        printf("HDR: post-refs[explicit:%d,refs:", explicit_ref_frame_map);
        for (int n = 0; n < hdr->n_ref_frames; n++)
            printf(n ? ",%d" : "%d", hdr->refidx[n]);
        printf("]: off=%td\n", (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }

    if (read_frame_size(c, gb) < 0) goto error;
    if (hdr->width > seqhdr->max_width || hdr->height > seqhdr->max_height)
        goto error;
#if DEBUG_FRAME_HDR
    printf("HDR: post-framesize[%dx%d]: off=%td\n",
           hdr->width, hdr->height,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    if (IS_INTER_OR_SWITCH(hdr)) {
        if (hdr->frame_type == DAV2D_FRAME_TYPE_INTER && !explicit_ref_frame_map) {
            // include resolution constraints
            hdr->n_ref_frames = get_ref_frames(c, 1);
            if (!hdr->n_ref_frames) goto error;
#if DEBUG_FRAME_HDR
            printf("HDR: post-refs2[refs:");
            for (int n = 0; n < hdr->n_ref_frames; n++)
                printf(n ? ",%d" : "%d", hdr->refidx[n]);
            printf("]: off=%td\n", (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
        }
        for (int n = 0; n < hdr->n_ref_frames; n++) {
            if (c->invalid_refs & (1 << hdr->refidx[n])) goto error;
            hdr->gmv.m[n] = dav2d_default_wm_params;
        }

        // FIXME bru

        if (seqhdr->ref_frame_mvs && hdr->frame_type == DAV2D_FRAME_TYPE_INTER)
            hdr->use_ref_frame_mvs = dav2d_get_bit(gb);
        hdr->tmvp_sample_step = 1 +
            (hdr->use_ref_frame_mvs && hdr->n_ref_frames > 1 &&
             seqhdr->sbsz && dav2d_get_bit(gb));
#if DEBUG_FRAME_HDR
        printf("HDR: post-refmvbits[%d,step:%d]: off=%td\n",
               hdr->use_ref_frame_mvs, hdr->tmvp_sample_step,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

        hdr->tip.subpel_filter = DAV2D_FILTER_8TAP_SHARP;
        if (seqhdr->tip && hdr->n_ref_frames > 1 && hdr->use_ref_frame_mvs) {
            if (obu_type == DAV2D_OBU_TIP || obu_type == DAV2D_OBU_LEADING_TIP) {
                hdr->tip.frame_mode = DAV2D_TIP_FRAME_AS_OUTPUT;
                hdr->opfl_refine_type =
                    seqhdr->opfl_refine && seqhdr->tip_refine_mv ?
                        DAV2D_OPFL_REFINE_ALL : DAV2D_OPFL_REFINE_NONE;
            } else {
                hdr->tip.frame_mode = dav2d_get_bit(gb) ? DAV2D_TIP_FRAME_AS_REF :
                                                        DAV2D_TIP_FRAME_DISABLED;
                hdr->opfl_refine_type =
                    seqhdr->opfl_refine < DAV2D_OPFL_REFINE_AUTO ? seqhdr->opfl_refine :
                    dav2d_get_bit(gb) ? DAV2D_OPFL_REFINE_SWITCHABLE :
                    dav2d_get_bit(gb) ? DAV2D_OPFL_REFINE_ALL :
                                        DAV2D_OPFL_REFINE_NONE;
            }
            if (hdr->tip.frame_mode) {
                if (seqhdr->tip_hole_fill)
                    hdr->tip.hole_fill = dav2d_get_bit(gb);
                if (!hdr->has_bothside_refs || !seqhdr->tip_refine_mv ||
                    (!hdr->opfl_refine_type && !seqhdr->refine_mv))
                {
                    hdr->tip.global_wtd_idx = dav2d_get_bits(gb, 3);
                }
                if (hdr->tip.frame_mode == DAV2D_TIP_FRAME_AS_OUTPUT) {
                    if (!dav2d_get_bit(gb)) {
                        hdr->tip.gmv.y = dav2d_get_bits(gb, 4);
                        hdr->tip.gmv.x = dav2d_get_bits(gb, 4);
                        if (hdr->tip.gmv.y && dav2d_get_bit(gb))
                            hdr->tip.gmv.y = -hdr->tip.gmv.y;
                        if (hdr->tip.gmv.x && dav2d_get_bit(gb))
                            hdr->tip.gmv.x = -hdr->tip.gmv.x;
                    }
                    hdr->tip.subpel_filter =
                        dav2d_get_bit(gb) ? DAV2D_FILTER_8TAP_SHARP :
                        dav2d_get_bit(gb) ? DAV2D_FILTER_8TAP_REGULAR :
                                            DAV2D_FILTER_8TAP_SMOOTH;
                }
            }
            find_tip_ref_frames(c, hdr, seqhdr);
        } else {
            hdr->opfl_refine_type =
                seqhdr->opfl_refine < DAV2D_OPFL_REFINE_AUTO ? seqhdr->opfl_refine :
                dav2d_get_bit(gb) ? DAV2D_OPFL_REFINE_SWITCHABLE :
                dav2d_get_bit(gb) ? DAV2D_OPFL_REFINE_ALL :
                                    DAV2D_OPFL_REFINE_NONE;
        }
        if ((obu_type == DAV2D_OBU_TIP || obu_type == DAV2D_OBU_LEADING_TIP) &&
            (hdr->tip.frame_mode != DAV2D_TIP_FRAME_AS_OUTPUT ||
             seqhdr->tip != DAV2D_TIP_REF_AND_OUTPUT))
        {
            goto error;
        }
#if DEBUG_FRAME_HDR
        printf("HDR: post-refinemv-tip[opfl/refine:%d,tip:%d,holefill:%d,"
               "glbwt:%d,gmv:y=%d,x=%d,interpfilt:%d]: off=%td\n",
               hdr->opfl_refine_type, hdr->tip.frame_mode,
               hdr->tip.hole_fill, hdr->tip.global_wtd_idx,
               hdr->tip.gmv.y, hdr->tip.gmv.x, hdr->tip.subpel_filter,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

        if (hdr->tip.frame_mode == DAV2D_TIP_FRAME_AS_OUTPUT) {
            if (seqhdr->tip_explicit_qp) {
                hdr->quant.yac = dav2d_get_bits(gb, 8 + !!seqhdr->hbd);
                if (seqhdr->layout != DAV2D_PIXEL_LAYOUT_I400 && seqhdr->uvac_dq_enabled) {
                    const int diff_uv_delta = seqhdr->separate_uv_delta_q ? dav2d_get_bit(gb) : 0;
                    if (dav2d_get_bit(gb))
                        hdr->quant.uac_delta = dav2d_get_sbits(gb, 7);
                    hdr->quant.vac_delta = hdr->quant.uac_delta;
                    if (diff_uv_delta)
                        hdr->quant.vac_delta = dav2d_get_bit(gb) ? dav2d_get_sbits(gb, 7) : 0;
                }
            } else {
                const Dav2dFrameHeader *const ref1hdr =
                    c->refs[hdr->refidx[hdr->tip.ref[0]]].p.p.frame_hdr;
                const Dav2dFrameHeader *const ref2hdr =
                    c->refs[hdr->refidx[hdr->tip.ref[1]]].p.p.frame_hdr;
                hdr->quant.yac = (ref1hdr->quant.yac + ref2hdr->quant.yac + 1) >> 1;
                hdr->quant.uac_delta = (ref1hdr->quant.uac_delta + ref2hdr->quant.uac_delta + 1) >> 1;
                hdr->quant.vac_delta = (ref1hdr->quant.vac_delta + ref2hdr->quant.vac_delta + 1) >> 1;
            }
            if (seqhdr->db_sub_pu) {
                hdr->deblock.sub_pu = dav2d_get_bit(gb);
                if (hdr->deblock.sub_pu) {
                    hdr->tip.apply_filter = dav2d_get_bit(gb);
                    if (hdr->tip.apply_filter) {
                        hdr->deblock.level_y[0] = 1;
                        hdr->deblock.level_y[1] = 1;
                        hdr->deblock.level_u = 1;
                        hdr->deblock.level_v = 1;
                    }
                }
            }
#if DEBUG_FRAME_HDR
            printf("HDR: post-tip_deblock[lfsubpu:%d,apply:%d]: off=%td\n",
                   hdr->deblock.sub_pu, hdr->tip.apply_filter,
                   (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

            // FIXME this is read further down
            if (hdr->tip.apply_filter) {
                parse_tile_info_frmhdr(hdr, seqhdr, gb);
#if DEBUG_FRAME_HDR
                printf("HDR: post-tiling[%dx%dtiles,%dbytes]: off=%td\n",
                       hdr->tiling.t.cols, hdr->tiling.t.rows, 0,
                       (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
            } else {
                hdr->sbsz = IS_INTER_OR_SWITCH(hdr) ? seqhdr->sbsz : !!seqhdr->sbsz;
                hdr->tiling.t.rows = hdr->tiling.t.cols = 1;
                const int shift = 6 + hdr->sbsz;
                hdr->tiling.t.col_start_sb[0] = 0;
                hdr->tiling.t.col_start_sb[1] = (hdr->width + ((1 << shift) - 1)) >> shift;
                hdr->tiling.t.row_start_sb[0] = 0;
                hdr->tiling.t.row_start_sb[1] = (hdr->height + ((1 << shift) - 1)) >> shift;
            }

            hdr->disable_cdf_update = 1;
            if (derive_pri_sec_ref(c)) goto error;

            goto grain;
        }
    }

    hdr->allow_screen_content_tools =
        seqhdr->screen_content_tools == DAV2D_ADAPTIVE ?
        dav2d_get_bit(gb) : seqhdr->screen_content_tools;
    if (hdr->allow_screen_content_tools)
        hdr->force_integer_mv = seqhdr->force_integer_mv == DAV2D_ADAPTIVE ?
                                dav2d_get_bit(gb) : seqhdr->force_integer_mv;
#if DEBUG_FRAME_HDR
    printf("HDR: post-screencontent[sctools:%d,forceintmv:%d]: off=%td\n",
           hdr->allow_screen_content_tools,
           hdr->force_integer_mv,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    hdr->allow_intrabc = dav2d_get_bit(gb);
    if (hdr->allow_intrabc) {
        if (IS_KEY_OR_INTRA(hdr))
            hdr->allow_global_intrabc = dav2d_get_bit(gb);
        hdr->allow_local_intrabc = !hdr->allow_global_intrabc || dav2d_get_bit(gb);
    }
    if (hdr->allow_intrabc) {
        hdr->max_bvp_drl_bits = seqhdr->allow_max_bvp_drl_bits ?
            dav2d_get_ref_uniform(gb, 3, seqhdr->def_max_bvp_drl_bits - 1) + 1 :
            seqhdr->def_max_bvp_drl_bits;
    }
#if DEBUG_FRAME_HDR
    printf("HDR: post-ibc[intrabc:%d,global:%d,local:%d,drlbits:%d]: off=%td\n",
           hdr->allow_intrabc,
           hdr->allow_global_intrabc,
           hdr->allow_local_intrabc,
           hdr->max_bvp_drl_bits,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    if (IS_INTER_OR_SWITCH(hdr)) {
        hdr->max_drl_bits = seqhdr->allow_frame_max_drl_bits ?
            dav2d_get_ref_uniform(gb, 5, seqhdr->def_max_drl_bits - 1) + 1 :
            seqhdr->def_max_drl_bits;
        if (!hdr->force_integer_mv)
            hdr->mv_precision = dav2d_get_bit(gb) ? 2 : 1 + 2 * dav2d_get_bit(gb);
        hdr->subpel_filter_mode = dav2d_get_bit(gb) ? DAV2D_FILTER_SWITCHABLE :
                                                      dav2d_get_bits(gb, 2);
        if (seqhdr->frame_motion_modes_present) {
            hdr->motion_modes = 1;
            for (int n = 2; n <= 16; n <<= 1)
                if ((seqhdr->motion_modes & n) && dav2d_get_bit(gb))
                    hdr->motion_modes |= n;
        } else {
            hdr->motion_modes = seqhdr->motion_modes;
        }
#if DEBUG_FRAME_HDR
        printf("HDR: post-frametype-specific-bits[drlbits:%d,mvprec:%d,flt:%d,mm:%x]: off=%td\n",
               hdr->max_drl_bits, hdr->mv_precision,
               hdr->subpel_filter_mode, hdr->motion_modes,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }

    hdr->disable_cdf_update = dav2d_get_bit(gb);
#if DEBUG_FRAME_HDR
    printf("HDR: post-disable_cdf_update[%d]: off=%td\n",
           hdr->disable_cdf_update,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    parse_tile_info_frmhdr(hdr, seqhdr, gb);
    if (hdr->tiling.t.log2_cols || hdr->tiling.t.log2_rows) {
        if (!seqhdr->avg_cdf_type)
            hdr->tiling.update = dav2d_get_bits(gb, hdr->tiling.t.log2_cols +
                                                    hdr->tiling.t.log2_rows);
        if (hdr->tiling.update >= hdr->tiling.t.cols * hdr->tiling.t.rows)
            goto error;
        hdr->tiling.n_bytes = dav2d_get_bits(gb, 2) + 1;
    }
#if DEBUG_FRAME_HDR
    printf("HDR: post-tiling[%dx%dtiles,%dbytes]: off=%td\n",
           hdr->tiling.t.cols, hdr->tiling.t.rows, hdr->tiling.n_bytes,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    // quant data
    hdr->quant.yac = dav2d_get_bits(gb, 8 + !!seqhdr->hbd);
    if (seqhdr->ydc_dq_enabled && dav2d_get_bit(gb))
        hdr->quant.ydc_delta = dav2d_get_sbits(gb, 7);
    if (seqhdr->layout != DAV2D_PIXEL_LAYOUT_I400 && (seqhdr->uvdc_dq_enabled ||
                                                      seqhdr->uvac_dq_enabled))
    {
        // If the sequence header says that delta_q might be different
        // for U, V, we must check whether it actually is for this
        // frame.
        const int diff_uv_delta = seqhdr->separate_uv_delta_q ? dav2d_get_bit(gb) : 0;
        if (seqhdr->uvdc_dq_enabled && dav2d_get_bit(gb))
            hdr->quant.udc_delta = dav2d_get_sbits(gb, 7);
        if (seqhdr->uvac_dq_enabled && dav2d_get_bit(gb))
            hdr->quant.uac_delta = dav2d_get_sbits(gb, 7);
        if (diff_uv_delta) {
            if (seqhdr->uvdc_dq_enabled && dav2d_get_bit(gb))
                hdr->quant.vdc_delta = dav2d_get_sbits(gb, 7);
            if (seqhdr->uvac_dq_enabled && dav2d_get_bit(gb))
                hdr->quant.vac_delta = dav2d_get_sbits(gb, 7);
        } else {
            hdr->quant.vdc_delta = hdr->quant.udc_delta;
            hdr->quant.vac_delta = hdr->quant.uac_delta;
        }
        if (seqhdr->equal_ac_dc_q) {
            hdr->quant.udc_delta = hdr->quant.uac_delta;
            hdr->quant.vdc_delta = hdr->quant.vac_delta;
        }
    }

    hdr->secondary_ref_frame = DAV2D_PRIMARY_REF_NONE;
    if (hdr->frame_type == DAV2D_FRAME_TYPE_INTER && derive_pri_sec_ref(c))
        goto error;

#if DEBUG_FRAME_HDR
    printf("HDR: post-quant[yac:%d,deltas=ydc:%d,uac:%d/dc:%d,vac:%d/dc:%d]: off=%td\n",
           hdr->quant.yac, hdr->quant.ydc_delta,
           hdr->quant.uac_delta, hdr->quant.udc_delta,
           hdr->quant.vac_delta, hdr->quant.vdc_delta,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    // segmentation data
    hdr->segmentation.enabled = dav2d_get_bit(gb);
    if (hdr->segmentation.enabled) {
        const Dav2dSegmentationDataSet *seg_d = NULL;
        int seg_allow_change = 0;
        if (mfh && mfh->segmentation.present) {
            if (mfh->segmentation.ext == seqhdr->segmentation.ext) {
                seg_d = &mfh->segmentation.d;
                seg_allow_change = mfh->segmentation.allow_change;
            }
        } else if (seqhdr->segmentation.info_present) {
            seg_d = &seqhdr->segmentation.d;
            seg_allow_change = seqhdr->segmentation.adaptive;
        }
        if (seg_d && (!seg_allow_change || dav2d_get_bit(gb))) {
            hdr->segmentation.d = *seg_d;
        } else {
            parse_seg_info(&hdr->segmentation.d, gb, seqhdr->segmentation.ext);
        }
        if (hdr->primary_ref_frame == DAV2D_PRIMARY_REF_NONE) {
            hdr->segmentation.update_map = 1;
        } else {
            hdr->segmentation.update_map = dav2d_get_bit(gb);
            if (hdr->segmentation.update_map &&
                hdr->frame_type != DAV2D_FRAME_TYPE_SWITCH)
            {
                hdr->segmentation.temporal = dav2d_get_bit(gb);
            }
        }
        unsigned m = hdr->segmentation.d.skip_mask |
                     hdr->segmentation.d.globalmv_mask;
        hdr->segmentation.preskip = !!m;
        m |= hdr->segmentation.d.delta_q_mask;
        hdr->segmentation.last_active_segid = m ? ulog2(m) : -1;
    }
#if DEBUG_FRAME_HDR
    printf("HDR: post-segmentation[%d]: off=%td\n",
           hdr->segmentation.enabled,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    hdr->quant.qm.enabled = dav2d_get_bit(gb);
    if (hdr->quant.qm.enabled) {
        hdr->quant.qm.num = hdr->segmentation.enabled ?
                            dav2d_get_bits(gb, 2) + 1 : 1;
        for (int n = 0; n < hdr->quant.qm.num; n++) {
            hdr->quant.qm.y[n] = dav2d_get_bits(gb, 4);
            if (seqhdr->layout != DAV2D_PIXEL_LAYOUT_I400) {
                if (dav2d_get_bit(gb)) {
                    hdr->quant.qm.u[n] = hdr->quant.qm.v[n] = hdr->quant.qm.y[n];
                } else {
                    hdr->quant.qm.u[n] = dav2d_get_bits(gb, 4);
                    hdr->quant.qm.v[n] = seqhdr->separate_uv_delta_q ?
                                         dav2d_get_bits(gb, 4) :
                                         hdr->quant.qm.u[n];
                }
            }
        }
    }
#if DEBUG_FRAME_HDR
    printf("HDR: post-qm[%d]: off=%td\n",
           hdr->quant.qm.enabled,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    // delta q
    if (hdr->quant.yac) {
        hdr->delta.q.present = dav2d_get_bit(gb);
        if (hdr->delta.q.present)
            hdr->delta.q.res_log2 = dav2d_get_bits(gb, 2);
    }
#if DEBUG_FRAME_HDR
    printf("HDR: post-delta_q[%d]: off=%td\n",
           hdr->delta.q.present,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    // derive lossless flags
    // (including the sequence header's base delta q offsets)
    const int delta_lossless = !hdr->delta.q.present &&
        hdr->quant.ydc_delta + seqhdr->base_ydc_dq <= 0 &&
        hdr->quant.udc_delta + seqhdr->base_uvdc_dq <= 0 &&
        hdr->quant.uac_delta + seqhdr->base_uvac_dq <= 0 &&
        hdr->quant.vdc_delta + seqhdr->base_uvdc_dq <= 0 &&
        hdr->quant.vac_delta + seqhdr->base_uvac_dq <= 0;
    hdr->all_lossless = 1;
    hdr->any_lossless = 0;
    for (int i = 0; i < DAV2D_MAX_SEGMENTS; i++) {
        hdr->segmentation.qidx[i] = hdr->segmentation.enabled ?
            iclip(hdr->quant.yac + hdr->segmentation.d.delta_q[i], 0,
                  255 + 48 * seqhdr->hbd) :
            hdr->quant.yac;
        hdr->segmentation.lossless[i] =
            !hdr->segmentation.qidx[i] && delta_lossless;
        hdr->all_lossless &= hdr->segmentation.lossless[i];
        hdr->any_lossless |= hdr->segmentation.lossless[i];

        // FIXME when using qm & segmentaiton, there are also some
        // bits here which qm to use per seg
    }

    if (!hdr->all_lossless)
        hdr->tcq = seqhdr->tcq == DAV2D_ADAPTIVE ? dav2d_get_bit(gb) : seqhdr->tcq;
    if (!hdr->all_lossless && !hdr->tcq && seqhdr->parity_hiding)
        hdr->parity_hiding = dav2d_get_bit(gb);

#if DEBUG_FRAME_HDR
    printf("HDR: post-tcq_parity[tcq:%d,par:%d]: off=%td\n",
           hdr->tcq, hdr->parity_hiding,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    // deblock
    if (!hdr->all_lossless) {
        if (hdr->frame_type == DAV2D_FRAME_TYPE_INTER && seqhdr->db_sub_pu)
            hdr->deblock.sub_pu = dav2d_get_bit(gb);
        const int mfh_db = mfh && mfh->deblock.present;
        hdr->deblock.level_y[0] = mfh_db ? mfh->deblock.level_y[0] : dav2d_get_bit(gb);
        hdr->deblock.level_y[1] = mfh_db ? mfh->deblock.level_y[1] : dav2d_get_bit(gb);
        if (seqhdr->layout != DAV2D_PIXEL_LAYOUT_I400 &&
            (hdr->deblock.level_y[0] || hdr->deblock.level_y[1]))
        {
            hdr->deblock.level_u = mfh_db ? mfh->deblock.level_u : dav2d_get_bit(gb);
            hdr->deblock.level_v = mfh_db ? mfh->deblock.level_v : dav2d_get_bit(gb);
        }
        const int bits = seqhdr->df_par_bits, off = 1 << (bits - 1);
        if (hdr->deblock.level_y[0] && dav2d_get_bit(gb))
            hdr->deblock.delta_q_y[0] = dav2d_get_bits(gb, bits) - off;
        if (hdr->deblock.level_y[1])
            hdr->deblock.delta_q_y[1] = dav2d_get_bit(gb) ?
                                           (int)dav2d_get_bits(gb, bits) - off :
                                           hdr->deblock.delta_q_y[0];
        if (hdr->deblock.level_u && dav2d_get_bit(gb))
            hdr->deblock.delta_q_u = dav2d_get_bits(gb, bits) - off;
        if (hdr->deblock.level_v && dav2d_get_bit(gb))
            hdr->deblock.delta_q_v = dav2d_get_bits(gb, bits) - off;
    }
#if DEBUG_FRAME_HDR
    printf("HDR: post-deblock[lfsubpu:%d,y:%d|%d,u:%d,v:%d,dqy:%d|%d,dqu:%d,dqv:%d]: off=%td\n",
           hdr->deblock.sub_pu,
           hdr->deblock.level_y[0], hdr->deblock.level_y[1],
           hdr->deblock.level_u, hdr->deblock.level_v,
           hdr->deblock.delta_q_y[0], hdr->deblock.delta_q_y[1],
           hdr->deblock.delta_q_u, hdr->deblock.delta_q_v,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    hdr->gdf.b64size = 1 << imax(!seqhdr->gdf_unit_matches_sbsz, hdr->sbsz);
    if (!seqhdr->gdf_unit_matches_sbsz && !hdr->sbsz) {
        int mask = 0;
        for (int t = 1; t < hdr->tiling.t.cols; t++)
            mask |= hdr->tiling.t.col_start_sb[t];
        for (int t = 1; t < hdr->tiling.t.rows; t++)
            mask |= hdr->tiling.t.row_start_sb[t];
        if (mask & 1) hdr->gdf.b64size = 1;
    }

    if (!hdr->all_lossless && seqhdr->gdf /* && not large-scale tiles */) {
        const int gdf_bs = 64 * hdr->gdf.b64size;
        hdr->gdf.enabled = seqhdr->reduced_still_picture_header ||
                           dav2d_get_bit(gb);
        if (hdr->gdf.enabled) {
            if (imax(hdr->width, hdr->height) > gdf_bs ||
                (seqhdr->disable_loopfilters_across_tiles &&
                 (hdr->tiling.t.cols > 1 || hdr->tiling.t.rows > 1)))
            {
                hdr->gdf.enabled += dav2d_get_bit(gb);
            }
            const int qp_base = IS_KEY_OR_INTRA(hdr) ? 85 : 110;
            const int qp_diff = hdr->quant.yac - qp_base - 48 * seqhdr->hbd;
            const int qp_idx_offset = dav2d_get_bits(gb, 2);
            hdr->gdf.qp_idx = iclip((qp_diff - 37)/25, 0, 2) + qp_idx_offset;
            hdr->gdf.scale = dav2d_get_bits(gb, 2) + 1;
        }
#if DEBUG_FRAME_HDR
        printf("HDR: post-gdf[%d]: off=%td\n",
               hdr->gdf.enabled,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }
    // cdef
    if (!hdr->all_lossless && seqhdr->cdef) {
        hdr->cdef.enabled = seqhdr->reduced_still_picture_header ||
                            dav2d_get_bit(gb);
        if (hdr->cdef.enabled) {
            hdr->cdef.damping = dav2d_get_bits(gb, 2) + 3;
            hdr->cdef.n_strengths = dav2d_get_bits(gb, 3) + 1;
            hdr->cdef.on_skiptx = seqhdr->cdef_on_skiptx == DAV2D_ADAPTIVE ?
                                  dav2d_get_bit(gb) : seqhdr->cdef_on_skiptx;
            for (int i = 0; i < hdr->cdef.n_strengths; i++) {
                hdr->cdef.y_strength[i] = dav2d_get_bits(gb, 6 - 4 * dav2d_get_bit(gb));
                if (seqhdr->layout != DAV2D_PIXEL_LAYOUT_I400)
                    hdr->cdef.uv_strength[i] = dav2d_get_bits(gb, 6 - 4 * dav2d_get_bit(gb));
            }
        }
#if DEBUG_FRAME_HDR
        printf("HDR: post-cdef[%d]: off=%td\n",
               hdr->cdef.enabled,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }
    const int n_bits = hdr->n_ref_frames <= 2 ? hdr->n_ref_frames - 1 :
                       1 + ulog2(hdr->n_ref_frames - 1);

    // restoration
    if (!hdr->all_lossless && seqhdr->restoration) {
        const int n_planes = seqhdr->layout == DAV2D_PIXEL_LAYOUT_I400 ? 1 : 3;
        for (int p = 0; p < n_planes; p++) {
            const unsigned disable_mask = seqhdr->rst_disable_mask[!!p];
            if (disable_mask == 0) {
                hdr->restoration.p[p].type = dav2d_get_bits(gb, 2);
            } else if (disable_mask == 3) {
                hdr->restoration.p[p].type = DAV2D_RESTORATION_NONE;
            } else {
                hdr->restoration.p[p].type = dav2d_get_bit(gb) * (3 - disable_mask);
            }

            if (hdr->restoration.p[p].type >= DAV2D_RESTORATION_NS_WIENER) {
                struct Dav2dNSWienerPlane *const pd = &hdr->restoration.p[p].ns;
                pd->frame_filters_on = dav2d_get_bit(gb);
                if (pd->frame_filters_on) {
                    if (hdr->frame_type == DAV2D_FRAME_TYPE_INTER)
                        pd->temporal = dav2d_get_bit(gb);
                    if (pd->temporal) {
                        int ref = 0;
                        if (n_bits) {
                            ref = hdr->restoration.p[p].ns.refidx =
                                dav2d_get_bits(gb, n_bits);
                            if (ref >= hdr->n_ref_frames) goto error;
                        }
                        const Dav2dFrameHeader *const refhdr =
                            c->refs[hdr->refidx[ref]].p.p.frame_hdr;
                        if (!refhdr) goto error;
                        const struct Dav2dNSWienerPlane *rpd =
                            &refhdr->restoration.p[p].ns;
                        if (!rpd->frame_filters_on && p)
                            rpd = &refhdr->restoration.p[3 - p].ns; // U <-> V
                        if (!rpd->frame_filters_on) goto error;
                        pd->num_classes_idx = rpd->num_classes_idx;
                        pd->num_classes = rpd->num_classes;
                    } else if (p) {
                        // chroma filters don't have multiple classes
                        pd->num_classes_idx = 0;
                        pd->num_classes = 1;
                    } else {
                        const int val = dav2d_get_bits(gb, 3);
                        pd->num_classes_idx = val;
                        pd->num_classes =
                            1 + val + imax(val - 3, 0) + imax(val - 5, 0) * 2;
                    }
                } else {
                    pd->num_classes_idx = 0;
                    pd->num_classes = 1;
                }
            }
        }

        hdr->restoration.unit_size[0] = 9;
        if (hdr->restoration.p[0].type) {
            if (dav2d_get_bit(gb)) {
                hdr->restoration.unit_size[0]--;
            } else if (hdr->sbsz < DAV2D_SB_SIZE_256 && !dav2d_get_bit(gb)) {
                hdr->restoration.unit_size[0] -=
                    2 + (!hdr->sbsz && !dav2d_get_bit(gb));
            }
            assert(hdr->restoration.unit_size[0] >= 6 + hdr->sbsz);
        }

        const int ss = seqhdr->layout != DAV2D_PIXEL_LAYOUT_I444;
        hdr->restoration.unit_size[1] = 9 - ss;
        if (hdr->restoration.p[1].type || hdr->restoration.p[2].type) {
            if (dav2d_get_bit(gb)) {
                hdr->restoration.unit_size[1]--;
            } else if (hdr->sbsz < DAV2D_SB_SIZE_256 && !dav2d_get_bit(gb)) {
                hdr->restoration.unit_size[1] -=
                    2 + (!hdr->sbsz && !dav2d_get_bit(gb));
            }
            // this can trigger for 422
            if (hdr->restoration.unit_size[1] < 6 - seqhdr->ss_ver) goto error;
            assert(hdr->restoration.unit_size[1] >= 6 + hdr->sbsz -
                       imax(seqhdr->ss_hor, seqhdr->ss_ver));
        }

        // restoration units can't cross internal tile boundaries
        const int max_unit_size_log2 =
            imax(hdr->restoration.p[0].type ? hdr->restoration.unit_size[0] : 6,
                 hdr->restoration.p[1].type || hdr->restoration.p[2].type ?
                     hdr->restoration.unit_size[1] + ss : 6);
        const int tile_mask = (1 << imax(max_unit_size_log2 - 6 - hdr->sbsz, 0)) - 1;
        for (int i = 1; i < hdr->tiling.t.cols; i++)
            if (hdr->tiling.t.col_start_sb[i] & tile_mask) goto error;
        for (int i = 1; i < hdr->tiling.t.rows; i++)
            if (hdr->tiling.t.row_start_sb[i] & tile_mask) goto error;

        // the dictionary size depends on whether luma pc-wiener is
        // disabled, also for chroma; pc-wiener filters (min. 16) are only
        // added for luma
        const int no_pc_wiener = seqhdr->rst_disable_mask[0] & 1;
        const int n_filters = no_pc_wiener ? 16 : 64;
        for (int p = 0; p < n_planes; p++) {
            // at most 64 - 16 (pc-wiener) - 1 (class) for luma, or
            // 2 (u+v) * 7 (refs) for chroma
            int8_t ref_filters[47][18];
            struct Dav2dNSWienerPlane *const pd = &hdr->restoration.p[p].ns;
            if (!pd->frame_filters_on) continue;
            const int n_feat = 16 + 2 * !!p;
            const int use_pc_wiener = !p && !no_pc_wiener;
            const int n_ref_filters = n_filters - pd->num_classes - 16 * use_pc_wiener;

            if (pd->temporal) {
                const Dav2dFrameHeader *const ref_hdr =
                    c->refs[hdr->refidx[pd->refidx]].p.p.frame_hdr;
                const struct Dav2dNSWienerPlane *rpd =
                    &ref_hdr->restoration.p[p].ns;
                if (!rpd->frame_filters_on) {
                    assert(p);
                    rpd = &ref_hdr->restoration.p[3 - p].ns;
                }
                assert(rpd->frame_filters_on);
                for (int n = 0; n < pd->num_classes; n++)
                    memcpy(pd->filter[n], rpd->filter[n], n_feat);
                continue;
            }
            int i = 0;
            if (hdr->frame_type == DAV2D_FRAME_TYPE_INTER) {
                for (int r = 0; r < hdr->n_ref_frames; r++) {
                    const Dav2dFrameHeader *const ref_hdr =
                        c->refs[hdr->refidx[r]].p.p.frame_hdr;
                    for (int dir = (const int8_t[]){ 0, +1, -1 }[p], p2 = p;;
                         p2 += dir, dir = 0)
                    {
                        const struct Dav2dNSWienerPlane *const rpd =
                            &ref_hdr->restoration.p[p2].ns;
                        if (rpd->frame_filters_on) {
                            const int n_classes =
                                imin(n_ref_filters - i, rpd->num_classes);
                            for (int n = 0; n < n_classes; n++)
                                memcpy(ref_filters[i++], rpd->filter[n], n_feat);
                        }
                        if (!dir) break;
                    }
                }
            }
            assert(i <= (p ? 14 : 47));
            const int n_classes = pd->num_classes;
            uint8_t grp_cnt[3], grp_ref_cnt[3] = { 0 };
            assert(n_classes > 0);
            grp_cnt[0] = n_classes;
            grp_cnt[1] = i;
            grp_cnt[2] = use_pc_wiener * (n_filters - (grp_cnt[0] + grp_cnt[1]));
            uint8_t filter_refs[64];
            int pred_grp = grp_cnt[1] > 2 ? 1 :
                           grp_cnt[1] <= 1 && grp_cnt[2] <= 1 ? 0 :
                           grp_cnt[1] >= grp_cnt[2] ? 1 : 2;
            const int nnz_grps = 1 + !!grp_cnt[1] + !!grp_cnt[2];
            for (int n = 0; n < n_classes; n++) {
                int group;
                if (nnz_grps == 1 || !dav2d_get_bit(gb)) {
                    group = pred_grp;
                } else if (nnz_grps == 2) {
                    group = 2 - !grp_cnt[2] - pred_grp;
                } else if (dav2d_get_bit(gb)) {
                    group = 2 - (pred_grp == 2);
                } else {
                    group = pred_grp == 0;
                }
                if (++grp_ref_cnt[group] + (group < pred_grp) > grp_ref_cnt[pred_grp])
                    pred_grp = group;
                const int base = grp_cnt[0] * !!group + grp_cnt[1] * (group == 2);
                const int range = group ? grp_cnt[group] : n + 1;
                filter_refs[n] = base + (range == 1 ? 0 :
                    dav2d_get_bits_subexp_u(gb, range >> 1, range, 4));
            }
            unsigned exact_match_mask = 0;
            // FIXME use dav2d_get_bits()
            for (int n = 0, mask = 1; n < n_classes; n++, mask <<= 1) {
                exact_match_mask |= mask * dav2d_get_bit(gb);
            }
            const unsigned *const masks = p ? dav2d_subset_masks_uv : dav2d_subset_masks_y;
            const int8_t (*const cf_range)[2] = p ? dav2d_ns_wiener_coef_range_uv :
                                                    dav2d_ns_wiener_coef_range_y;
            static const uint8_t shuffled_index[] = {
                16, 7,  58, 21, 12, 61, 26, 38, 18, 30, 50, 45, 23, 49, 43, 62,
                42, 54, 27, 36, 17, 44, 32, 34, 4,  24, 52, 31, 37, 11, 33, 19,
                35, 6,  22, 53, 63, 25, 41, 47, 1,  59, 0,  28, 40, 55, 48, 8,
                5,  51, 9,  46, 56, 60, 15, 2,  13, 14, 57, 29, 3,  20, 39, 10
            };
            static const int8_t zero[18] = { 0 };
            for (int n = 0; n < n_classes; n++, exact_match_mask >>= 1) {
                const int r = filter_refs[n];
                int8_t *const filter = hdr->restoration.p[p].ns.filter[n];
                const int8_t *const ref_filter = !r ? zero :
                    r < n_classes ? hdr->restoration.p[p].ns.filter[r - 1] :
                    r < n_classes + grp_cnt[1] ?
                                    ref_filters[r - n_classes] :
                    dav2d_wiener_ns_filters[shuffled_index[r - n_classes - grp_cnt[1]]];
                if (exact_match_mask & 1) {
                    memcpy(filter, ref_filter, 16 + 2 * !!p);
                    continue;
                }
                memset(filter, 0, 16 + !!p * 2);
                int s;
                for (s = 0; s < 3 - !!p; s++) {
                    const int found = dav2d_get_bit(gb);
                    if (!found) break;
                }
                const unsigned mask = masks[s];
                const int asym = p && s && dav2d_get_bit(gb);
                for (int i = 0, m = mask; i < 16 + !!p * 2; i++, m >>= 1) {
                    if (!(m & 1)) continue;
                    const int nbits = cf_range[i][0];
                    filter[i] = (int) dav2d_get_bits_subexp_u(gb,
                                    ref_filter[i] - cf_range[i][1],
                                    1 << nbits, nbits - 3) +
                                cf_range[i][1];
                    if (asym && i >= 6) {
                        filter[i + 1] = filter[i];
                        i++;
                        m >>= 1;
                    }
                }
            }
        }
#if DEBUG_FRAME_HDR
        printf("HDR: post-restoration[y:%d,u:%d,v:%d]: off=%td\n",
               hdr->restoration.p[0].type,
               hdr->restoration.p[1].type,
               hdr->restoration.p[2].type,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }

    if (!hdr->all_lossless && seqhdr->ccso) {
        hdr->ccso.enabled = seqhdr->reduced_still_picture_header ||
                            dav2d_get_bit(gb);
        if (hdr->ccso.enabled) {
            const int n_planes = seqhdr->layout == DAV2D_PIXEL_LAYOUT_I400 ? 1 : 3;
            for (int p = 0; p < n_planes; p++) {
                hdr->ccso.p[p].enabled = dav2d_get_bit(gb);
                if (!hdr->ccso.p[p].enabled) continue;
                if (hdr->frame_type == DAV2D_FRAME_TYPE_INTER) {
                    hdr->ccso.p[p].reuse = dav2d_get_bit(gb);
                    hdr->ccso.p[p].sb_reuse = dav2d_get_bit(gb);
                    if (hdr->ccso.p[p].reuse || hdr->ccso.p[p].sb_reuse) {
                        int ref = 0;
                        if (n_bits) {
                            hdr->ccso.p[p].refidx = ref =
                                dav2d_get_bits(gb, n_bits);
                            if (hdr->ccso.p[p].refidx >= hdr->n_ref_frames)
                                goto error;
                        }
                        const Dav2dFrameHeader *const refhdr =
                            c->refs[hdr->refidx[ref]].p.p.frame_hdr;
                        if (!refhdr || !refhdr->ccso.p[p].enabled) goto error;
                        if (hdr->ccso.p[p].sb_reuse &&
                            ((hdr->width + 7) >> 3 != (refhdr->width + 7) >> 3 ||
                             (hdr->height + 7) >> 3 != (refhdr->height + 7) >> 3))
                        {
                            goto error;
                        }
                    }
                }
                if (!hdr->ccso.p[p].reuse) {
                    hdr->ccso.p[p].bo_only = dav2d_get_bit(gb);
                    const int si = hdr->ccso.p[p].scale_idx = dav2d_get_bits(gb, 2);
                    if (hdr->ccso.p[p].bo_only) {
                        hdr->ccso.p[p].max_band_log2 = dav2d_get_bits(gb, 3);
                        if (hdr->ccso.p[p].max_band_log2 == 7) goto error;
                    } else {
                        const int qi =
                        hdr->ccso.p[p].quant_idx = dav2d_get_bits(gb, 2);
                        hdr->ccso.p[p].ext_filter_support = dav2d_get_bits(gb, 3);
                        if (hdr->ccso.p[p].ext_filter_support == 7) goto error;
                        if (dav2d_ccso_quant_sz[si][qi])
                            hdr->ccso.p[p].edge_clf = dav2d_get_bit(gb);
                        hdr->ccso.p[p].max_band_log2 = dav2d_get_bits(gb, 2);
                    }
                    const int n_edge_off_intervals = hdr->ccso.p[p].bo_only ? 1 :
                                                     3 - hdr->ccso.p[p].edge_clf;
                    const int max_band = 1 << hdr->ccso.p[p].max_band_log2;
                    memset(hdr->ccso.p[p].filter_off, 0, sizeof(hdr->ccso.p[p].filter_off));
                    for (int n = 0; n < n_edge_off_intervals; n++) {
                        uint8_t *filter_off = &hdr->ccso.p[p].filter_off[n * 16];
                        for (int m = 0; m < n_edge_off_intervals; m++, filter_off += 4) {
                            for (int o = 0; o < max_band; o++) {
                                int off = 0;
                                for (; off < 7; off++)
                                    if (!dav2d_get_bit(gb)) break;
                                filter_off[o >> 1] |= off << (4 * (o & 1));
                            }
                        }
                    }
                } else {
                    const Dav2dFrameHeader *const refhdr =
                        c->refs[hdr->refidx[hdr->ccso.p[p].refidx]].p.p.frame_hdr;
                    memcpy(&hdr->ccso.p[p].bo_only, &refhdr->ccso.p[p].bo_only,
                           sizeof(hdr->ccso.p[p]) -
                               (offsetof(Dav2dFrameHeader, ccso.p[p].bo_only) -
                                offsetof(Dav2dFrameHeader, ccso.p[p].enabled)));
                }
            }
        }
#if DEBUG_FRAME_HDR
        printf("HDR: post-ccso[%d]: off=%td\n",
               hdr->ccso.enabled,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }
    hdr->ccso.b64size = 1 << (seqhdr->ccso_unit_matches_sbsz ? hdr->sbsz : 2);
    if (!seqhdr->ccso_unit_matches_sbsz && hdr->sbsz < DAV2D_SB_SIZE_256) {
        int mask = 0;
        for (int t = 1; t < hdr->tiling.t.cols; t++)
            mask |= hdr->tiling.t.col_start_sb[t];
        for (int t = 1; t < hdr->tiling.t.rows; t++)
            mask |= hdr->tiling.t.row_start_sb[t];
        if (mask & 3 && !hdr->sbsz) hdr->ccso.b64size = 2 - (mask & 1);
        else if (mask & 1) hdr->ccso.b64size = 2;
    }

    if (!hdr->all_lossless)
        hdr->txfm_mode = dav2d_get_bit(gb) ? DAV2D_TX_SWITCHABLE : DAV2D_TX_LARGEST;

    if (IS_INTER_OR_SWITCH(hdr)) {
        hdr->switchable_comp_refs = dav2d_get_bit(gb);
        if (hdr->frame_type == DAV2D_FRAME_TYPE_INTER)
            hdr->skip_mode_enabled = dav2d_get_bit(gb);

        // bawp is signaled, but not allowed, in S-frames
        if (seqhdr->bawp)
            hdr->bawp = dav2d_get_bit(gb) &&
                        hdr->frame_type == DAV2D_FRAME_TYPE_INTER;

        if (hdr->motion_modes & (1 << MM_WARP_DELTA))
            hdr->warp_motion = dav2d_get_bit(gb);
    }

    hdr->reduced_txtp_set = dav2d_get_bits(gb, 2);
#if DEBUG_FRAME_HDR
    printf("HDR: post-modebits[tx:%d,refmode:%d,skipmode:%d,bawp:%d,warp:%d,redtxset:%d]: off=%td\n",
           hdr->txfm_mode,
           hdr->switchable_comp_refs,
           hdr->skip_mode_enabled,
           hdr->bawp,
           hdr->warp_motion,
           hdr->reduced_txtp_set,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    if (IS_INTER_OR_SWITCH(hdr)) {
        if (seqhdr->global_motion && dav2d_get_bit(gb)) {
            hdr->gmv.ref = hdr->frame_type == DAV2D_FRAME_TYPE_SWITCH ?
                           hdr->n_ref_frames :
                           dav2d_get_uniform(gb, hdr->n_ref_frames + 1);
            const int32_t *ref_base_mat;
            int in_dist;
            if (hdr->gmv.ref == hdr->n_ref_frames) {
                ref_base_mat = dav2d_default_wm_params.matrix;
                in_dist = 1;
            } else {
                const int refidx = hdr->refidx[hdr->gmv.ref];
                const Dav2dFrameHeader *const refhdr = c->refs[refidx].p.p.frame_hdr;
                if (!refhdr->n_ref_frames) {
                    ref_base_mat = dav2d_default_wm_params.matrix;
                    in_dist = 1;
                } else {
                    hdr->gmv.refref = refhdr->n_ref_frames == 1 ? 0 :
                                      dav2d_get_uniform(gb, refhdr->n_ref_frames);
                    ref_base_mat = refhdr->gmv.m[hdr->gmv.refref].matrix;
                    in_dist = get_poc_diff(seqhdr->order_hint_n_bits, refhdr->frame_offset,
                                           c->refs[refidx].refpoc[hdr->gmv.refref]);
                }
            }
            for (int i = 0; i < hdr->n_ref_frames; i++) {
                const int out_dist =
                    get_poc_diff(seqhdr->order_hint_n_bits, hdr->frame_offset,
                                 c->refs[hdr->refidx[i]].p.p.frame_hdr->frame_offset);
                if (!out_dist) continue;

                hdr->gmv.m[i].type = !dav2d_get_bit(gb) ? DAV2D_WM_TYPE_IDENTITY :
                                      dav2d_get_bit(gb) ? DAV2D_WM_TYPE_ROT_ZOOM :
                                                          DAV2D_WM_TYPE_AFFINE;

                if (hdr->gmv.m[i].type == DAV2D_WM_TYPE_IDENTITY) continue;

                int32_t *const mat = hdr->gmv.m[i].matrix;
                int32_t ref_mat[6];
                rescale_matrix(ref_mat, ref_base_mat, in_dist, out_dist);

                if (hdr->gmv.m[i].type >= DAV2D_WM_TYPE_ROT_ZOOM) {
                    mat[2] = (1 << 16) + 64 *
                        dav2d_get_bits_subexp(gb, (ref_mat[2] - (1 << 16)) >> 6, 512);
                    mat[3] = 64 * dav2d_get_bits_subexp(gb, ref_mat[3] >> 6, 512);
                }

                if (hdr->gmv.m[i].type == DAV2D_WM_TYPE_AFFINE) {
                    mat[4] = 64 * dav2d_get_bits_subexp(gb, ref_mat[4] >> 6, 512);
                    mat[5] = (1 << 16) + 64 *
                        dav2d_get_bits_subexp(gb, (ref_mat[5] - (1 << 16)) >> 6, 512);
                } else {
                    mat[4] = -mat[3];
                    mat[5] = mat[2];
                }

                mat[0] = dav2d_get_bits_subexp(gb, ref_mat[0] >> 13, 0x4000) * 8192;
                mat[1] = dav2d_get_bits_subexp(gb, ref_mat[1] >> 13, 0x4000) * 8192;
#if DEBUG_FRAME_HDR
                printf("HDR: post-gmv[%d]matrix[%d,%d|%d,%d,%d,%d,t=%d]: off=%td\n", i,
                       mat[0], mat[1], mat[2], mat[3], mat[4], mat[5],
                       hdr->gmv.m[i].type, (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
            }
        }
#if DEBUG_FRAME_HDR
        printf("HDR: post-gmv: off=%td\n",
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }

grain:
    if (seqhdr->film_grain_present && (hdr->show_immediate || hdr->show_implicit)) {
        hdr->film_grain.present = seqhdr->reduced_still_picture_header ||
                                  dav2d_get_bit(gb);
        if (hdr->film_grain.present) {
            hdr->film_grain.id = dav2d_get_bits(gb, 3);
            hdr->film_grain.seed = dav2d_get_bits(gb, 16);
            if (c->strict_std_compliance && !c->fgm[hdr->film_grain.id])
                goto error;
        }
#if DEBUG_FRAME_HDR
        printf("HDR: post-filmgrain[%d]: off=%td\n",
               hdr->film_grain.present,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }

    return 0;

error:
    dav2d_log(c, "Error parsing frame header\n");
    return DAV2D_ERR(EINVAL);
}

static int parse_qm_hdr(Dav2dContext *const c, GetBits *const gb) {
#define DEBUG_QM_HDR 0
#if DEBUG_QM_HDR
    const uint8_t *const init_ptr = gb->ptr;
#endif
    const uint16_t mask = dav2d_get_bits(gb, 15);
    const uint8_t num_planes = dav2d_get_bit(gb) ? 3 : 1;

    (void)num_planes;
    if (!mask) {
        for (int idx = 0; idx < 15; idx++)
            c->qm_protected[idx] = 1;
#if DEBUG_QM_HDR
        printf("QM: post-init[mask=0x%x,num_planes=%d]: off=%td\n",
               mask, num_planes,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
        return 0;
    } else {
        dav2d_log(c, "QM OBUs with user-defined QMs are currently unsupported\n");
        goto error;
    }

error:
    return -1;
}

static int parse_fgm_hdr(Dav2dContext *const c, GetBits *const gb) {
#define DEBUG_FGM_HDR 0
#if DEBUG_FGM_HDR
    const uint8_t *const init_ptr = gb->ptr;
#endif
    const unsigned mask = dav2d_get_bits(gb, 8);
    int res = DAV2D_ERR(EINVAL);
    const unsigned chroma_idc = dav2d_get_vlc(gb);
    if (chroma_idc > 3) return res;
#if DEBUG_FGM_HDR
    printf("FGM: post-init[mask=0x%x,layout=%d]: off=%td\n",
           mask, chroma_idc,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    const enum Dav2dPixelLayout layout = dav2d_layouts[chroma_idc];
    if (layout != c->seq_hdr->layout) return res;

    for (int idx = 0, m = 1; idx < 8; idx++, m <<= 1) {
        if (!(mask & m)) continue;
        dav2d_ref_dec(&c->fgm[idx]);
        c->fgm[idx] = dav2d_ref_create_using_pool(c->fgm_pool, sizeof(Dav2dFilmGrainData));
        if (!c->fgm[idx]) {
            res = DAV2D_ERR(ENOMEM);
            goto error;
        }
        Dav2dFilmGrainData *const fgd = c->fgm[idx]->data;
        memset(fgd, 0, sizeof(*fgd));

        int num_pl = 1;
        if (layout != DAV2D_PIXEL_LAYOUT_I400) {
            fgd->chroma_scaling_from_luma = dav2d_get_bit(gb);
            if (!fgd->chroma_scaling_from_luma) num_pl = 3;
        }
        for (int pl = 0; pl < num_pl; pl++) {
            fgd->num_points[pl] = dav2d_get_bits(gb, 4);
            if (fgd->num_points[pl] > 14) goto error;
            if (!fgd->num_points[pl]) continue;
            const int index_bits = 1 + dav2d_get_bits(gb, 3);
            const int scaling_bits = 5 + dav2d_get_bits(gb, 2);
            for (int i = 0, base = 0; i < fgd->num_points[pl]; i++) {
                const int inc = dav2d_get_bits(gb, index_bits);
                if (i && !inc) goto error;
                base += inc;
                if (base > 255) goto error;
                fgd->points[pl][i][0] = base;
                fgd->points[pl][i][1] = dav2d_get_bits(gb, scaling_bits);
            }
#if DEBUG_FGM_HDR
            printf("FGM: post-scaling_points[id=%d,pl=%d,cnt=%d,bits=%d|%d]: off=%td\n",
                   idx, pl, fgd->num_points[pl], index_bits, scaling_bits,
                   (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
        }
        if (layout == DAV2D_PIXEL_LAYOUT_I420 &&
            !!fgd->num_points[1] != !!fgd->num_points[2])
        {
            goto error;
        }

        fgd->scaling_shift = dav2d_get_bits(gb, 2) + 8;
        fgd->ar_coeff_lag = dav2d_get_bits(gb, 2);
        const int num_pos = 2 * fgd->ar_coeff_lag * (fgd->ar_coeff_lag + 1);
        for (int pl = 0; pl < 3; pl++) {
            if (!fgd->num_points[pl] && (!pl || !fgd->chroma_scaling_from_luma))
                continue;
            // chroma has one more point
            const int num_pl_pos = num_pos + !!pl * !!fgd->num_points[0];
            const int coef_bits = 5 + dav2d_get_bits(gb, 2);
            const int half = 1 << (coef_bits - 1);
            for (int i = 0; i < num_pl_pos; i++)
                fgd->ar_coeffs[pl][i] = dav2d_get_bits(gb, coef_bits) - half;
#if DEBUG_FGM_HDR
            printf("FGM: post-ar_coefs[id=%d,pl=%d,cnt=%d->%d,bits=%d]: off=%td\n",
                   idx, pl, fgd->ar_coeff_lag, num_pl_pos, coef_bits,
                   (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
        }
        fgd->ar_coeff_shift = dav2d_get_bits(gb, 2) + 6;
        fgd->grain_scale_shift = dav2d_get_bits(gb, 2);
        for (int pl = 0; pl < 2; pl++) {
            if (!fgd->num_points[1 + pl]) continue;
            fgd->uv_mult[pl] = dav2d_get_bits(gb, 8) - 128;
            fgd->uv_luma_mult[pl] = dav2d_get_bits(gb, 8) - 128;
            fgd->uv_offset[pl] = dav2d_get_bits(gb, 9) - 256;
        }
        fgd->overlap_flag = dav2d_get_bit(gb);
        fgd->clip_to_restricted_range = dav2d_get_bit(gb);
        if (fgd->clip_to_restricted_range)
            fgd->mc_identity = dav2d_get_bit(gb);
        fgd->block_size = dav2d_get_bit(gb);
#if DEBUG_FGM_HDR
        printf("FGM: post-data[id=%d,sh=%d|%"PRIu64"|%d,uvm=%d|%d|%d|%d|%d|%d,"
               "overlap=%d,clip=%d,mcid=%d,bs=%d]: off=%td\n", idx,
               fgd->scaling_shift, fgd->ar_coeff_shift, fgd->grain_scale_shift,
               fgd->uv_mult[0], fgd->uv_luma_mult[0], fgd->uv_offset[0],
               fgd->uv_mult[1], fgd->uv_luma_mult[1], fgd->uv_offset[1],
               fgd->overlap_flag, fgd->clip_to_restricted_range,
               fgd->mc_identity, fgd->block_size,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }

    if (check_trailing_bits(gb, c->strict_std_compliance) < 0) goto error;

    return 0;

error:
    // clean-up all FGM data in this OBU
    for (int idx = 0, m = 1; idx < 8; idx++, m <<= 1) {
        if (mask & m) dav2d_ref_dec(&c->fgm[idx]);
    }
    return res;
}

static int parse_ci_hdr(Dav2dContentInterpretation *const ci, GetBits *const gb,
                        const int strict_std_compliance)
{
#define DEBUG_CI_HDR 0
#if DEBUG_CI_HDR
    const uint8_t *const init_ptr = gb->ptr;
#endif

    memset(ci, 0, sizeof(*ci));
    ci->scan_type = dav2d_get_bits(gb, 2);
    ci->color_description_present = dav2d_get_bit(gb);
    ci->chroma_sample_position_present = dav2d_get_bit(gb);
    ci->aspect_ratio_info_present = dav2d_get_bit(gb);
    ci->timing_info_present = dav2d_get_bit(gb);
    dav2d_get_bits(gb, 2); // reserved

#if DEBUG_CI_HDR
    printf("CI: post-flags[scan=%d,colordesc=%d,chrsamplepos=%d,"
           "aspectratio=%d,timinginfo=%d]: off=%td\n",
           ci->scan_type, ci->color_description_present,
           ci->chroma_sample_position_present, ci->aspect_ratio_info_present,
           ci->timing_info_present, (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    if (ci->color_description_present) {
        const unsigned color_description_idc = dav2d_get_golomb(gb, 2);
        if (color_description_idc > 127) goto error;
        ci->color.type = color_description_idc;
        switch (ci->color.type) {
        case DAV2D_COLOR_DESC_EXPLICIT:
            ci->color.pri = dav2d_get_bits(gb, 8);
            ci->color.trc = dav2d_get_bits(gb, 8);
            ci->color.mtrx = dav2d_get_bits(gb, 8);
            break;
        case DAV2D_COLOR_DESC_BT709SDR:
            ci->color.pri = DAV2D_COLOR_PRI_BT709;
            ci->color.trc = DAV2D_TRC_BT709;
            ci->color.mtrx = DAV2D_MC_BT709;
            break;
        case DAV2D_COLOR_DESC_BT2100PQ:
            ci->color.pri = DAV2D_COLOR_PRI_BT2020;
            ci->color.trc = DAV2D_TRC_SMPTE2084;
            ci->color.mtrx = DAV2D_MC_BT2020_NCL;
            break;
        case DAV2D_COLOR_DESC_BT2100HLG:
            ci->color.pri = DAV2D_COLOR_PRI_BT2020;
            ci->color.trc = DAV2D_TRC_HLG;
            ci->color.mtrx = DAV2D_MC_BT2020_NCL;
            break;
        case DAV2D_COLOR_DESC_SRGB:
            ci->color.pri = DAV2D_COLOR_PRI_BT709;
            ci->color.trc = DAV2D_TRC_SRGB;
            ci->color.mtrx = DAV2D_MC_IDENTITY;
            break;
        case DAV2D_COLOR_DESC_SRGBSYCC:
            ci->color.pri = DAV2D_COLOR_PRI_BT709;
            ci->color.trc = DAV2D_TRC_SRGB;
            ci->color.mtrx = DAV2D_MC_BT470BG;
            break;
        default:
            ci->color.pri = DAV2D_COLOR_PRI_UNKNOWN;
            ci->color.trc = DAV2D_TRC_UNKNOWN;
            ci->color.mtrx = DAV2D_MC_UNKNOWN;
            break;
        }
        ci->color.range = dav2d_get_bit(gb);

#if DEBUG_CI_HDR
        printf("CI: post-colordesc[id=%d,pri=%d,trc=%d,mtrx=%d,rng=%d]: off=%td\n",
               ci->color.type, ci->color.pri, ci->color.trc, ci->color.mtrx,
               ci->color.range, (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    } else {
        ci->color.pri = DAV2D_COLOR_PRI_UNKNOWN;
        ci->color.mtrx = DAV2D_MC_UNKNOWN;
        ci->color.trc = DAV2D_TRC_UNKNOWN;
    }

    if (ci->chroma_sample_position_present) {
        const unsigned chr_top = dav2d_get_vlc(gb);
        const unsigned chr_bottom = ci->scan_type == DAV2D_SCAN_TYPE_PROGRESSIVE ?
                                    chr_top : dav2d_get_vlc(gb);
        if (chr_top > DAV2D_CHR_BOTTOM || chr_bottom > DAV2D_CHR_BOTTOM)
            goto error;
        ci->chr[0] = chr_top;
        ci->chr[1] = chr_bottom;

#if DEBUG_CI_HDR
        printf("CI: post-chromasampleposition[chr=%d/%d]: off=%td\n",
               ci->chr[0], ci->chr[1], (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    } else {
        ci->chr[0] = ci->chr[1] = DAV2D_CHR_UNKNOWN;
    }

    if (ci->aspect_ratio_info_present) {
        ci->sar.type = dav2d_get_bits(gb, 8);
        switch (ci->sar.type) {
        case DAV2D_SAR_UNKNOWN:
            break;
#define case_sar(width, height) \
        case DAV2D_SAR_##width##_##height: \
            ci->sar.w = width; \
            ci->sar.h = height; \
            break
        case_sar(1, 1);
        case_sar(12, 11);
        case_sar(10, 11);
        case_sar(16, 11);
        case_sar(40, 33);
        case_sar(24, 11);
        case_sar(20, 11);
        case_sar(32, 11);
        case_sar(80, 33);
        case_sar(18, 11);
        case_sar(15, 11);
        case_sar(64, 33);
        case_sar(160, 99);
        case_sar(4, 3);
        case_sar(3, 2);
        case_sar(2, 1);
#undef case_sar
        case DAV2D_SAR_EXPLICIT:
            ci->sar.w = dav2d_get_vlc(gb);
            ci->sar.h = dav2d_get_vlc(gb);
            break;
        default: goto error;
        }

#if DEBUG_CI_HDR
        printf("CI: post-sampleaspectratio[id=%d,sar=%d:%d]: off=%td\n",
               ci->sar.type, ci->sar.w, ci->sar.h,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }

    if (ci->timing_info_present) {
        ci->timing.num_units_in_display_tick = dav2d_get_bits(gb, 32);
        ci->timing.time_scale = dav2d_get_bits(gb, 32);
        if (!ci->timing.num_units_in_display_tick || !ci->timing.time_scale)
            goto error;
        ci->timing.equal_elemental_interval = dav2d_get_bit(gb);
        if (ci->timing.equal_elemental_interval) {
            const unsigned t = dav2d_get_vlc(gb);
            if (t == ~0U) goto error;
            ci->timing.num_ticks_per_elemental_duration = t + 1;
        }

#if DEBUG_CI_HDR
        printf("CI: post-timinginfo[nuidt:%d,ts:%d,eei:%d,ntped:%d]: off=%td\n",
               ci->timing.num_units_in_display_tick,
               ci->timing.time_scale,
               ci->timing.equal_elemental_interval,
               ci->timing.num_ticks_per_elemental_duration,
               (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    }

    // extension is all bits until the trailing one, so
    // since we don't care about the contents anyway, we
    // can skip & ignore it if we don't care about strict
    // conformance
    if (!gb->error && !strict_std_compliance && !DEBUG_CI_HDR) return 0;

    ci->extension_present = dav2d_get_bit(gb);
    ptrdiff_t extension_bits = 0;
    if (ci->extension_present && read_extension_bits(gb, &extension_bits))
        goto error;
#if DEBUG_CI_HDR
    printf("CI: post-extension[%d,nbits=%td]: off=%td\n",
           ci->extension_present, extension_bits,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif
    return check_trailing_bits(gb, strict_std_compliance);

error:
    return -1;
}

static void parse_tile_hdr(Dav2dContext *const c, GetBits *const gb) {
    const int n_tiles = c->frame_hdr->tiling.t.cols * c->frame_hdr->tiling.t.rows;
    const int have_tile_pos = n_tiles > 1 ? dav2d_get_bit(gb) : 0;

    if (have_tile_pos) {
        const int n_bits = c->frame_hdr->tiling.t.log2_cols +
                           c->frame_hdr->tiling.t.log2_rows;
        c->tile[c->n_tile_data].start = dav2d_get_bits(gb, n_bits);
        c->tile[c->n_tile_data].end = dav2d_get_bits(gb, n_bits);
    } else {
        c->tile[c->n_tile_data].start = 0;
        c->tile[c->n_tile_data].end = n_tiles - 1;
    }
}

static int parse_multi_frame_hdr(Dav2dMultiFrameHeader *const hdr, GetBits *const gb,
                                 const int strict_std_compliance)
{
#define DEBUG_MULTI_FRAME_HDR 0

#if DEBUG_MULTI_FRAME_HDR
    const uint8_t *const init_ptr = &gb->ptr[-!!(gb->bits_left & 7)];
#endif

    memset(hdr, 0, sizeof(*hdr));
    const unsigned seq_hdr_id = dav2d_get_vlc(gb);
    const unsigned mfh_id_minus_1 = dav2d_get_vlc(gb);
    if (seq_hdr_id >= DAV2D_MAX_SEQ_NUM || mfh_id_minus_1 >= DAV2D_MAX_MFH_NUM - 1)
        return DAV2D_ERR(EINVAL);
    hdr->seq_hdr_id = seq_hdr_id;
    hdr->id = mfh_id_minus_1 + 1;
#if DEBUG_MULTI_FRAME_HDR
    printf("MULTIFRAMEHDR: post-ids[s:%d,f:%d]: off=%td\n",
           hdr->seq_hdr_id, hdr->id, (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    hdr->size.present = dav2d_get_bit(gb);
    if (hdr->size.present) {
        const int n_width_bits = dav2d_get_bits(gb, 4) + 1;
        const int n_height_bits = dav2d_get_bits(gb, 4) + 1;
        hdr->size.width = dav2d_get_bits(gb, n_width_bits) + 1;
        hdr->size.height = dav2d_get_bits(gb, n_height_bits) + 1;
    }
#if DEBUG_MULTI_FRAME_HDR
    printf("MULTIFRAMEHDR: post-size[%d,w:%d,h:%d]: off=%td\n",
           hdr->size.present, hdr->size.width, hdr->size.height,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    hdr->deblock.present = dav2d_get_bit(gb);
    if (hdr->deblock.present) {
        hdr->deblock.level_y[0] = dav2d_get_bit(gb);
        hdr->deblock.level_y[1] = dav2d_get_bit(gb);
        hdr->deblock.level_u = dav2d_get_bit(gb);
        hdr->deblock.level_v = dav2d_get_bit(gb);
    }
#if DEBUG_MULTI_FRAME_HDR
    printf("MULTIFRAMEHDR: post-deblock[%d,y:%d|%d,u:%d,v:%d]: off=%td\n",
           hdr->deblock.present, hdr->deblock.level_y[0],
           hdr->deblock.level_y[1], hdr->deblock.level_u, hdr->deblock.level_v,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    hdr->segmentation.present = dav2d_get_bit(gb);
    if (hdr->segmentation.present) {
        hdr->segmentation.ext = dav2d_get_bit(gb);
        hdr->segmentation.allow_change = dav2d_get_bit(gb);
        parse_seg_info(&hdr->segmentation.d, gb, hdr->segmentation.ext);
    }
#if DEBUG_MULTI_FRAME_HDR
    printf("MULTIFRAMEHDR: post-segmentation[%d,ext:%d,allow_change:%d]: off=%td\n",
           hdr->segmentation.present, hdr->segmentation.ext,
           hdr->segmentation.allow_change,
           (gb->ptr - init_ptr) * 8 - gb->bits_left);
#endif

    if (!gb->error && !strict_std_compliance) return 0;

    ptrdiff_t extension_bits;
    if (dav2d_get_bit(gb) && read_extension_bits(gb, &extension_bits))
        return DAV2D_ERR(EINVAL);
    return check_trailing_bits(gb, strict_std_compliance);
}

ptrdiff_t dav2d_parse_obus(Dav2dContext *const c, Dav2dData *const in) {
    GetBits gb;
    int res;

    dav2d_init_get_bits(&gb, in->data, in->sz);

    // length field
    const size_t len = dav2d_get_uleb128(&gb);
    dav2d_bytealign_get_bits(&gb);
    if (len > (size_t)(gb.ptr_end - gb.ptr)) goto error;
    gb.ptr_end = gb.ptr + len;

    const int has_extension = dav2d_get_bit(&gb);
    const enum Dav2dObuType type = dav2d_get_bits(&gb, 5);
    const int tlayer_id = dav2d_get_bits(&gb, 2);

    int mlayer_id = 0, xlayer_id = 0;
    if (has_extension) {
        mlayer_id = dav2d_get_bits(&gb, 3);
        xlayer_id = dav2d_get_bits(&gb, 5);
    }

    if (gb.error) goto error;

    // We must have read a whole number of bytes at this point (1 byte
    // for the header and whole bytes at a time when reading the
    // leb128 length field).
    assert(gb.bits_left == 0);

    // skip obu not belonging to the selected temporal/spatial layer
    if (type != DAV2D_OBU_SEQ_HDR && type != DAV2D_OBU_TD &&
        has_extension && c->operating_point_idc != 0)
    {
        const int in_temporal_layer = 1; //(c->operating_point_idc >> temporal_id) & 1;
        const int in_spatial_layer = 1; //(c->operating_point_idc >> (spatial_id + 8)) & 1;
        if (!in_temporal_layer || !in_spatial_layer)
            return gb.ptr_end - gb.ptr_start;
    }
#define DEBUG_OBU_HDR 0
    if (DEBUG_OBU_HDR)
        printf("OBU type=%d size=%td\n",
               type, gb.ptr_end - gb.ptr);

    switch (type) {
    case DAV2D_OBU_SEQ_HDR: {
        Dav2dRef *ref = dav2d_ref_create_using_pool(c->seq_hdr_pool,
                                                    sizeof(Dav2dSequenceHeader));
        if (!ref) return DAV2D_ERR(ENOMEM);
        Dav2dSequenceHeader *seq_hdr = ref->data;
        if ((res = parse_seq_hdr(seq_hdr, &gb, c->strict_std_compliance)) < 0) {
            dav2d_log(c, "Error parsing sequence header\n");
            dav2d_ref_dec(&ref);
            goto error;
        }

        const int op_idx =
        0; //c->operating_point < seq_hdr->num_operating_points ? c->operating_point : 0;
        c->operating_point_idc = 0;//seq_hdr->operating_points[op_idx].idc;
        (void)op_idx;
        const unsigned spatial_mask = c->operating_point_idc >> 8;
        c->max_spatial_id = spatial_mask ? ulog2(spatial_mask) : 0;

        // If we have read a sequence header which is different from
        // the old one, this is a new video sequence and can't use any
        // previous state. Free that state.

        if (!c->seq_hdr) {
            c->frame_hdr = NULL;
            c->frame_flags |= PICTURE_FLAG_NEW_SEQUENCE;
        } else if (memcmp(seq_hdr, c->seq_hdr, sizeof(Dav2dSequenceHeader))) {
            c->frame_hdr = NULL;
            c->mastering_display = NULL;
            c->content_light = NULL;
            dav2d_ref_dec(&c->mastering_display_ref);
            dav2d_ref_dec(&c->content_light_ref);
            dav2d_queue_flush(c);
            c->dpb_poc = c->dpb_mlayer = 0;
            for (int i = 0; i < DAV2D_NUM_REF_FRAMES; i++) {
                if (c->refs[i].p.p.frame_hdr)
                    dav2d_thread_picture_unref(&c->refs[i].p);
                dav2d_ref_dec(&c->refs[i].segmap);
                dav2d_ref_dec(&c->refs[i].ccsomap);
                dav2d_ref_dec(&c->refs[i].refmvs);
                dav2d_cdf_thread_unref(&c->cdf[i]);
            }
            for (int i = 0; i < 8; i++)
                dav2d_ref_dec(&c->fgm[i]);
            dav2d_ref_dec(&c->ci_ref);
            c->frame_flags |= PICTURE_FLAG_NEW_SEQUENCE;
        }
        dav2d_ref_dec(&c->seq_hdr_ref);
        c->seq_hdr_ref = ref;
        c->seq_hdr = seq_hdr;
        break;
    }
    case DAV2D_OBU_OPEN_LOOP_KF:
    case DAV2D_OBU_CLOSED_LOOP_KF:
    case DAV2D_OBU_LEADING_TILE_GRP:
    case DAV2D_OBU_TILE_GRP:
    case DAV2D_OBU_SWITCH:
    case DAV2D_OBU_LEADING_SEF:
    case DAV2D_OBU_SEF:
    case DAV2D_OBU_LEADING_TIP:
    case DAV2D_OBU_TIP:
    case DAV2D_OBU_BRIDGE:
    case DAV2D_OBU_RAS: {
        if (!c->seq_hdr) goto error;
        if (tlayer_id > c->seq_hdr->max_tlayer_id ||
            mlayer_id > c->seq_hdr->max_mlayer_id)
        {
            goto error;
        }
        const int first_layer_in_tu = !c->seen_layer_in_tu;
        c->seen_layer_in_tu = 1;
        const int hdr_only = type == DAV2D_OBU_SEF || type == DAV2D_OBU_LEADING_SEF ||
                             type == DAV2D_OBU_TIP || type == DAV2D_OBU_LEADING_TIP ||
                             type == DAV2D_OBU_BRIDGE /* || bru frame inactive */;
        const int first_tile = hdr_only || dav2d_get_bit(&gb);
        if (first_tile) {
            if (!c->frame_hdr_ref) {
                c->frame_hdr_ref = dav2d_ref_create_using_pool(c->frame_hdr_pool,
                                                               sizeof(Dav2dFrameHeader));
                if (!c->frame_hdr_ref) return DAV2D_ERR(ENOMEM);
            }
#ifndef NDEBUG
            // ensure that the reference is writable
            assert(dav2d_ref_is_writable(c->frame_hdr_ref));
#endif
            c->frame_hdr = c->frame_hdr_ref->data;
            memset(c->frame_hdr, 0, sizeof(*c->frame_hdr));
            c->frame_hdr->tlayer_id = tlayer_id;
            c->frame_hdr->mlayer_id = mlayer_id;
            c->frame_hdr->xlayer_id = xlayer_id;
            const unsigned hdr_start = dav2d_get_bits_pos(&gb);
            if ((res = parse_frame_hdr(c, &gb, type)) < 0) {
                c->frame_hdr = NULL;
                goto error;
            }
            c->n_frame_hdr_bits = dav2d_get_bits_pos(&gb) - hdr_start;
            // a closed-loop key frame that starts a temporal unit outputs all
            // pending frames and removes all references that it doesn't
            // refresh (it only refreshes some with multiple embedded layers)
            if (type == DAV2D_OBU_CLOSED_LOOP_KF && first_layer_in_tu) {
                dav2d_queue_flush(c);
                c->dpb_poc = c->dpb_mlayer = 0;
                for (int i = 0; i < DAV2D_NUM_REF_FRAMES; i++) {
                    if (c->frame_hdr->refresh_frame_flags & (1 << i)) continue;
                    if (c->refs[i].p.p.frame_hdr)
                        dav2d_thread_picture_unref(&c->refs[i].p);
                    dav2d_ref_dec(&c->refs[i].segmap);
                    dav2d_ref_dec(&c->refs[i].refmvs);
                    dav2d_ref_dec(&c->refs[i].ccsomap);
                    dav2d_cdf_thread_unref(&c->cdf[i]);
                }
            }
            for (int n = 0; n < c->n_tile_data; n++)
                dav2d_data_unref_internal(&c->tile[n].data);
            c->n_tile_data = 0;
            c->n_tiles = 0;
        } else {
            if (!c->frame_hdr || !c->n_tiles) goto error;
            if (dav2d_get_bit(&gb))
                dav2d_skip_bits(&gb, c->n_frame_hdr_bits);
        }

        if (hdr_only) {
            // This is actually a frame header OBU so read the
            // trailing bit and check for overrun.
            if (check_trailing_bits(&gb, c->strict_std_compliance) < 0) {
                c->frame_hdr = NULL;
                goto error;
            }
        }

        if (c->frame_size_limit && (int64_t)c->frame_hdr->width *
            c->frame_hdr->height > c->frame_size_limit)
        {
            dav2d_log(c, "Frame size %dx%d exceeds limit %u\n", c->frame_hdr->width,
                      c->frame_hdr->height, c->frame_size_limit);
            c->frame_hdr = NULL;
            return DAV2D_ERR(ERANGE);
        }

        if (hdr_only) break;

        if (c->n_tile_data_alloc < c->n_tile_data + 1) {
            if ((c->n_tile_data + 1) > INT_MAX / (int)sizeof(*c->tile)) goto error;
            struct Dav2dTileGroup *tile = dav2d_realloc(ALLOC_TILE, c->tile,
                                                        (c->n_tile_data + 1) * sizeof(*c->tile));
            if (!tile) return DAV2D_ERR(ENOMEM);
            c->tile = tile;
            memset(c->tile + c->n_tile_data, 0, sizeof(*c->tile));
            c->n_tile_data_alloc = c->n_tile_data + 1;
        }
        parse_tile_hdr(c, &gb);
        // Align to the next byte boundary and check for overrun.
        dav2d_bytealign_get_bits(&gb);
        if (gb.error) goto error;

        dav2d_data_ref(&c->tile[c->n_tile_data].data, in);
        c->tile[c->n_tile_data].data.data = gb.ptr;
        c->tile[c->n_tile_data].data.sz = (size_t)(gb.ptr_end - gb.ptr);
        // ensure tile groups are in order and sane, see 6.10.1
        if (c->tile[c->n_tile_data].start > c->tile[c->n_tile_data].end ||
            c->tile[c->n_tile_data].start != c->n_tiles ||
            c->tile[c->n_tile_data].end >= c->frame_hdr->tiling.t.cols *
                                           c->frame_hdr->tiling.t.rows)
        {
            for (int i = 0; i <= c->n_tile_data; i++)
                dav2d_data_unref_internal(&c->tile[i].data);
            c->n_tile_data = 0;
            c->n_tiles = 0;
            goto error;
        }
        c->n_tiles += 1 + c->tile[c->n_tile_data].end -
                          c->tile[c->n_tile_data].start;
        c->n_tile_data++;
        break;
    }
    case DAV2D_OBU_QM: {
        parse_qm_hdr(c, &gb);
        if (check_trailing_bits(&gb, c->strict_std_compliance) < 0)
            goto error;
        break;
    }
    case DAV2D_OBU_FGM: {
        if (!c->seq_hdr) goto error;
        if ((res = parse_fgm_hdr(c, &gb)) < 0) {
            if (res == DAV2D_ERR(ENOMEM)) return res;
            goto error;
        }
        break;
    }
    case DAV2D_OBU_CONTENT_INTERP: {
        Dav2dRef *ref = dav2d_ref_create_using_pool(c->ci_pool,
                                                    sizeof(Dav2dContentInterpretation));
        if (!ref) return DAV2D_ERR(ENOMEM);
        if (parse_ci_hdr(ref->data, &gb, c->strict_std_compliance) < 0) {
            dav2d_ref_dec(&ref);
            goto error;
        }
        dav2d_ref_dec(&c->ci_ref);
        c->ci_ref = ref;
        break;
    }
    case DAV2D_OBU_METADATA: {
#define DEBUG_OBU_METADATA 0
#if DEBUG_OBU_METADATA
        const uint8_t *const init_ptr = gb.ptr;
#endif
        // TODO: implement layer and persistence handling
        dav2d_get_bits(&gb, 4); // metadata_is_suffix, muh_layer_idc
        const int cancel = dav2d_get_bit(&gb);
        dav2d_get_bits(&gb, 3); // muh_persistence_idc
        const enum ObuMetaType meta_type = dav2d_get_uleb128(&gb);
        if (gb.error) goto error;

        if (cancel) {
            if (meta_type == OBU_META_HDR_CLL) {
                c->content_light = NULL;
                dav2d_ref_dec(&c->content_light_ref);
            } else if (meta_type == OBU_META_HDR_MDCV) {
                c->mastering_display = NULL;
                dav2d_ref_dec(&c->mastering_display_ref);
            }
            break;
        }

        switch (meta_type) {
        case OBU_META_HDR_CLL: {
            Dav2dRef *ref = dav2d_ref_create(ALLOC_OBU_META,
                                             sizeof(Dav2dContentLightLevel));
            if (!ref) return DAV2D_ERR(ENOMEM);
            Dav2dContentLightLevel *const content_light = ref->data;

            content_light->max_content_light_level = dav2d_get_bits(&gb, 16);
#if DEBUG_OBU_METADATA
            printf("CLLOBU: max-content-light-level: %d [off=%td]\n",
                   content_light->max_content_light_level,
                   (gb.ptr - init_ptr) * 8 - gb.bits_left);
#endif
            content_light->max_frame_average_light_level = dav2d_get_bits(&gb, 16);
#if DEBUG_OBU_METADATA
            printf("CLLOBU: max-frame-average-light-level: %d [off=%td]\n",
                   content_light->max_frame_average_light_level,
                   (gb.ptr - init_ptr) * 8 - gb.bits_left);
#endif

            if (check_trailing_bits(&gb, c->strict_std_compliance) < 0) {
                dav2d_ref_dec(&ref);
                goto error;
            }

            dav2d_ref_dec(&c->content_light_ref);
            c->content_light = content_light;
            c->content_light_ref = ref;
            break;
        }
        case OBU_META_HDR_MDCV: {
            Dav2dRef *ref = dav2d_ref_create(ALLOC_OBU_META,
                                             sizeof(Dav2dMasteringDisplay));
            if (!ref) return DAV2D_ERR(ENOMEM);
            Dav2dMasteringDisplay *const mastering_display = ref->data;

            for (int i = 0; i < 3; i++) {
                mastering_display->primaries[i][0] = dav2d_get_bits(&gb, 16);
                mastering_display->primaries[i][1] = dav2d_get_bits(&gb, 16);
#if DEBUG_OBU_METADATA
                printf("MDCVOBU: primaries[%d]: (%d, %d) [off=%td]\n", i,
                       mastering_display->primaries[i][0],
                       mastering_display->primaries[i][1],
                       (gb.ptr - init_ptr) * 8 - gb.bits_left);
#endif
            }
            mastering_display->white_point[0] = dav2d_get_bits(&gb, 16);
#if DEBUG_OBU_METADATA
            printf("MDCVOBU: white-point-x: %d [off=%td]\n",
                   mastering_display->white_point[0],
                   (gb.ptr - init_ptr) * 8 - gb.bits_left);
#endif
            mastering_display->white_point[1] = dav2d_get_bits(&gb, 16);
#if DEBUG_OBU_METADATA
            printf("MDCVOBU: white-point-y: %d [off=%td]\n",
                   mastering_display->white_point[1],
                   (gb.ptr - init_ptr) * 8 - gb.bits_left);
#endif
            mastering_display->max_luminance = dav2d_get_bits(&gb, 32);
#if DEBUG_OBU_METADATA
            printf("MDCVOBU: max-luminance: %d [off=%td]\n",
                   mastering_display->max_luminance,
                   (gb.ptr - init_ptr) * 8 - gb.bits_left);
#endif
            mastering_display->min_luminance = dav2d_get_bits(&gb, 32);
#if DEBUG_OBU_METADATA
            printf("MDCVOBU: min-luminance: %d [off=%td]\n",
                   mastering_display->min_luminance,
                   (gb.ptr - init_ptr) * 8 - gb.bits_left);
#endif
            if (check_trailing_bits(&gb, c->strict_std_compliance) < 0) {
                dav2d_ref_dec(&ref);
                goto error;
            }

            dav2d_ref_dec(&c->mastering_display_ref);
            c->mastering_display = mastering_display;
            c->mastering_display_ref = ref;
            break;
        }
        case OBU_META_ITUT_T35: {
            ptrdiff_t payload_size = gb.ptr_end - gb.ptr;
            // Don't take into account all the trailing bits for payload_size
            while (payload_size > 0 && !gb.ptr[payload_size - 1])
                payload_size--; // trailing_zero_bit x 8
            payload_size--; // trailing_one_bit + trailing_zero_bit x 7

            int country_code_extension_byte = 0;
            const int country_code = dav2d_get_bits(&gb, 8);
            payload_size--;
            if (country_code == 0xFF) {
                country_code_extension_byte = dav2d_get_bits(&gb, 8);
                payload_size--;
            }

            if (payload_size <= 0 || gb.ptr[payload_size] != 0x80) {
                dav2d_log(c, "Malformed ITU-T T.35 metadata message format\n");
                break;
            }

            if ((c->n_itut_t35 + 1) > INT_MAX / (int)sizeof(*c->itut_t35)) goto error;
            uint8_t *const payload = dav2d_malloc(ALLOC_OBU_META, payload_size);
            if (!payload) return DAV2D_ERR(ENOMEM);

            struct itut_t35_ctx_context *itut_t35_ctx = NULL;
            if (!c->n_itut_t35) {
                assert(!c->itut_t35_ref);
                itut_t35_ctx = dav2d_malloc(ALLOC_OBU_META, sizeof(struct itut_t35_ctx_context));
                if (!itut_t35_ctx) {
                    dav2d_free(payload);
                    return DAV2D_ERR(ENOMEM);
                }
            }

            struct Dav2dITUTT35 *itut_t35 = dav2d_realloc(ALLOC_OBU_META, c->itut_t35,
                                                          (c->n_itut_t35 + 1) * sizeof(*c->itut_t35));
            if (!itut_t35) {
                dav2d_free(itut_t35_ctx);
                dav2d_free(payload);
                return DAV2D_ERR(ENOMEM);
            }
            c->itut_t35 = itut_t35;
            memset(c->itut_t35 + c->n_itut_t35, 0, sizeof(*c->itut_t35));

            if (!c->n_itut_t35) {
                c->itut_t35_ref = dav2d_ref_init(&itut_t35_ctx->ref, c->itut_t35,
                                                 dav2d_picture_free_itut_t35, itut_t35_ctx, 0);
            } else {
                assert(c->itut_t35_ref &&
                       atomic_load_explicit(&c->itut_t35_ref->ref_cnt, memory_order_relaxed) == 1);
                itut_t35_ctx = c->itut_t35_ref->user_data;
                c->itut_t35_ref->const_data = (uint8_t *)c->itut_t35;
            }
            itut_t35_ctx->itut_t35 = c->itut_t35;
            itut_t35_ctx->n_itut_t35 = c->n_itut_t35 + 1;

            Dav2dITUTT35 *const itut_t35_metadata = &c->itut_t35[c->n_itut_t35];
            itut_t35_metadata->payload = payload;

            itut_t35_metadata->country_code = country_code;
            itut_t35_metadata->country_code_extension_byte = country_code_extension_byte;
            itut_t35_metadata->payload_size = payload_size;

            // We know that we've read a whole number of bytes and that the
            // payload is within the OBU boundaries, so just use memcpy()
            assert(gb.bits_left == 0);
            memcpy(itut_t35_metadata->payload, gb.ptr, payload_size);

            c->n_itut_t35++;
            break;
        }
        case OBU_META_TIMECODE:
        case OBU_META_DECODED_FRAME_HASH:
        case OBU_META_BANDING_HINTS:
        case OBU_META_ICC_PROFILE:
        case OBU_META_SCAN_TYPE:
        case OBU_META_TEMPORAL_POINT_INFO:
        case OBU_META_USER_DATA_UNREGISTERED:
            // ignore metadata OBUs we don't care about
            break;
        default:
            // print a warning but don't fail for unknown types
            dav2d_log(c, "Unknown Metadata OBU type %d\n", meta_type);
            break;
        }

        break;
    }
    case DAV2D_OBU_TD:
#if 0
        c->frame_flags |= PICTURE_FLAG_NEW_TEMPORAL_UNIT;
#endif
        memset(c->qm_protected, 0, sizeof(c->qm_protected));
        c->seen_layer_in_tu = 0;
        break;
    case DAV2D_OBU_PADDING:
        // ignore OBUs we don't care about
        break;
    case DAV2D_OBU_MULTI_FRAME_HDR: {
        Dav2dMultiFrameHeader *multi_frame_hdr =
            dav2d_malloc(ALLOC_OBU_HDR, sizeof(Dav2dMultiFrameHeader));
        if (!multi_frame_hdr) return DAV2D_ERR(ENOMEM);
        if (parse_multi_frame_hdr(multi_frame_hdr, &gb, c->strict_std_compliance) < 0) {
            dav2d_free(multi_frame_hdr);
            goto error;
        }
        if (c->multi_frame_hdrs[multi_frame_hdr->id])
            dav2d_free(c->multi_frame_hdrs[multi_frame_hdr->id]);
        c->multi_frame_hdrs[multi_frame_hdr->id] = multi_frame_hdr;
        break;
    }
    default:
        // print a warning but don't fail for unknown types
        dav2d_log(c, "Unknown OBU type %d of size %td\n", type, gb.ptr_end - gb.ptr);
        break;
    }

    if (c->seq_hdr && c->frame_hdr) {
        // FIXME handle bridge/bru also
        const int frame_without_data = c->frame_hdr->tip.frame_mode == DAV2D_TIP_FRAME_AS_OUTPUT;
        if (c->frame_hdr->show_existing_frame) {
            const int fidx = c->frame_hdr->existing_frame_idx;
            if (!c->refs[fidx].p.p.frame_hdr) goto error;
            switch (c->refs[fidx].p.p.frame_hdr->frame_type) {
            case DAV2D_FRAME_TYPE_INTER:
            case DAV2D_FRAME_TYPE_SWITCH:
                if (c->decode_frame_type > DAV2D_DECODEFRAMETYPE_REFERENCE)
                    goto skip;
                break;
            case DAV2D_FRAME_TYPE_INTRA:
                if (c->decode_frame_type > DAV2D_DECODEFRAMETYPE_INTRA)
                    goto skip;
                // fall-through
            default:
                break;
            }
            if (!c->refs[fidx].p.p.data[0]) goto error;
            Dav2dThreadPicture tp;
            memset(&tp, 0, sizeof(tp));
            dav2d_thread_picture_ref(&tp, &c->refs[fidx].p);
            if (tp.p.fgm_ref) {
                dav2d_ref_dec(&tp.p.fgm_ref);
                tp.p.fgm_ref = NULL;
                tp.p.fgm = NULL;
            }
            if (c->frame_hdr->film_grain.present &&
                c->fgm[c->frame_hdr->film_grain.id])
            {
                tp.p.fgm_ref = c->fgm[c->frame_hdr->film_grain.id];
                dav2d_ref_inc(tp.p.fgm_ref);
                tp.p.fgm = tp.p.fgm_ref->data;
            }
            memcpy(c->frame_hdr, tp.p.frame_hdr,
                   offsetof(Dav2dFrameHeader, film_grain));
            c->frame_hdr->show_existing_frame = 1;
            c->frame_hdr->existing_frame_idx = fidx;
            dav2d_ref_dec(&tp.p.frame_hdr_ref);
            tp.p.frame_hdr_ref = c->frame_hdr_ref;
            c->frame_hdr_ref = NULL;
            tp.p.frame_hdr = c->frame_hdr;
            c->frame_hdr = NULL;
            dav2d_queue_output(c, &tp, 1);
            dav2d_thread_picture_unref(&tp);
        } else if (c->n_tiles == c->frame_hdr->tiling.t.cols *
                                 c->frame_hdr->tiling.t.rows ||
                   frame_without_data)
        {
            switch (c->frame_hdr->frame_type) {
            case DAV2D_FRAME_TYPE_INTER:
            case DAV2D_FRAME_TYPE_SWITCH:
                if (c->decode_frame_type > DAV2D_DECODEFRAMETYPE_REFERENCE ||
                    (c->decode_frame_type == DAV2D_DECODEFRAMETYPE_REFERENCE &&
                     !c->frame_hdr->refresh_frame_flags))
                    goto skip;
                break;
            case DAV2D_FRAME_TYPE_INTRA:
                if (c->decode_frame_type > DAV2D_DECODEFRAMETYPE_INTRA ||
                    (c->decode_frame_type == DAV2D_DECODEFRAMETYPE_REFERENCE &&
                     !c->frame_hdr->refresh_frame_flags))
                    goto skip;
                // fall-through
            default:
                break;
            }
            if (!frame_without_data && !c->n_tile_data)
                goto error;
            if ((res = dav2d_submit_frame(c)) < 0)
                return res;
            assert(!c->n_tile_data);
            c->frame_hdr = NULL;
            c->n_tiles = 0;
        }
    }

    return gb.ptr_end - gb.ptr_start;

skip:
    // update refs with only the headers in case we skip the frame (like in
    // dav2d_submit_frame(), switch frames that refresh multiple slots are
    // only stored in the first of them, the others are emptied)
    for (int i = 0, first = 1; i < DAV2D_NUM_REF_FRAMES; i++) {
        if (c->frame_hdr->refresh_frame_flags & (1 << i)) {
            dav2d_thread_picture_unref(&c->refs[i].p);
            c->invalid_refs &= ~(1 << i);
            if (!first && c->frame_hdr->frame_type == DAV2D_FRAME_TYPE_SWITCH)
                continue;
            first = 0;
            c->refs[i].p.p.frame_hdr = c->frame_hdr;
            c->refs[i].p.p.seq_hdr = c->seq_hdr;
            c->refs[i].p.p.frame_hdr_ref = c->frame_hdr_ref;
            c->refs[i].p.p.seq_hdr_ref = c->seq_hdr_ref;
            dav2d_ref_inc(c->frame_hdr_ref);
            dav2d_ref_inc(c->seq_hdr_ref);
        }
    }

    dav2d_ref_dec(&c->frame_hdr_ref);
    c->frame_hdr = NULL;
    c->n_tiles = 0;

    return gb.ptr_end - gb.ptr_start;

error:
    dav2d_data_props_copy(&c->cached_error_props, &in->m);
    dav2d_log(c, gb.error ? "Overrun in OBU bit buffer\n" :
                            "Error parsing OBU data\n");
    return DAV2D_ERR(EINVAL);
}
