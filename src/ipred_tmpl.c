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

#include <stdlib.h>
#include <string.h>

#include "common/attributes.h"
#include "common/intops.h"
#include "src/derivation.h"

#include "src/ibp.h"
#include "src/ipred.h"
#include "src/tables.h"

typedef struct {
    int8_t a;
    uint8_t b, c;
    int8_t d;
} DRFilter4Tap;

static const DRFilter4Tap dr_interp_filter[32] = {
    {   0, 128,   0,   0 },
    {  -2, 127,   4,  -1 },
    {  -3, 125,   8,  -2 },
    {  -5, 123,  13,  -3 },
    {  -6, 121,  17,  -4 },
    {  -7, 118,  22,  -5 },
    {  -9, 116,  27,  -6 },
    {  -9, 112,  32,  -7 },
    { -10, 109,  37,  -8 },
    { -11, 106,  41,  -8 },
    { -11, 102,  46,  -9 },
    { -12,  98,  52, -10 },
    { -12,  94,  56, -10 },
    { -12,  90,  61, -11 },
    { -12,  85,  66, -11 },
    { -12,  81,  71, -12 },
    { -12,  76,  76, -12 },
    { -12,  71,  81, -12 },
    { -11,  66,  85, -12 },
    { -11,  61,  90, -12 },
    { -10,  56,  94, -12 },
    { -10,  52,  98, -12 },
    {  -9,  46, 102, -11 },
    {  -8,  41, 106, -11 },
    {  -8,  37, 109, -10 },
    {  -7,  32, 112,  -9 },
    {  -6,  27, 116,  -9 },
    {  -5,  22, 118,  -7 },
    {  -4,  17, 121,  -6 },
    {  -3,  13, 123,  -5 },
    {  -2,   8, 125,  -3 },
    {  -1,   4, 127,  -2 }
};

static NOINLINE void
splat_dc(pixel *dst, const ptrdiff_t stride,
         const int width, int height, const int dc)
{
    do {
        for (int x = 0; x < width; x++)
            dst[x] = dc;
        dst += PXSTRIDE(stride);
    } while (--height);
}

static unsigned dc_gen_top(const pixel *const topleft,
                           const int width, const int skip)
{
    unsigned dc = width >> (1 + skip);
    for (int i = 0; i < width; i += 1 + skip)
       dc += topleft[1 + i];
    return dc >> ctz(width >> skip);
}

static void ipred_dc_top_c(pixel *dst, const ptrdiff_t stride,
                           const pixel *const topleft,
                           const int width, int height, const int a,
                           const int max_width, const int max_height
                           HIGHBD_DECL_SUFFIX)
{
    const unsigned dc = dc_gen_top(topleft, width, 0);

    if (a & ANGLE_IBP_FLAG) {
        const int h = height >> 2;
        const uint8_t *w_y = &dav2d_dc_ibp_weights[h];
        for (int y = 0; y < h; y++) {
            const int wy = 128 - w_y[y];
            const int dc_wy = dc * w_y[y];
            for (int x = 0; x < width; x++) {
                dst[x] = (topleft[x + 1] * wy + dc_wy + 64) >> 7;
            }
            dst += PXSTRIDE(stride);
        }
        height -= h;
    }

    splat_dc(dst, stride, width, height, dc);
}

static unsigned dc_gen_left(const pixel *const topleft,
                            const int height, const int skip)
{
    unsigned dc = height >> (1 + skip);
    for (int i = 0; i < height; i += 1 + skip)
       dc += topleft[-(1 + i)];
    return dc >> ctz(height >> skip);
}

static void ipred_dc_left_c(pixel *dst, const ptrdiff_t stride,
                            const pixel *const topleft,
                            int width, const int height, const int a,
                            const int max_width, const int max_height
                            HIGHBD_DECL_SUFFIX)
{
    const unsigned dc = dc_gen_left(topleft, height, 0);

    if (a & ANGLE_IBP_FLAG) {
        const int w = width >> 2;
        const uint8_t *w_x = &dav2d_dc_ibp_weights[w];
        for (int y = 0; y < height; y++) {
            const int left = topleft[-(y + 1)];
            for (int x = 0; x < w; x++) {
                dst[x] = (left * (128 - w_x[x]) + dc * w_x[x] + 64) >> 7;
            }
            dst += PXSTRIDE(stride);
        }
        dst -= PXSTRIDE(stride) * height;
        width -= w;
        dst += w;
    }

    splat_dc(dst, stride, width, height, dc);
}

static inline unsigned fast_div32_dc(const unsigned num, const unsigned den) {
    assert(den > 0 && den <= 255);
    int shift = ulog2(den);
    const int rem = den - (1 << shift);
    const int idx = rem << (7 - shift);
    assert(idx <= 128);
    shift += 9;
    return ((num * dav2d_div_recip[idx]) + ((1 << shift) >> 1)) >> shift;
}

static unsigned dc_gen(const pixel *const topleft,
                       const int width, const int height,
                       const int hskip, const int vskip
                       HIGHBD_DECL_SUFFIX)
{
    const int n_pel = (width >> hskip) + (height >> vskip);
    unsigned dc = 0;
    for (int i = 0; i < width; i += 1 + hskip)
       dc += topleft[i + 1];
    for (int i = 0; i < height; i += 1 + vskip)
       dc += topleft[-(i + 1)];
    if (!(n_pel & (n_pel - 1)))
        return (dc + (width >> hskip)) >> ctz(n_pel);

    return iclip_pixel(fast_div32_dc(dc, n_pel));
}

static void ipred_dc_c(pixel *dst, const ptrdiff_t stride,
                       const pixel *const topleft,
                       int width, int height, const int a,
                       const int max_width, const int max_height
                       HIGHBD_DECL_SUFFIX)
{
    const unsigned dc = dc_gen(topleft, width, height, 0, 0 HIGHBD_TAIL_SUFFIX);

    if (a & ANGLE_IBP_FLAG) {
        pixel *const p_dst = dst;
        const int h = height >> 2;
        const int w = width >> 2;
        const int x_start = width < height ? w : 0;
        const uint8_t *const w_y = &dav2d_dc_ibp_weights[h];
        for (int y = 0; y < h; y++) {
            const int wy = 128 - w_y[y];
            const int dc_wy = dc * w_y[y];
            for (int x = x_start; x < width; x++) {
                dst[x] = (topleft[x + 1] * wy + dc_wy + 64) >> 7;
            }
            dst += PXSTRIDE(stride);
        }

        const int y_start = width >= height ? h : 0;
        dst = p_dst + y_start * PXSTRIDE(stride);
        const uint8_t *const w_x = &dav2d_dc_ibp_weights[w];
        for (int y = y_start; y < height; y++) {
            const int left = topleft[-(y + 1)];
            for (int x = 0; x < w; x++) {
                dst[x] = (left * (128 - w_x[x]) + dc * w_x[x] + 64) >> 7;
            }
            dst += PXSTRIDE(stride);
        }
        dst = p_dst + (h * PXSTRIDE(stride) + w);
        width -= w;
        height -= h;
    }

    splat_dc(dst, stride, width, height, dc);
}

static void ipred_dc_128_c(pixel *dst, const ptrdiff_t stride,
                           const pixel *const topleft,
                           const int width, const int height, const int a,
                           const int max_width, const int max_height
                           HIGHBD_DECL_SUFFIX)
{
#if BITDEPTH == 16
    const int dc = (bitdepth_max + 1) >> 1;
#else
    const int dc = 128;
#endif
    splat_dc(dst, stride, width, height, dc);
}

static void ipred_v_c(pixel *dst, const ptrdiff_t stride,
                      const pixel *const topleft,
                      const int width, const int height, const int angle,
                      const int max_width, const int max_height
                      HIGHBD_DECL_SUFFIX)
{
    const int mrl_mul = !!(angle & ANGLE_MULTI_MRL_FLAG);
    const pixel *const top = &topleft[1];

    if (mrl_mul) {
        // Safe maximum size for edge buffers
        const int e_stride = (width + height) * 2 + 1;
        const pixel *const top2 = &topleft[1 + e_stride];
        for (int x = 0; x < width; x++) {
            dst[x] = (top[x] + top2[x] + 1) >> 1;
        }
        const pixel *const edge = dst;
        int y = 1;
        do {
            dst += PXSTRIDE(stride);
            pixel_copy(dst, edge, width);
        } while (++y < height);
        return;
    }

    for (int y = 0; y < height; y++) {
        pixel_copy(dst, top, width);
        dst += PXSTRIDE(stride);
    }
}

static void ipred_h_c(pixel *dst, const ptrdiff_t stride,
                      const pixel *const topleft,
                      const int width, const int height, const int angle,
                      const int max_width, const int max_height
                      HIGHBD_DECL_SUFFIX)
{
    const int mrl_mul = !!(angle & ANGLE_MULTI_MRL_FLAG);
    const pixel *left = &topleft[-1];

    if (mrl_mul) {
        // Safe maximum size for edge buffers
        const int e_stride = (width + height) * 2 + 1;
        const pixel *left2 = &topleft[e_stride - 1];
        for (int y = 0; y < height; y++) {
            const int v = (left[-y] + left2[-y] + 1) >> 1;
            pixel_set(dst, v, width);
            dst += PXSTRIDE(stride);
        }
        return;
    }

    for (int y = 0; y < height; y++) {
        pixel_set(dst, left[-y], width);
        dst += PXSTRIDE(stride);
    }
}

