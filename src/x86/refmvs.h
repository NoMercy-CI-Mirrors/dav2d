/*
 * Copyright © 2021, VideoLAN and dav2d authors
 * Copyright © 2021, Two Orioles, LLC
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

#include "src/cpu.h"
#include "src/refmvs.h"

decl_splat_mv_fn(dav2d_splat_mv_avx2);
decl_splat_warpmv_fn(dav2d_splat_warpmv_avx2);
decl_splat_comp_warpmv_fn(dav2d_splat_comp_warpmv_avx2);
decl_splat_comp_wedgemv_fn(dav2d_splat_comp_wedgemv_avx2);
decl_update_temporal_fn(dav2d_update_temporal_avx2);

decl_tip_proj_fn(dav2d_tip_projection_avx2);
decl_tip_fn(dav2d_tip_fill_holes_avx2);
decl_tip_fn(dav2d_tip_smoothen_avx2);
decl_fill_gap_proj_fn(dav2d_fill_gap_proj_avx2);
decl_fill_gap_traj_fn(dav2d_fill_gap_traj_avx2);
decl_load_tmvs_refs_fn(dav2d_load_tmvs_refs_avx2);

static ALWAYS_INLINE void refmvs_dsp_init_x86(Dav2dRefmvsDSPContext *const c) {
#if ARCH_X86_64
    const unsigned flags = dav2d_get_cpu_flags();

    if (!(flags & DAV2D_X86_CPU_FLAG_AVX2)) return;

    c->splat_mv = dav2d_splat_mv_avx2;
    c->splat_warpmv = dav2d_splat_warpmv_avx2;
    c->splat_comp_warpmv = dav2d_splat_comp_warpmv_avx2;
    c->splat_comp_wedgemv = dav2d_splat_comp_wedgemv_avx2;
    c->update_temporal = dav2d_update_temporal_avx2;

    c->tip_projection = dav2d_tip_projection_avx2;
    c->tip_fill_holes = dav2d_tip_fill_holes_avx2;
    c->tip_smoothen = dav2d_tip_smoothen_avx2;
    c->fill_gap_proj = dav2d_fill_gap_proj_avx2;
    c->fill_gap_traj = dav2d_fill_gap_traj_avx2;
    c->load_tmvs_refs = dav2d_load_tmvs_refs_avx2;
#endif
}
