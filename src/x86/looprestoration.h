/*
 * Copyright © 2018, VideoLAN and dav2d authors
 * Copyright © 2018, Two Orioles, LLC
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
#include "src/looprestoration.h"

#define decl_wiener_filter_fns(ext) \
decl_wiener_filter_fn(BF(dav2d_wiener_multi, ext)); \
decl_wiener_filter_fn(BF(dav2d_wiener_single, ext)); \
decl_wiener_filter_fn(BF(dav2d_wiener_pretrained, ext)); \
decl_wiener_filter_uv_chroma_fn(BF(dav2d_wiener_uv_chroma, ext)); \
decl_wiener_filter_uv_luma_fn(BF(dav2d_wiener_uv_luma_420, ext));

decl_gdf_prep_fn(BF(dav2d_gdf_prep, avx2));
decl_gdf_add_fn(BF(dav2d_gdf_add, avx2));

decl_wiener_filter_fns(avx2);

static ALWAYS_INLINE void loop_restoration_dsp_init_x86(Dav2dLoopRestorationDSPContext *const c) {
    const unsigned flags = dav2d_get_cpu_flags();

    if (!(flags & DAV2D_X86_CPU_FLAG_AVX2)) return;

#if BITDEPTH == 8
    c->gdf_prep = BF(dav2d_gdf_prep, avx2);
    c->gdf_add = BF(dav2d_gdf_add, avx2);
    c->pc_wiener = BF(dav2d_wiener_pretrained, avx2);
    c->ns_wiener_multi = BF(dav2d_wiener_multi, avx2);
    c->ns_wiener_single = BF(dav2d_wiener_single, avx2);
    c->wiener_uv_chroma = BF(dav2d_wiener_uv_chroma, avx2);
    c->wiener_uv_luma[2] = BF(dav2d_wiener_uv_luma_420, avx2);
#endif

}