static void ipred_paeth_c(pixel *dst, const ptrdiff_t stride,
                          const pixel *const tl_ptr,
                          const int width, const int height, const int a,
                          const int max_width, const int max_height
                          HIGHBD_DECL_SUFFIX)
{
    const int topleft = tl_ptr[0];
    for (int y = 0; y < height; y++) {
        const int left = tl_ptr[-(y + 1)];
        for (int x = 0; x < width; x++) {
            const int top = tl_ptr[1 + x];
            const int base = left + top - topleft;
            const int ldiff = abs(left - base);
            const int tdiff = abs(top - base);
            const int tldiff = abs(topleft - base);

            dst[x] = ldiff <= tdiff && ldiff <= tldiff ? left :
                     tdiff <= tldiff ? top : topleft;
        }
        dst += PXSTRIDE(stride);
    }
}

static void ipred_smooth_c(pixel *dst, const ptrdiff_t stride,
                           const pixel *const topleft,
                           const int width, const int height, const int a,
                           const int max_width, const int max_height
                           HIGHBD_DECL_SUFFIX)
{
    const int bwl2 = ulog2(width), bhl2 = ulog2(height);
    const int rnd_ver = height >> 1;
    const int rnd_hor = width >> 1;
    const int n_pel = width * height;
    const int scale = (n_pel >= 64) + (n_pel > 512);
    const uint8_t *const weights = dav2d_sm_weights[scale];
    const int right = topleft[width + 1], bottom = topleft[-(height + 1)];

    for (int y = 0; y < height; y++) {
        const int left = topleft[-(y + 1)];
        const int diff_hor = left - right;
        const int off_ver = height - 1 - y;
        const int w_ver = weights[y];
        for (int x = 0; x < width; x++) {
            const int above = topleft[1 + x];
            const int mul_ver = (above - bottom) * off_ver;
            const int mul_hor = diff_hor * (width - 1 - x);
            int pred_ver = bottom + ((mul_ver + rnd_ver) >> bhl2);
            int pred_hor = right + ((mul_hor + rnd_hor) >> bwl2);
            pred_ver += ((above - pred_ver) * w_ver + 32) >> 6;
            pred_hor += ((left - pred_hor) * weights[x] + 32) >> 6;
            dst[x] = (pred_ver + pred_hor + 1) >> 1;
        }
        dst += PXSTRIDE(stride);
    }
}

static void ipred_smooth_v_c(pixel *dst, const ptrdiff_t stride,
                             const pixel *const topleft,
                             const int width, const int height, const int a,
                             const int max_width, const int max_height
                             HIGHBD_DECL_SUFFIX)
{
    const int bhl2 = ulog2(height);
    const int rnd = height >> 1;
    const int n_pel = width * height;
    const int scale = (n_pel >= 64) + (n_pel > 512);
    const uint8_t *const weights = dav2d_sm_weights[scale];
    const int bottom = topleft[-(height + 1)];

    for (int y = 0; y < height; y++) {
        const int off = height - 1 - y;
        const int w_ver = weights[y];
        for (int x = 0; x < width; x++) {
            const int above = topleft[1 + x];
            const int mul = (above - bottom) * off;
            const int pred = bottom + ((mul + rnd) >> bhl2);
            dst[x] = pred + (((above - pred) * w_ver + 32) >> 6);
        }
        dst += PXSTRIDE(stride);
    }
}

static void ipred_smooth_h_c(pixel *dst, const ptrdiff_t stride,
                             const pixel *const topleft,
                             const int width, const int height, const int a,
                             const int max_width, const int max_height
                             HIGHBD_DECL_SUFFIX)
{
    const int bwl2 = ulog2(width);
    const int rnd = width >> 1;
    const int n_pel = width * height;
    const int scale = (n_pel >= 64) + (n_pel > 512);
    const uint8_t *const weights = dav2d_sm_weights[scale];
    const int right = topleft[width + 1];

    for (int y = 0; y < height; y++) {
        const int left = topleft[-(y + 1)];
        const int diff = left - right;
        for (int x = 0; x < width; x++) {
            const int mul = diff * (width - 1 - x);
            const int pred = right + ((mul + rnd) >> bwl2);
            dst[x] = pred + (((left - pred) * weights[x] + 32) >> 6);
        }
        dst += PXSTRIDE(stride);
    }
}

static NOINLINE int get_filter_strength(const int wh, const int angle,
                                        const int is_sm)
{
    if (is_sm) {
        if (wh <= 8) {
            if (angle >= 64) return 2;
            if (angle >= 40) return 1;
        } else if (wh <= 16) {
            if (angle >= 48) return 2;
            if (angle >= 20) return 1;
        } else if (wh <= 24) {
            if (angle >=  4) return 3;
        } else {
            return 3;
        }
    } else {
        if (wh <= 8) {
            if (angle >= 56) return 1;
        } else if (wh <= 16) {
            if (angle >= 40) return 1;
        } else if (wh <= 24) {
            if (angle >= 32) return 3;
            if (angle >= 16) return 2;
            if (angle >=  8) return 1;
        } else if (wh <= 32) {
            if (angle >= 32) return 3;
            if (angle >=  4) return 2;
            return 1;
        } else {
            return 3;
        }
    }
    return 0;
}

static NOINLINE void filter_edge(pixel *const out, const int sz,
                                 const int lim_from, const int lim_to,
                                 const pixel *const in, const int from,
                                 const int to, const int strength)
{
    static const uint8_t kernel[3][5] = {
        { 0, 4, 8, 4, 0 },
        { 0, 5, 6, 5, 0 },
        { 2, 4, 4, 4, 2 }
    };

    assert(strength > 0);
    int i = 0;
    for (; i < imin(sz, lim_from); i++)
        out[i] = in[iclip(i, from, to - 1)];
    for (; i < imin(lim_to, sz); i++) {
        int s = 0;
        for (int j = 0; j < 5; j++)
            s += in[iclip(i - 2 + j, from, to - 1)] * kernel[strength - 1][j];
        out[i] = (s + 8) >> 4;
    }
    for (; i < sz; i++)
        out[i] = in[iclip(i, from, to - 1)];
}

static void ibp_blend(pixel *dst, const ptrdiff_t stride,
                      const pixel *tmp /* stride=64 */,
                      const int width, const int height, const int inv,
                      const uint8_t weights[16][16] HIGHBD_DECL_SUFFIX)
{
    const int x_shift = width >> (4 + 1);
    const int y_shift = height >> (4 + 1);

    for (int y = 0; y < height; y++) {
        const int wy = y >> y_shift;
        for (int x = 0; x < width; x++) {
            const int wx = x >> x_shift;
            const int weight = weights[inv ? wx : wy][inv ? wy : wx];
            dst[x] = (tmp[x] * (128 - weight) + dst[x] * weight + 64) >> 7;
        }
        dst += PXSTRIDE(stride);
        tmp += 64;
    }
}

static decl_angular_ipred_fn(ipred_z3_c);
static void ipred_z1_c(pixel *dst, const ptrdiff_t stride,
                       const pixel *const topleft_in,
                       const int width, const int height, int angle,
                       const int max_width, const int max_height
                       HIGHBD_DECL_SUFFIX)
{
    const int angle_flags = angle & ~(511 | ANGLE_IBP_FLAG);
    const int is_luma = angle & ANGLE_IS_LUMA;
    const int is_sm_t = !!(angle & ANGLE_SMOOTH_TOP_EDGE_FLAG);
    const int enable_intra_edge_filter = !!(angle & ANGLE_USE_EDGE_FILTER_FLAG);
    const int enable_ibp = !!(angle & ANGLE_IBP_FLAG);
    const int mrl_idx = (angle & ANGLE_MRL_IDX_MASK) >> ANGLE_MRL_IDX_SHIFT;
    const int mrl_mul = !!(angle & ANGLE_MULTI_MRL_FLAG);
    const int have_top = !!(angle & ANGLE_HAS_TOP_FLAG);
    angle &= 511;
    assert(angle < 90);

    if (mrl_mul) {
        const int e_stride = (width + height) * 2 + mrl_idx * 3 + 1;
        const pixel *tl2 = &topleft_in[e_stride];
        pixel tmp[64 * 64];
        assert(is_luma);
        ipred_z1_c(tmp, 64 * sizeof(pixel), topleft_in, width, height,
                   angle | (mrl_idx << ANGLE_MRL_IDX_SHIFT) | ANGLE_IS_LUMA,
                   max_width, max_height HIGHBD_TAIL_SUFFIX);
        ipred_z1_c(dst, stride, tl2, width, height, angle | ANGLE_IS_LUMA,
                   max_width, max_height HIGHBD_TAIL_SUFFIX);
        for (int y = 0; y < height; y++) {
            for (int x = 0; x < width; x++)
                dst[x] = (tmp[y * 64 + x] + dst[x] + 1) >> 1;
            dst += PXSTRIDE(stride);
        }
        return;
    }

    const int dx = dav2d_dr_intra_derivative[angle];
    const int max_base_x = (width + height) - 1 + (mrl_idx << 1);

    // Buffer organization:
    // - 1 pixel left padding;
    // - 1 pixel top/left;
    // - mrl_idx pixels extra between top/left and top (max 3);
    // - width pixels top;
    // - height pixels top/right;
    // - 2 * mrl_idx pixels extra between top/right and right padding (max 2 * 3);
    // - 2 pixels right padding.
    pixel filt[1 + 1 + 3 + 64 + 64 + 2 * 3 + 2], *const top = &filt[2 + mrl_idx];
    const int str = enable_intra_edge_filter && have_top && !mrl_idx ?
            get_filter_strength(width + height, 90 - angle, is_sm_t) : 0;
    const int sz = 1 + mrl_idx + width + height + mrl_idx * 2;
    if (str) {
        filter_edge(&filt[1], sz, 1, sz + max_width - width,
                    topleft_in, 0, sz, str);
    } else {
        pixel_copy(&filt[1], topleft_in, sz);
    }
    filt[0] = filt[1];
    filt[sz + 2] = filt[sz + 1] = filt[sz];

    for (int y = 0, xpos = dx * (1 + mrl_idx); y < height; y++, xpos += dx) {
        int base = xpos >> 6;
        if (base > max_base_x) {
            for (; y < height; y++) {
                pixel_set(&dst[y * PXSTRIDE(stride)], top[max_base_x], width);
            }
            break;
        }
        const int shift = (xpos & 0x3F) >> 1;
        const DRFilter4Tap f = dr_interp_filter[shift];
        for (int x = 0; x < width; x++, base++) {
            if (base > max_base_x) {
                pixel_set(&dst[y * PXSTRIDE(stride) + x], top[max_base_x],
                          width - x);
                break;
            }
            if (is_luma) {
                const int v = f.a * top[base - 1] + f.b * top[base] +
                              f.c * top[base + 1] + f.d * top[base + 2];
                dst[y * PXSTRIDE(stride) + x] = iclip_pixel((v + 64) >> 7);
            } else {
                const int v = (32 - shift) * top[base] + shift * top[base + 1];
                dst[y * PXSTRIDE(stride) + x] = iclip_pixel((v + 16) >> 5);
            }
        }
    }

    if (enable_ibp) {
        // I've observed the following values here:
        // angle | mode_idx |      intra mode | angle_delta | comment
        //    84 |        0 |       vert_pred |          -2 |
        //    73 |        1 |       vert_left |          +2 |
        //    67 |        2 |       vert_left |           0 |
        //    61 |        3 |       vert_left |          -2 |
        //    51 |        4 |  diag_down_left |          +2 |
        //    45 |        5 |  diag_down_left |           0 |
        //    39 |        6 |  diag_down_left |          -2 |
        //    29 |        6 | diag_down_right |          +2 | wide_angle_remap
        //    23 |        6 | diag_down_right |           0 | wide_angle_remap
        const int mode_idx = imin(10 - (angle >> 3), 6);
        pixel tmp[64 * 64];
        ipred_z3_c(tmp, 64 * sizeof(pixel), topleft_in, width, height,
                   (180 + angle) | angle_flags,
                   max_width, max_height HIGHBD_TAIL_SUFFIX);
        ibp_blend(dst, stride, tmp, width, height, 0,
                  dav2d_ibp_weights[mode_idx] HIGHBD_TAIL_SUFFIX);
    }
}

static void ipred_z2_c(pixel *dst, const ptrdiff_t stride,
                       const pixel *const topleft_in,
                       const int width, const int height, int angle,
                       const int max_width, const int max_height
                       HIGHBD_DECL_SUFFIX)
{
    const int mrl_mul = !!(angle & ANGLE_MULTI_MRL_FLAG);
    const int is_luma = angle & ANGLE_IS_LUMA;
    const int is_sm_l = !!(angle & ANGLE_SMOOTH_LEFT_EDGE_FLAG);
    const int is_sm_t = !!(angle & ANGLE_SMOOTH_TOP_EDGE_FLAG);
    const int enable_intra_edge_filter = !!(angle & ANGLE_USE_EDGE_FILTER_FLAG);
    const int mrl_idx = (angle & ANGLE_MRL_IDX_MASK) >> ANGLE_MRL_IDX_SHIFT;
    const int have_top = !!(angle & ANGLE_HAS_TOP_FLAG);
    const int have_left = !!(angle & ANGLE_HAS_LEFT_FLAG);
    angle &= 511;
    assert(angle > 90 && angle < 180);

    if (mrl_mul) {
        const int e_stride = (width + height) * 2 + mrl_idx * 3 + 1;
        const pixel *tl2 = &topleft_in[e_stride];
        pixel tmp[64 * 64];
        assert(is_luma);
        ipred_z2_c(tmp, 64 * sizeof(pixel), topleft_in, width, height,
                   angle | (mrl_idx << ANGLE_MRL_IDX_SHIFT) | ANGLE_IS_LUMA,
                   max_width, max_height HIGHBD_TAIL_SUFFIX);
        ipred_z2_c(dst, stride, tl2, width, height, angle | ANGLE_IS_LUMA,
                   max_width, max_height HIGHBD_TAIL_SUFFIX);
        for (int y = 0; y < height; y++) {
            for (int x = 0; x < width; x++)
                dst[x] = (tmp[y * 64 + x] + dst[x] + 1) >> 1;
            dst += PXSTRIDE(stride);
        }
        return;
    }

    const int dy = dav2d_dr_intra_derivative[angle - 90];
    const int dx = dav2d_dr_intra_derivative[180 - angle];

    // Buffer organization:
    // - 1 pixels top|left padding;
    // - 1 pixel top/left;
    // - mrl_idx pixels extra between top/left and left|top (max 3);
    // - height|width pixels left|top;
    // - 1 pixel bottom|right padding.
    pixel filt[1 + 1 + 3 + 64 + 1], *const top = &filt[mrl_idx];
    const int str_t = enable_intra_edge_filter && have_top && !mrl_idx ?
        get_filter_strength(width + height, angle - 90, is_sm_t) : 0;
    const int sz_t = 1 + width + mrl_idx;
    if (str_t) {
        filter_edge(&filt[1], sz_t, 1, sz_t + max_width - width,
                    topleft_in, 0, sz_t, str_t);
    } else {
        pixel_copy(&filt[1], topleft_in, sz_t);
    }
    filt[0] = filt[1];
    filt[sz_t + 1] = filt[sz_t];

    pixel filt2[1 + 1 + 3 + 64 + 1], *const left = &filt2[height + 2];
    const int str_l = enable_intra_edge_filter && have_left && !mrl_idx ?
        get_filter_strength(width + height, 180 - angle, is_sm_l) : 0;
    const int sz_l = 1 + height + mrl_idx;
    if (str_l) {
        filter_edge(&filt2[1], sz_l, height - max_height, sz_l - 1,
                    &topleft_in[-height], 0, sz_l, str_l);
    } else {
        pixel_copy(&filt2[1], &topleft_in[-(height + mrl_idx)], sz_l);
    }
    filt2[1 + sz_l] = filt2[sz_l];
    filt2[0] = filt2[1];

    for (int y = 0; y < height; y++) {
        const int ypos = y + 1;
        int xpos = -(ypos + mrl_idx) * dx;
        int x;
        for (x = 0; x < width && xpos < -(64 * (1 + mrl_idx)); x++, xpos += 64) {
            const int xpos_l = x + 1;
            const int ypos_l = (y << 6) - (xpos_l + mrl_idx) * dy;
            const int base_y = ypos_l >> 6;
            assert(base_y >= -(1 + mrl_idx));
            const int shift = (ypos_l & 0x3F) >> 1;
            if (is_luma) {
                const int v =
                    dr_interp_filter[shift].a * left[-(base_y + 1)] +
                    dr_interp_filter[shift].b * left[-(base_y + 2)] +
                    dr_interp_filter[shift].c * left[-(base_y + 3)] +
                    dr_interp_filter[shift].d * left[-(base_y + 4)];
                dst[x] = iclip_pixel((v + 64) >> 7);
            } else {
                const int v = (32 - shift) * left[-(base_y + 2)] +
                              shift * left[-(base_y + 3)];
                dst[x] = iclip_pixel((v + 16) >> 5);
            }
        }

        for (; x < width; x++, xpos += 64) {
            const int base_x = xpos >> 6;
            const int shift = (xpos & 0x3F) >> 1;
            if (is_luma) {
                const int v =
                    dr_interp_filter[shift].a * top[base_x + 1] +
                    dr_interp_filter[shift].b * top[base_x + 2] +
                    dr_interp_filter[shift].c * top[base_x + 3] +
                    dr_interp_filter[shift].d * top[base_x + 4];
                dst[x] = iclip_pixel((v + 64) >> 7);
            } else {
                const int v = (32 - shift) * top[base_x + 2] +
                              shift * top[base_x + 3];
                dst[x] = iclip_pixel((v + 16) >> 5);
            }
        }
        dst += PXSTRIDE(stride);
    }
}

static void ipred_z3_c(pixel *dst, const ptrdiff_t stride,
                       const pixel *const topleft_in,
                       const int width, const int height, int angle,
                       const int max_width, const int max_height
                       HIGHBD_DECL_SUFFIX)
{
    const int angle_flags = angle & ~(511 | ANGLE_IBP_FLAG);
    const int is_luma = angle & ANGLE_IS_LUMA;
    const int is_sm_l = !!(angle & ANGLE_SMOOTH_LEFT_EDGE_FLAG);
    const int enable_intra_edge_filter = !!(angle & ANGLE_USE_EDGE_FILTER_FLAG);
    const int have_left = !!(angle & ANGLE_HAS_LEFT_FLAG);
    const int enable_ibp = !!(angle & ANGLE_IBP_FLAG);
    const int mrl_idx =
        (angle & ANGLE_MRL_IDX_MASK) >> ANGLE_MRL_IDX_SHIFT;
    const int mrl_mul = !!(angle & ANGLE_MULTI_MRL_FLAG);
    angle &= 511;
    assert(angle > 180);

    if (mrl_mul) {
        const int e_stride = (width + height) * 2 + mrl_idx * 3 + 1;
        const pixel *tl2 = &topleft_in[e_stride];
        pixel tmp[64 * 64];
        assert(is_luma);
        ipred_z3_c(tmp, 64 * sizeof(pixel), topleft_in, width, height,
                   angle | (mrl_idx << ANGLE_MRL_IDX_SHIFT) | ANGLE_IS_LUMA,
                   max_width, max_height HIGHBD_TAIL_SUFFIX);
        ipred_z3_c(dst, stride, tl2, width, height, angle | ANGLE_IS_LUMA,
                   max_width, max_height HIGHBD_TAIL_SUFFIX);
        for (int y = 0; y < height; y++) {
            for (int x = 0; x < width; x++)
                dst[x] = (tmp[y * 64 + x] + dst[x] + 1) >> 1;
            dst += PXSTRIDE(stride);
        }
        return;
    }

    const int dy = dav2d_dr_intra_derivative[270 - angle];
    const int max_base_y = width + height - 1 + (mrl_idx << 1);

    // Buffer organization:
    // - 1 pixel top padding;
    // - 1 pixel top/left;
    // - mrl_idx pixels extra between top/left and left (max 3);
    // - height pixels left;
    // - width pixels bottom/left;
    // - 2 * mrl_idx pixels extra between bottom/left and bottom padding (max 2 * 3);
    // - 2 pixels bottom padding.
    pixel filt[1 + 1 + 3 + 64 + 64 + 2 * 3 + 2];
    pixel *const left = &filt[1 + width + height + mrl_idx * 2];
    const int n_px = width + height;
    const int str = enable_intra_edge_filter && !mrl_idx && have_left ?
        get_filter_strength(n_px, angle - 180, is_sm_l) : 0;
    const int sz = 1 + mrl_idx + width + height + mrl_idx * 2;
    if (str) {
        filter_edge(&filt[2], sz, height - max_height, sz - 1,
                    &topleft_in[1 - sz], 0, sz, str);
    } else {
        pixel_copy(&filt[2], &topleft_in[1 - sz], sz);
    }
    filt[0] = filt[1] = filt[2];
    filt[sz + 2] = filt[sz + 1];

    int ypos = dy * (1 + mrl_idx);
    for (int x = 0; x < width; x++, ypos += dy) {
        const int shift = (ypos & 0x3F) >> 1;
        const DRFilter4Tap f = dr_interp_filter[shift];
        for (int y = 0, base = ypos >> 6; y < height; y++, base++) {
            if (base <= max_base_y) {
                if (is_luma) {
                    const int v = f.a * left[-(base - 1)] + f.b * left[-base] +
                                  f.c * left[-(base + 1)] + f.d * left[-(base + 2)];
                    dst[y * PXSTRIDE(stride) + x] = iclip_pixel((v + 64) >> 7);
                } else {
                    const int v = (32 - shift) * left[-base] +
                                  shift * left[-(base + 1)];
                    dst[y * PXSTRIDE(stride) + x] = iclip_pixel((v + 16) >> 5);
                }
            } else {
                do {
                    dst[y * PXSTRIDE(stride) + x] = left[-max_base_y];
                } while (++y < height);
                break;
            }
        }
    }

    if (enable_ibp) {
        // I've observed the following values here:
        // angle | mode_idx |      intra mode | angle_delta | comment
        //   186 |        0 |        hor_pred |          +2 |
        //   197 |        1 |     hor_up_pred |          -2 |
        //   203 |        2 |     hor_up_pred |           0 |
        //   209 |        3 |     hor_up_pred |          +2 |
        //   219 |        4 | diag_down_right |          -2 |
        //   225 |        5 | diag_down_right |           0 |
        //   231 |        6 | diag_down_right |          +2 |
        //   241 |        6 |  diag_down_left |          -2 | wide_angle_remap
        //   247 |        6 |  diag_down_left |           0 | wide_angle_remap
        //   253 |        6 |  diag_down_left |          +2 | wide_angle_remap
        const int mode_idx = imin((angle - 183) >> 3, 6);
        pixel tmp[64 * 64];
        ipred_z1_c(tmp, 64 * sizeof(pixel), topleft_in, width, height,
                   (angle - 180) | angle_flags,
                   max_width, max_height HIGHBD_TAIL_SUFFIX);
        ibp_blend(dst, stride, tmp, width, height, 1,
                  dav2d_ibp_weights[mode_idx] HIGHBD_TAIL_SUFFIX);
    }
}

/* CFL EXPLICIT / IMPLICIT */

static NOINLINE void
cfl_pred(pixel *const ptrs[6], const ptrdiff_t *stride,
         const int wpad, const int hpad, const int w, const int h,
         const unsigned flags, const int implicit, const int ss_hor,
         const int ss_ver HIGHBD_DECL_SUFFIX)
{
    // For non subsampled blocks of at least 32px, padding can only be a
    // multiple of 8.
    const int wpad_mul = !ss_hor && w >= 32;
    const int hpad_mul = !ss_ver && h >= 32;
    // Padding stops at 56 luma as the block must be split if its luma part is
    // 128 but half or less of it is visible.
    // For smaller luma sizes, chroma is not split in inter intra regions, so
    // there, as little as only 8 luma pixels can be visible.
    // Exception: for non subsampled 8px blocks, 4px can be invisible.
    const int min_wpad = (w > 4) << wpad_mul;
    const int min_hpad = (h > 4) << hpad_mul;
    const int max_wpad = w / (4 << ((w << ss_hor) == 128)) - (1 << (!ss_hor && w > 8));
    const int max_hpad = h / (4 << ((h << ss_ver) == 128)) - (1 << (!ss_ver && h > 8));
    assert(!wpad || (wpad >= min_wpad && wpad <= max_wpad));
    assert(!hpad || (hpad >= min_hpad && hpad <= max_hpad));

    const int has_t = flags & CFL_HAS_TOP;
    const int has_l = flags & CFL_HAS_LEFT;
    const int xlim = w - 4 * wpad, ylim = h - 4 * hpad;
    const int skiph = w == 64, skipv = h == 64;
    const pixel *const ytop = ptrs[0], *const utop = ptrs[1], *const vtop = ptrs[2];
    const pixel *ypx = ptrs[3], *uleft = ptrs[4] - 1, *vleft = ptrs[5] - 1;
    const ptrdiff_t ystride = PXSTRIDE(stride[0]), cstride = PXSTRIDE(stride[1]);
    int dc[3] = { 0 }, x, y;

    int n_top = 0, n_left = 0, i = 0;
    int sum_x = 0, sum_xx = 0, sum_y[2] = { 0 }, sum_xy[2] = { 0 };
    pixel edge[3][8];
    if (implicit) {
        if (has_t && has_l) {
            if (w > h * 2) {
                n_top = 8;
                n_left = 0;
            } else if (h > w * 2) {
                n_top = 0;
                n_left = 8;
            } else {
                n_top = 4;
                n_left = 4;
            }
        } else {
            n_top = has_t ? imin(8, w) : 0;
            n_left = has_l ? imin(8, h) : 0;
        }
    }

    if (has_l) {
        const pixel *yleft = ypx - (1 + ss_hor);
        int step;
        if (n_left)
            step = h >> ctz(n_left);
        int l;
        for (y = 0; y < ylim; y++) {
            if (!(ss_hor | ss_ver)) {
                l = yleft[0] << 3;
            } else if (!ss_ver) {
                if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_GAUSS)
                    l = yleft[0] << 3;
                else if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_VSTRIP)
                    l = (yleft[-1] + 2 * yleft[0] + yleft[1]) << 1;
                else // CFL_FLT_TYPE_UNIFORM
                    l = (yleft[0] + yleft[1]) << 2;
            } else {
                if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_GAUSS)
                    l = yleft[-1] + 4 * yleft[0] + yleft[1] +
                        yleft[y ? -ystride : 0] + yleft[ystride];
                else if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_VSTRIP)
                    l = yleft[-1] + 2 * yleft[0] + yleft[1] +
                        yleft[-1 + ystride] + 2 * yleft[ystride] + yleft[1 + ystride];
                else // CFL_FLT_TYPE_UNIFORM
                    l = (yleft[0] + yleft[1] +
                         yleft[ystride] + yleft[1 + ystride]) << 1;
            }
            if (!skipv || !(y & 1)) {
                dc[0] += l;
                dc[1] += uleft[0];
                dc[2] += vleft[0];
            }
            if (implicit && n_left && !((y & (step - 1)) ^ (step >> 1))) {
                edge[0][i] = l >> 3;
                edge[1][i] = uleft[0];
                edge[2][i] = vleft[0];
                i++;
            }
            yleft += ystride * ((ptrdiff_t) 1 << ss_ver);
            uleft += cstride;
            vleft += cstride;
        }
        for (y = ylim; y < h; y++) {
            if (!skipv || !(y & 1)) {
                dc[0] += l;
                dc[1] += uleft[-cstride];
                dc[2] += vleft[-cstride];
            }
            if (implicit && n_left && !((y & (step - 1)) ^ (step >> 1))) {
                edge[0][i] = l >> 3;
                edge[1][i] = uleft[-cstride];
                edge[2][i] = vleft[-cstride];
                i++;
            }
        }
    }

    if (has_t) {
        int step;
        if (n_top)
            step = w >> ctz(n_top);
        int l;
        for (x = 0; x < xlim; x++) {
            const int xl = x << ss_hor;
            if (!(ss_hor | ss_ver)) {
                l = ytop[xl] << 3;
            } else if (!ss_ver) {
                if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_GAUSS)
                    l = ytop[xl] << 3;
                else if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_VSTRIP)
                    l = (ytop[imax(0, xl - 1)] + 2 * ytop[xl] + ytop[xl + 1]) << 1;
                else // CFL_FLT_TYPE_UNIFORM
                    l = (ytop[xl] + ytop[xl + 1]) << 2;
            } else {
                const int is_top_sb_edge = flags & CFL_IS_TOP_SB_EDGE;
                const ptrdiff_t bottom = is_top_sb_edge ? 0 : ystride;
                if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_GAUSS) {
                    l = ytop[imax(0, xl - 1)] + 4 * ytop[xl] + ytop[xl + 1] +
                        ytop[xl - bottom] + ytop[xl + bottom];
                } else if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_VSTRIP) {
                    l = ytop[imax(0, xl - 1)] + 2 * ytop[xl] + ytop[xl + 1] +
                        ytop[imax(0, xl - 1) + bottom] +
                        2 * ytop[xl + bottom] + ytop[xl + 1 + bottom];
                } else { // CFL_FLT_TYPE_UNIFORM
                    l = (ytop[xl] + ytop[xl + 1] +
                         ytop[xl + bottom] + ytop[xl + 1 + bottom]) << 1;
                }
            }
            if (!skiph || !(x & 1)) {
                dc[0] += l;
                dc[1] += utop[x];
                dc[2] += vtop[x];
            }
            if (implicit && n_top && !((x & (step - 1)) ^ (step >> 1))) {
                edge[0][i] = l >> 3;
                edge[1][i] = utop[x];
                edge[2][i] = vtop[x];
                i++;
            }
        }
        for (x = xlim; x < w; x++) {
            if (!skiph || !(x & 1)) {
                dc[0] += l;
                dc[1] += utop[xlim - 1];
                dc[2] += vtop[xlim - 1];
            }
            if (implicit && n_top && !((x & (step - 1)) ^ (step >> 1))) {
                edge[0][i] = l >> 3;
                edge[1][i] = utop[xlim - 1];
                edge[2][i] = vtop[xlim - 1];
                i++;
            }
        }
    }

    if (!has_t && !has_l) {
        dc[0] = 4 << bitdepth_from_max(bitdepth_max);
        dc[1] = (BITDEPTH_MAX + 1) >> 1;
        dc[2] = (BITDEPTH_MAX + 1) >> 1;
    } else {
        const int npx = (has_t ? w >> skiph : 0) + (has_l ? h >> skipv : 0);
        if (!(npx & (npx - 1))) {
            dc[0] = (dc[0] + (npx >> 1)) >> ctz(npx);
            dc[1] = (dc[1] + (npx >> 1)) >> ctz(npx);
            dc[2] = (dc[2] + (npx >> 1)) >> ctz(npx);
        } else {
            dc[0] = umin(fast_div32_dc(dc[0], npx), (BITDEPTH_MAX << 3) | 7);
            dc[1] = umin(fast_div32_dc(dc[1], npx), BITDEPTH_MAX);
            dc[2] = umin(fast_div32_dc(dc[2], npx), BITDEPTH_MAX);
        }
    }

    int alpha[2];
    if (implicit) {
        assert(i == n_left + n_top);
        for (int i = 0; i < n_left + n_top; i++) {
            sum_x    += edge[0][i];
            sum_y[0] += edge[1][i];
            sum_y[1] += edge[2][i];
            sum_xx    += edge[0][i] * edge[0][i];
            sum_xy[0] += edge[0][i] * edge[1][i];
            sum_xy[1] += edge[0][i] * edge[2][i];
        }
        const int count_l2 = (n_top + n_left > 0) ? ctz(n_top + n_left) : 0;
        const int den = sum_xx - (int)(((int64_t)sum_x * sum_x) >> count_l2);
        for (int pl = 0; pl < 2; pl++) {
            int num = sum_xy[pl] - (int)(((int64_t)sum_x * sum_y[pl]) >> count_l2);
            alpha[pl] = derive_alpha(num, den, 0);
        }
    } else {
        const int shu = CFL_ALPHA_U_SHIFT - 5;
        const int shv = CFL_ALPHA_V_SHIFT - 5;
        alpha[0] = ((int16_t) (flags & CFL_ALPHA_U_MASK)) >> shu;
        alpha[1] = ((int32_t) (flags & CFL_ALPHA_V_MASK)) >> shv;
    }

    pixel *dst[2] = { ptrs[4], ptrs[5] };
    for (int pl = 0; pl < 2; pl++) {
        if (!alpha[pl])
            splat_dc(dst[pl], stride[1], w, h, dc[1 + pl]);
    }
    for (y = 0; y < ylim; y++) {
        for (x = 0; x < xlim; x++) {
            int ac;
            const int xl = x << ss_hor;
            const int left = imax(xl & -64, xl - 1);
            if (!(ss_hor | ss_ver)) {
                ac = ypx[x] << 3;
            } else if (!ss_ver) {
                if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_GAUSS)
                    ac = ypx[xl] << 3;
                else if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_VSTRIP)
                    ac = (ypx[left] + 2 * ypx[xl] + ypx[xl + 1]) << 1;
                else // CFL_FLT_TYPE_UNIFORM
                    ac = (ypx[xl] + ypx[xl + 1]) << 2;
            } else {
                const ptrdiff_t bot = xl + ystride;
                if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_GAUSS) {
                    const ptrdiff_t top = (y & 31) == 0 ? xl : (xl - ystride);
                    ac = ypx[left] + 4 * ypx[xl] + ypx[xl + 1] +
                         ypx[top] + ypx[bot];
                } else if ((flags & CFL_FLT_TYPE) == CFL_FLT_TYPE_VSTRIP) {
                    ac = ypx[left] + 2 * ypx[xl] + ypx[xl + 1] +
                         ypx[left + ystride] + 2 * ypx[bot] + ypx[bot + 1];
                } else { // CFL_FLT_TYPE_UNIFORM
                    ac = (ypx[xl] + ypx[xl + 1] + ypx[bot] + ypx[bot + 1]) << 1;
                }
            }
            ac -= dc[0];
            for (int pl = 0; pl < 2; pl++) {
                if (alpha[pl]) {
                    int diff = alpha[pl] * ac;
                    int val = dc[1 + pl] + apply_sign((abs(diff) + 1024) >> 11, diff);
                    dst[pl][x] = iclip_pixel(val);
                }
            }
        }
        for (int pl = 0; pl < 2; pl++)
            if (alpha[pl]) {
                for (int xpad = x; xpad < w; xpad++)
                    dst[pl][xpad] = dst[pl][x - 1];
                dst[pl] += cstride;
            }
        ypx += ystride * ((ptrdiff_t) 1 << ss_ver);
    }
    for (int pl = 0; pl < 2; pl++)
        if (alpha[pl])
            for (y = ylim; y < h; y++) {
                memcpy(dst[pl], &dst[pl][-(1 + y - ylim) * cstride], w * sizeof(pixel));
                dst[pl] += cstride;
            }
}

#define cfl_explicit_fn(fmt, ss_hor, ss_ver) \
static void cfl_explicit_##fmt##_c(pixel *const *ptrs, \
                                   const ptrdiff_t *const stride, \
                                   const int wpad, const int hpad, \
                                   const int w, const int h, \
                                   const unsigned flags HIGHBD_DECL_SUFFIX) \
{ \
    cfl_pred(ptrs, stride, wpad, hpad, w, h, flags, 0, ss_hor, ss_ver HIGHBD_TAIL_SUFFIX); \
}

cfl_explicit_fn(420, 1, 1)
cfl_explicit_fn(422, 1, 0)
cfl_explicit_fn(444, 0, 0)

#define cfl_implicit_fn(fmt, ss_hor, ss_ver) \
static void cfl_implicit_##fmt##_c(pixel *const *ptrs, \
                                   const ptrdiff_t *const stride, \
                                   const int wpad, const int hpad, \
                                   const int w, const int h, \
                                   const unsigned flags HIGHBD_DECL_SUFFIX) \
{ \
    cfl_pred(ptrs, stride, wpad, hpad, w, h, flags, 1, ss_hor, ss_ver HIGHBD_TAIL_SUFFIX); \
}

cfl_implicit_fn(420, 1, 1)
cfl_implicit_fn(422, 1, 0)
cfl_implicit_fn(444, 0, 0)

/* CFL MHCCP */

static NOINLINE void
cfl_mh_gen_y_420_c(pixel *dst, const pixel *src, const pixel *const top_sb_edge,
                   const ptrdiff_t src_stride, const int needed_top_cols,
                   const int needed_left_rows, const int w, const int h,
                   const int padw, const int padh, const int flags,
                   const int filter_type)
{
    const int has_t = flags & CFL_HAS_TOP;
    const int has_l = flags & CFL_HAS_LEFT;
    const int dir = flags & CFL_DIR_MASK;
    const int n_left_cols = has_l ? 1 + (dir == CFL_DIR_LEFT): 0;
    const int n_top_rows = has_t ? 1 + (dir == CFL_DIR_TOP) : 0;

// ::
#define FILTER_UNIFORM(src, ...) \
    (src[c] + src[r] + src[b + c] + src[b + r]) >> 2
// :::
#define FILTER_VSTRIP(src, ...) \
    (src[l] + 2 * src[c] + src[r] + src[b + l] + 2 * src[b + c] + src[b + r]) >> 3
// -|-
#define FILTER_GAUSS(src, top) \
    (src[l] + 4 * src[c] + src[r] + (top)[c] + src[b + c]) >> 3
#define FILTER_TYPE(type, dst, idx, src, ...) \
    case CFL_FLT_TYPE_##type: \
        dst[idx] = FILTER_##type(src, __VA_ARGS__); \
        break
#define FILTER_TYPES(type0, type1, type2, dst, idx, src, ...) \
    switch (filter_type) { \
        FILTER_TYPE(type0, dst, idx, src, __VA_ARGS__); \
        FILTER_TYPE(type1, dst, idx, src, __VA_ARGS__); \
        FILTER_TYPE(type2, dst, idx, src, __VA_ARGS__); \
    }
#define FILTER(dst, idx, src, top) FILTER_TYPES(UNIFORM, VSTRIP, GAUSS, dst, idx, src, top)

    // tl+t+tr
    if (has_t) {
        const pixel *top = (top_sb_edge ? top_sb_edge :
            src - n_top_rows * 2 * src_stride) - n_left_cols * 2;
        const ptrdiff_t b = !top_sb_edge ? src_stride : 0;
        ptrdiff_t t = n_top_rows == 1 ? -b : 0;
        const int start = !has_l && dir == CFL_DIR_CENTER;
        assert(!padw || start + needed_top_cols <= w - padw * 4 + n_left_cols);
        pixel *dst_top = dst;
        for (int y = 0; y < n_top_rows; y++) {
            for (int x = start; x < start + needed_top_cols; x++) {
                const int c = x * 2, r = c + 1;
                const int l = (n_left_cols & 1) ? c - 1 : imax(c - 1, 0);
                FILTER(dst_top, x - start, top, &top[t]);
            }
            top += 2 * b;
            t = -b;
            dst_top += CFL_MH_TOP_STRIDE;
        }
    }

    // l+bl
    const int ystart = !has_t && dir == CFL_DIR_CENTER;
    assert(!padh || ystart + needed_left_rows <= h - padh * 4);
    const ptrdiff_t b = src_stride;
    const pixel *src_left = src + ystart * 2 * src_stride - n_left_cols * 2;
    const pixel *top_left = has_t || ystart ? top_sb_edge && !ystart ?
        top_sb_edge - n_left_cols * 2 : src_left - src_stride : src_left;
    pixel *dst_left = dst + CFL_MH_LEFT_OFFSET;

    for (int y = ystart; y < ystart + needed_left_rows; y++) {
        for (int x = 0; x < n_left_cols; x++) {
            const int c = x * 2, r = c + 1;
            const int l = (n_left_cols & 1) ? c - 1 : imax(c - 1, 0);
            FILTER(dst_left, x, src_left, top_left);
        }
        src_left += src_stride * 2;
        top_left = src_left - src_stride;
        dst_left += n_left_cols;
    }

    // blk
    dst += CFL_MH_BLK_OFFSET;
    const pixel *top = has_t ? top_sb_edge ? top_sb_edge : src - src_stride : src;
    for (int y = 0; y < h - padh * 4; y++) {
        for (int x = 0; x < w - padw * 4; x++) {
            const int c = x * 2, r = c + 1;
            const int l = !has_l ? imax(c - 1, 0) : c - 1;
            FILTER(dst, x, src, top);
        }
        src += src_stride * 2;
        top = src - src_stride;
        dst += w;
    }
#undef FILTER_UNIFORM
#undef FILTER_VSTRIP
#undef FILTER_GAUSS
#undef FILTER
}

static NOINLINE void
cfl_mh_gen_y_422_c(pixel *dst, const pixel *src, const pixel *const top_sb_edge,
                   const ptrdiff_t src_stride, const int needed_top_cols,
                   const int needed_left_rows, const int w, const int h,
                   const int padw, const int padh, const int flags,
                   const int filter_type)
{
    const int has_t = flags & CFL_HAS_TOP;
    const int has_l = flags & CFL_HAS_LEFT;
    const int dir = flags & CFL_DIR_MASK;
    const int n_left_cols = has_l ? 1 + (dir == CFL_DIR_LEFT): 0;
    const int n_top_rows = has_t ? 1 + (dir == CFL_DIR_TOP) : 0;

#define FILTER_UNIFORM(src, ...) (src[c] + src[r]) >> 1
#define FILTER_VSTRIP(src, ...) (src[l] + 2 * src[c] + src[r]) >> 2
#define FILTER_CENTER(src, ...) (src[c])
#define FILTER(dst, idx, src) FILTER_TYPES(UNIFORM, VSTRIP, CENTER, dst, idx, src)

    // tl+t+tr
    if (has_t) {
        const pixel *top = (top_sb_edge ? top_sb_edge :
            src - n_top_rows * src_stride) - n_left_cols * 2;
        const int start = !has_l && dir == CFL_DIR_CENTER;
        assert(!padw || start + needed_top_cols <= w - padw * 4 + n_left_cols);
        pixel *dst_top = dst;
        for (int y = 0; y < n_top_rows; y++) {
            for (int x = start; x < start + needed_top_cols; x++) {
                const int c = x * 2, r = c + 1;
                const int l = (n_left_cols & 1) ? c - 1 : imax(c - 1, 0);
                FILTER(dst_top, x - start, top);
            }
            top += !top_sb_edge * src_stride;
            dst_top += CFL_MH_TOP_STRIDE;
        }
    }

    // l+bl
    const int ystart = !has_t && dir == CFL_DIR_CENTER;
    assert(!padh || ystart + needed_left_rows <= h - padh * 4);
    const pixel *src_left = src + ystart * src_stride - n_left_cols * 2;
    pixel *dst_left = dst + CFL_MH_LEFT_OFFSET;
    for (int y = ystart; y < ystart + needed_left_rows; y++) {
        for (int x = 0; x < n_left_cols; x++) {
            const int c = x * 2, r = c + 1;
            const int l = (n_left_cols & 1) ? c - 1 : imax(c - 1, 0);
            FILTER(dst_left, x, src_left);
        }
        src_left += src_stride;
        dst_left += n_left_cols;
    }

    // blk
    dst += CFL_MH_BLK_OFFSET;
    for (int y = 0; y < h - padh * 4; y++) {
        for (int x = 0; x < w - padw * 4; x++) {
            const int c = x * 2, r = c + 1;
            const int l = !has_l ? imax(c - 1, 0) : c - 1;
            FILTER(dst, x, src);
        }
        src += src_stride;
        dst += w;
    }
#undef FILTER_UNIFORM
#undef FILTER_VSTRIP
#undef FILTER_CENTER
#undef FILTER_TYPE
#undef FILTER_TYPES
#undef FILTER
}

#define cfl_mh_gen_y_fn(ss, ucflt, lcflt) \
static void \
cfl_mh_gen_y_##ss##_##lcflt##_c(pixel *const dst, const pixel *const src, \
                                const pixel *const top_sb_edge, \
                                ptrdiff_t const src_stride, const int refw, \
                                const int refh, int const w, int const h, \
                                const int padw, const int padh, int flags) \
{ \
    cfl_mh_gen_y_##ss##_c(dst, src, top_sb_edge, PXSTRIDE(src_stride), \
                          refw, refh, w, h, padw, padh, flags, \
                          CFL_FLT_TYPE_##ucflt); \
}

cfl_mh_gen_y_fn(420, UNIFORM, uniform)
cfl_mh_gen_y_fn(420, VSTRIP, vstrip)
cfl_mh_gen_y_fn(420, GAUSS, gauss)
cfl_mh_gen_y_fn(422, UNIFORM, uniform)
cfl_mh_gen_y_fn(422, VSTRIP, vstrip)
cfl_mh_gen_y_fn(422, CENTER, center)

static NOINLINE void
cfl_mh_gen_y_444_c(pixel *dst, const pixel *src, const pixel *const top_sb_edge,
                   const ptrdiff_t src_stride, const int needed_top_cols,
                   const int needed_left_rows, const int w, const int h,
                   const int padw, const int padh, const int flags)
{
    const int has_t = flags & CFL_HAS_TOP;
    const int has_l = flags & CFL_HAS_LEFT;
    const int dir = flags & CFL_DIR_MASK;
    const int n_left_cols = has_l ? 1 + (dir == CFL_DIR_LEFT): 0;
    const int n_top_rows = has_t ? 1 + (dir == CFL_DIR_TOP) : 0;

    // tl+t+tr
    if (has_t) {
        const pixel *top = (top_sb_edge ? top_sb_edge :
            src - n_top_rows * PXSTRIDE(src_stride)) - n_left_cols;
        const int start = !has_l && dir == CFL_DIR_CENTER;
        assert(!padw || start + needed_top_cols <= w - padw * 4 + n_left_cols);
        pixel *dst_top = dst;
        for (int y = 0; y < n_top_rows; y++) {
            memcpy(dst_top, top + start, needed_top_cols * sizeof(pixel));
            top += !top_sb_edge * PXSTRIDE(src_stride);
            dst_top += CFL_MH_TOP_STRIDE;
        }
    }

    // l+bl
    const int ystart = !has_t && dir == CFL_DIR_CENTER;
    assert(!padh || ystart + needed_left_rows <= h - padh * 4);
    const pixel *src_left = src + ystart * PXSTRIDE(src_stride) - n_left_cols;
    pixel *dst_left = dst + CFL_MH_LEFT_OFFSET;
    for (int y = ystart; y < ystart + needed_left_rows; y++) {
        for (int x = 0; x < n_left_cols; x++)
            dst_left[x] = src_left[x];
        src_left += PXSTRIDE(src_stride);
        dst_left += n_left_cols;
    }

    // blk
    dst += CFL_MH_BLK_OFFSET;
    for (int y = 0; y < h - padh * 4; y++) {
        memcpy(dst, src, (w - padw * 4) * sizeof(pixel));
        src += PXSTRIDE(src_stride);
        dst += w;
    }
}

#define SQRND(v) ((int) (((unsigned) (v) * (v) + mid) >> bd))
#define GEN_MATRIX() \
    do { \
        mat[0][0] += v0 * v0; \
        mat[0][1] += v0 * v1; \
        mat[0][2] += v0 << (bd - 1); \
        mat[1][1] += v1 * v1; \
        mat[1][2] += v1 << (bd - 1); \
    } while (0);

static void
cfl_mh_gen_mat_c(int32_t mat[3][4], pixel imat[2][CFL_MH_MAX_EDGE_SAMPLES],
                 const pixel *y, const int refw, const int refh,
                 const int flags HIGHBD_DECL_SUFFIX)
{
    const int bd = bitdepth_from_max(bitdepth_max);
    const int mid = 1 << (bd - 1);
    const int has_t = !!(flags & CFL_HAS_TOP);
    const int has_l = !!(flags & CFL_HAS_LEFT);
    const int dir = flags & CFL_DIR_MASK;
    const int dir_t = dir == CFL_DIR_TOP;
    const int dir_l = dir == CFL_DIR_LEFT;
    const int n_left = has_l ? 1 + dir_l : 0;
    const pixel *left = y + CFL_MH_LEFT_OFFSET;

    memset(mat, 0, 3 * sizeof(*mat));

    int n = 0;
    if (has_t) {
        const int start = !has_l && dir_t;
        for (int i = start; i < start + refw; i++, n++) {
            const int v0 = y[i];
            const int v1 = SQRND(y[dir_t * CFL_MH_TOP_STRIDE + i + dir_l]);
            imat[0][n] = v0;
            imat[1][n] = v1;
            GEN_MATRIX();
        }
    }
    if (has_l) {
        const int extra_tl = has_t && dir_t;
        if (extra_tl) {
            const int v0 = y[CFL_MH_TOP_STRIDE];
            const int v1 = SQRND(left[0]);
            imat[0][n] = v0;
            imat[1][n++] = v1;
            GEN_MATRIX();
        }
        const int start = dir_l && !has_t;
        for (int i = start; i < start + refh - extra_tl; i++, n++) {
            const int v0 = left[i * n_left];
            const int v1 = SQRND(left[(i + dir_t) * n_left + dir_l]);
            imat[0][n] = v0;
            imat[1][n] = v1;
            GEN_MATRIX();
        }
    }
    mat[2][2] = n << ((bd - 1) << 1);

    const int nl2 = 31 - clz(n);
    const int mat_sh = 22 - 2 * bd - nl2 - !!(n & ((1 << nl2) - 1));
    if (mat_sh > 0)
        for (int i = 0; i < 3; i++)
            for (int j = i; j < 3; j++)
                mat[i][j] <<= mat_sh;
    else if (mat_sh < 0)
        for (int i = 0; i < 3; i++)
            for (int j = i; j < 3; j++)
                mat[i][j] >>= -mat_sh;
    mat[0][0] += 2 << (bd - 8);
    mat[1][1] += 2 << (bd - 8);
    mat[2][2] += 2 << (bd - 8);
    mat[1][0] = mat[0][1];
    mat[2][0] = mat[0][2];
    mat[2][1] = mat[1][2];
}

static void get_div_scale_sh(int d, int *scale, int *sh) {
    d = imax(1, abs(d));
    *sh = ulog2(d);
    // 1. Normalize D into fixed-point format with 14 fractional bits.
    const int nsh = *sh - 14;
    if (nsh >= 0) {
        const int rnd = (nsh > 0) ? 1 << (nsh - 1) : 0;
        d = (d + rnd) >> nsh;
    } else {
        d <<= -nsh;
    }
    // 2. Clip the scaled value to make sure it's within the valid range
    // [1, 2), represented as： [1 << 14, (1 << 15) - 1].
    // The rounding in 1. may push the value out of range, so clipping is needed.
    d = iclip(d, 1, 0x7fff);
    // 3. Extract the fractional part of the normalized denominator d.
    d &= (1 << 14) - 1;

    const int idx = d >> 11;
    const uint8_t coefw = dav2d_div_scale_sh_coefw[idx];
    const uint16_t bias = dav2d_div_scale_sh_bias[idx];
    d -= dav2d_div_scale_sh_offset[idx];
    *scale = (((coefw * ((d * d) >> 14)) >> 8) - (d >> 1) + bias) << 2;
}

/*
 * Approximate ((a * b) + round) >> shift using only 32-bit intermediates.
 * Strategy:
 *   1. Right-shift a and/or b by sh1/sh2 so that (bits(a)-sh1)+(bits(b)-sh2) <= 31.
 *   2. Compensate in the final right shift: adj = sh - (ash + bsh).
 *   3. Perform symmetric round-to-nearest (round half away from zero).
 * This keeps all intermediates in 32-bit while keeping the mean error low.
 */
static int mul32(int a, int b, int sh) {
    const int a2 = ulog2(abs(a) | 1) + 1;
    const int b2 = ulog2(abs(b) | 1) + 1;
    // 1. Decide how many bits to drop in total to avoid mul overflow
    const int drop = a2 + b2 > 29 ? a2 + b2 - 29 : 0;
    // 2. Split the drop across a and b to minimize error
    const int ash = drop >> 1;
    const int bsh = drop - ash;
    const int adj = sh - drop;
    const int mul = (a >> ash) * (b >> bsh);
    if (adj <= 0) return mul;
    assert(adj <= 29);
    // 3. Final right shift with symmetric rounding to nearest
    const unsigned bias = 1U << (adj - 1);
    return mul >= 0 ?
        (int) (((unsigned) mul + bias) >> adj) :
        -(int) (((unsigned) -mul + bias) >> adj);
}

static void
cfl_mh_calc_alphas_c(int alpha[4], const pixel *const c,
                     const pixel *const top_sb_edge, const ptrdiff_t stride,
                     const int refw, const int refh,
                     const int32_t mat[3][4], const pixel imat[2][CFL_MH_MAX_EDGE_SAMPLES],
                     const int edge_flags HIGHBD_DECL_SUFFIX)
{
    const int bd = bitdepth_from_max(bitdepth_max);
    const int has_t = !!(edge_flags & CFL_HAS_TOP);
    const int has_l = !!(edge_flags & CFL_HAS_LEFT);

    alpha[0] = alpha[1] = alpha[2] = 0;

    int n = 0;
    if (has_t) {
        const pixel *const top = top_sb_edge ?
            top_sb_edge - has_l : c - PXSTRIDE(stride) - has_l;
        for (int i = !has_l; i < !has_l + refw; i++, n++) {
            alpha[0] += imat[0][n] * top[i];
            alpha[1] += imat[1][n] * top[i];
            alpha[2] += top[i] << (bd - 1);
        }
    }
    if (has_l) {
        for (int i = !has_t; i < !has_t + refh; i++, n++) {
            const int v = c[i * PXSTRIDE(stride) - 1];
            alpha[0] += imat[0][n] * v;
            alpha[1] += imat[1][n] * v;
            alpha[2] += v << (bd - 1);
        }
    }
    const int nl2 = 31 - clz(n);
    const int mat_sh = 22 - 2 * bd - nl2 - !!(n & ((1 << nl2) - 1));
    if (mat_sh > 0) {
        alpha[0] <<= mat_sh;
        alpha[1] <<= mat_sh;
        alpha[2] <<= mat_sh;
    } else if (mat_sh < 0) {
        alpha[0] >>= -mat_sh;
        alpha[1] >>= -mat_sh;
        alpha[2] >>= -mat_sh;
    }
    // alpha holds the results of the system of linear equations

    // Gaussian elimination
    int tmp[3][2], scale, sh;
    // col0
    get_div_scale_sh(mat[0][0], &scale, &sh);
    //   row0 /= row0[0]
    tmp[0][0] = mul32(mat[0][1], scale, sh);
    tmp[0][1] = mul32(mat[0][2], scale, sh);
    alpha[0]  = mul32(alpha[0],  scale, sh);
    //   row1 -= row1[0] * row0
    tmp[1][0] = mat[1][1] - mul32(mat[1][0], tmp[0][0], 16);
    tmp[1][1] = mat[1][2] - mul32(mat[1][0], tmp[0][1], 16);
    alpha[1]  -= mul32(mat[1][0], alpha[0],  16);
    //   row2 -= row2[0] * row0
    tmp[2][0] = mat[2][1] - mul32(mat[2][0], tmp[0][0], 16);
    tmp[2][1] = mat[2][2] - mul32(mat[2][0], tmp[0][1], 16);
    alpha[2]  -= mul32(mat[2][0], alpha[0],  16);
    // col1
    get_div_scale_sh(tmp[1][0], &scale, &sh);
    //   row1 /= row1[1]
    tmp[1][1] = mul32(tmp[1][1], scale, sh);
    alpha[1]  = mul32(alpha[1],  scale, sh);
    //   row2 -= row2[1] * row1
    tmp[2][1] -= mul32(tmp[2][0], tmp[1][1], 16);
    alpha[2]  -= mul32(tmp[2][0], alpha[1],  16);
    // col2
    get_div_scale_sh(tmp[2][1], &scale, &sh);
    //   a2 /= row2[2]
    alpha[2] = mul32(alpha[2], scale, sh);
    //   a1 -= row1[2] * a2
    alpha[1] -= mul32(tmp[1][1], alpha[2], 16);
    //   a0 -= row0[1] * a1 + row0[2] * a2
    alpha[0] -= mul32(tmp[0][0], alpha[1], 16) + mul32(tmp[0][1], alpha[2], 16);
}

static void
cfl_mh_pred_c(pixel *dst, const ptrdiff_t dst_stride, const pixel *src,
              const int w, const int h, const int alpha[4], const int edge_flags,
              const enum CflMhDir dir HIGHBD_DECL_SUFFIX)
{
    const int bd = bitdepth_from_max(bitdepth_max);
    const int mid = 1 << (bd - 1);
    const int has_t = !!(edge_flags & CFL_HAS_TOP);
    const int has_l = !!(edge_flags & CFL_HAS_LEFT);
    const int dir_t = dir == CFL_DIR_TOP;
    const int dir_l = dir == CFL_DIR_LEFT;
    const pixel *const left = src + 32 * 32;

    const int a2v2 = mul32(alpha[2], mid, 16);
    int y = 0;
    for (; y < dir_t && has_t; y++) {
        for (int x = 0; x < w; x++) {
            const int v0 = src[x - CFL_MH_TOP_STRIDE + has_l];
            const int v1 = SQRND(src[x]);
            dst[x] = iclip_pixel(mul32(alpha[0], v0, 16) +
                                 mul32(alpha[1], v1, 16) + a2v2);
        }
        src += w;
        dst += dst_stride;
    }
    for (; y < h; y++) {
        int x = 0;
        for (; x < dir_l && has_l; x++) {
            const int v0 = left[y * 2 + 1];
            const int v1 = SQRND(src[0]);
            dst[0] = iclip_pixel(mul32(alpha[0], v0, 16) +
                                 mul32(alpha[1], v1, 16) + a2v2);
        }
        for (; x < w; x++) {
            const int v0 = src[dir_t ? x - !!y * w :
                               dir_l ? imax(x - 1, 0) : x];
            const int v1 = SQRND(src[x]);
            dst[x] = iclip_pixel(mul32(alpha[0], v0, 16) +
                                 mul32(alpha[1], v1, 16) + a2v2);
        }
        src += w;
        dst += dst_stride;
    }
}

#define cfl_mh_pred_fn(name, dir) \
static void \
cfl_mh_pred_##name##_c(pixel *dst, ptrdiff_t dst_stride,  const pixel *src, \
                       int w, int h, const int alpha[4], int edge_flags \
                       HIGHBD_DECL_SUFFIX) \
{ \
    cfl_mh_pred_c(dst, PXSTRIDE(dst_stride), src, w, h, alpha, edge_flags, dir \
                  HIGHBD_TAIL_SUFFIX); \
}

cfl_mh_pred_fn(c, CFL_DIR_CENTER)
cfl_mh_pred_fn(t, CFL_DIR_TOP)
cfl_mh_pred_fn(l, CFL_DIR_LEFT)

static void pal_pred_c(pixel *dst, const ptrdiff_t stride,
                       const pixel *const pal, const uint8_t *idx,
                       const int w, const int h)
{
    assert(w * h >= 64); // >= 4x16, >= 8x8 or >= 16x4; 4x4/4x8/8x4 are not allowed
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x += 2) {
            const int i = *idx++;
            assert(!(i & 0x88));
            dst[x + 0] = pal[i & 7];
            dst[x + 1] = pal[i >> 4];
        }
        dst += PXSTRIDE(stride);
    }
}

static void ipred_dip_c(pixel *dst, const ptrdiff_t stride,
                        const pixel *const topleft, const int w, const int h,
                        const int mode, const int max_w, const int max_h
                        HIGHBD_DECL_SUFFIX)
{
    assert(!(w & (w - 1)) && w >= 4 && w <= 64);
    assert(!(h & (h - 1)) && h >= 4 && h <= 64);
    assert((mode & 7) < 6);
    const uint16_t (*const weights)[11] = dav2d_dip_weights[mode & 7];
    const int transpose = !!(mode & 16);
    const int wl2 = ulog2(w) - 2;
    const int hl2 = ulog2(h) - 2;
    const int wrnd = w >> 3;
    const int hrnd = h >> 3;
    pixel in[11];
    int in_sum = in[0] = topleft[0];

    const pixel *tl = &topleft[1];
    pixel *in_tl = &in[1 + 5 * transpose];
    for (int i = 0; i < 5; i++) {
        int sum = 0;
        for (int x = 0; x < w; x += 4)
            sum += *tl++;
        in_sum += in_tl[i] = (sum + wrnd) >> wl2;
    }

    tl = &topleft[-1];
    in_tl = &in[6 - 5 * transpose];
    for (int i = 0; i < 5; i++) {
        int sum = 0;
        for (int y = 0; y < h; y += 4)
            sum += *tl--;
        in_sum += in_tl[i] = (sum + hrnd) >> hl2;
    }

    const int step_x = imax(w >> 3, 1);
    const int step_y = imax(h >> 3, 1);
    const int dw = (1 + 7 * transpose) << (w < 8);
    const int dh = (8 - 7 * transpose) << (h < 8);

    // Run DIP prediction at each coarse grid position
    for (int y = step_y - 1, iy = 0; y < h; y += step_y, iy += dh) {
        for (int x = step_x - 1, idx = iy; x < w; x += step_x, idx += dw) {
            int sum = 0;
            for (int i = 0; i < 11; i++)
                sum += weights[idx][i] * in[i];
            dst[y * PXSTRIDE(stride) + x] =
                iclip_pixel(((sum + 2048) >> 12) - in_sum);
        }
    }

    if (w > 8) {
        // Horizontal interpolation between coarse DIP samples
        const int step_z = 16 >> wl2;
        for (int y = step_y - 1; y < h; y += step_y) {
            int p0 = topleft[-(y + 1)];
            for (int x = step_x - 1; x < w; x += step_x) {
                pixel *p = &dst[y * PXSTRIDE(stride) + x];
                const int p1 = *p;
                for (int z = step_z; z < 8; z += step_z)
                    *--p = (p0 * z + p1 * (8 - z)) >> 3;
                p0 = p1;
            }
        }
    }

    if (h > 8) {
        // Vertical interpolation between coarse DIP samples.
        const int step_z = 16 >> hl2;
        for (int x = 0; x < w; x++) {
            int p0 = topleft[x + 1];
            for (int y = step_y - 1; y < h; y += step_y) {
                pixel *p = &dst[y * PXSTRIDE(stride) + x];
                const int p1 = *p;
                for (int z = step_z; z < 8; z += step_z) {
                    p -= PXSTRIDE(stride);
                    *p = (p0 * z + p1 * (8 - z)) >> 3;
                }
                p0 = p1;
            }
        }
    }
}

#if HAVE_ASM
#if ARCH_AARCH64 || ARCH_ARM
#include "src/arm/ipred.h"
#elif ARCH_RISCV
#include "src/riscv/ipred.h"
#elif ARCH_X86
#include "src/x86/ipred.h"
#elif ARCH_LOONGARCH64 && 0
#include "src/loongarch/ipred.h"
#endif
#endif

COLD void bitfn(dav2d_intra_pred_dsp_init)(Dav2dIntraPredDSPContext *const c) {
    c->intra_pred[DC_PRED      ] = ipred_dc_c;
    c->intra_pred[DC_128_PRED  ] = ipred_dc_128_c;
    c->intra_pred[TOP_DC_PRED  ] = ipred_dc_top_c;
    c->intra_pred[LEFT_DC_PRED ] = ipred_dc_left_c;
    c->intra_pred[HOR_PRED     ] = ipred_h_c;
    c->intra_pred[VERT_PRED    ] = ipred_v_c;
    c->intra_pred[PAETH_PRED   ] = ipred_paeth_c;
    c->intra_pred[SMOOTH_PRED  ] = ipred_smooth_c;
    c->intra_pred[SMOOTH_V_PRED] = ipred_smooth_v_c;
    c->intra_pred[SMOOTH_H_PRED] = ipred_smooth_h_c;
    c->intra_pred[Z1_PRED      ] = ipred_z1_c;
    c->intra_pred[Z2_PRED      ] = ipred_z2_c;
    c->intra_pred[Z3_PRED      ] = ipred_z3_c;
    c->intra_pred[DIP_PRED     ] = ipred_dip_c;

    c->cfl_pred[CFL_EXPLICIT][DAV2D_PIXEL_LAYOUT_I420 - 1] = cfl_explicit_420_c;
    c->cfl_pred[CFL_EXPLICIT][DAV2D_PIXEL_LAYOUT_I422 - 1] = cfl_explicit_422_c;
    c->cfl_pred[CFL_EXPLICIT][DAV2D_PIXEL_LAYOUT_I444 - 1] = cfl_explicit_444_c;
    c->cfl_pred[CFL_IMPLICIT][DAV2D_PIXEL_LAYOUT_I420 - 1] = cfl_implicit_420_c;
    c->cfl_pred[CFL_IMPLICIT][DAV2D_PIXEL_LAYOUT_I422 - 1] = cfl_implicit_422_c;
    c->cfl_pred[CFL_IMPLICIT][DAV2D_PIXEL_LAYOUT_I444 - 1] = cfl_implicit_444_c;

    c->cfl_mh_gen_y[DAV2D_PIXEL_LAYOUT_I420 - 1][0] = cfl_mh_gen_y_420_uniform_c;
    c->cfl_mh_gen_y[DAV2D_PIXEL_LAYOUT_I420 - 1][1] = cfl_mh_gen_y_420_vstrip_c;
    c->cfl_mh_gen_y[DAV2D_PIXEL_LAYOUT_I420 - 1][2] = cfl_mh_gen_y_420_gauss_c;
    c->cfl_mh_gen_y[DAV2D_PIXEL_LAYOUT_I422 - 1][0] = cfl_mh_gen_y_422_uniform_c;
    c->cfl_mh_gen_y[DAV2D_PIXEL_LAYOUT_I422 - 1][1] = cfl_mh_gen_y_422_vstrip_c;
    c->cfl_mh_gen_y[DAV2D_PIXEL_LAYOUT_I422 - 1][2] = cfl_mh_gen_y_422_center_c;
    c->cfl_mh_gen_y[DAV2D_PIXEL_LAYOUT_I444 - 1][0] = cfl_mh_gen_y_444_c;
    c->cfl_mh_gen_y[DAV2D_PIXEL_LAYOUT_I444 - 1][1] = cfl_mh_gen_y_444_c;
    c->cfl_mh_gen_y[DAV2D_PIXEL_LAYOUT_I444 - 1][2] = cfl_mh_gen_y_444_c;
    c->cfl_mh_gen_mat = cfl_mh_gen_mat_c; \
    c->cfl_mh_calc_alphas = cfl_mh_calc_alphas_c;
    c->cfl_mh_pred[CFL_DIR_CENTER] = cfl_mh_pred_c_c;
    c->cfl_mh_pred[CFL_DIR_TOP   ] = cfl_mh_pred_t_c;
    c->cfl_mh_pred[CFL_DIR_LEFT  ] = cfl_mh_pred_l_c;

    c->pal_pred = pal_pred_c;

#if HAVE_ASM
#if ARCH_AARCH64 || ARCH_ARM
    intra_pred_dsp_init_arm(c);
#elif ARCH_RISCV
    intra_pred_dsp_init_riscv(c);
#elif ARCH_X86
    intra_pred_dsp_init_x86(c);
#elif ARCH_LOONGARCH64 && 0
    intra_pred_dsp_init_loongarch(c);
#endif
#endif
}
