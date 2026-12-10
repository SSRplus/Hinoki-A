// Vita3K emulator project
// Copyright (C) 2026 Vita3K team
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License along
// with this program; if not, write to the Free Software Foundation, Inc.,
// 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
// Shader code heavily referenced from https://github.com/RPCS3/rpcs3/tree/master/rpcs3/Emu/RSX/Overlays

#include "metal_impl.h"

#include <display/state.h>
#include <overlay/display_manager.h>
#include <overlay/font.h>
#include <util/log.h>

#include <algorithm>
#include <cmath>
#include <cstring>

namespace renderer::metal {
namespace {

constexpr float virtual_width = 960.f;
constexpr float virtual_height = 544.f;

struct OverlayParams {
    float viewport[4];
    float color[4];
    float clip_rect[4];
    float sdf_params[4]{};
    float sdf_origin[4]{};
    float sdf_border_color[4]{};
    uint32_t flags = 0;
    uint32_t no_snap;
    float timestamp;
    float blur;
};
static_assert(sizeof(OverlayParams) == 112);

constexpr auto overlay_source = R"(
#include <metal_stdlib>
using namespace metal;
constexpr sampler linear(filter::linear, address::clamp_to_edge);

struct Params {
    float4 viewport, color, clip_rect, sdf_params, sdf_origin, sdf_border_color;
    uint flags, no_snap;
    float timestamp, blur;
};

struct Varyings {
    float4 position [[position]];
    float2 uv;
};

vertex Varyings overlay_vs(uint index [[vertex_id]], const device float4 *vertices [[buffer(0)]],
    constant Params &p [[buffer(1)]]) {
    const float4 v = vertices[index];
    float2 xy = v.xy / float2(960, 544);
    if (!p.no_snap)
        xy = floor(xy * p.viewport.xy + 0.5) / p.viewport.xy;
    return Varyings{ float4(2.0 * xy.x - 1.0, 1.0 - 2.0 * xy.y, 0.5, 1.0), v.zw };
}

#define SAMPLER_MODE_FONT3D    2u
#define SAMPLER_MODE_TEXTURE2D 3u

#define SDF_DISABLED  0u
#define SDF_ELLIPSE   1u
#define SDF_BOX       2u
#define SDF_ROUND_BOX 3u

float4 SDF_blend(float sd, float border_width, float4 inner_color, float4 border_color, float4 outer_color) {
    const float fw = 1.0;
    float a = 1.0 - smoothstep(-border_width - fw, -border_width + fw, sd);
    float b = 1.0 - smoothstep(-fw, fw, sd);
    float4 c = mix(outer_color, border_color, b);
    c = mix(c, inner_color, a);
    return c;
}

float SDF_fn(uint sdf, float2 position, constant Params &p) {
    float2 point = floor(position) - p.sdf_origin.xy;
    float2 hs = p.sdf_params.xy;
    float r = p.sdf_params.z;
    float2 v;

    if (sdf == SDF_ELLIPSE) {
        float d = length(point / max(hs, float2(0.001))) - 1.0;
        return d * length(hs);
    } else if (sdf == SDF_BOX) {
        v = abs(point) - hs;
        return length(max(v, float2(0.0))) + min(max(v.x, v.y), 0.0);
    } else if (sdf == SDF_ROUND_BOX) {
        v = abs(point) - (hs - r);
        return length(max(v, float2(0.0))) + min(max(v.x, v.y), 0.0) - r;
    }

    return -1.0;
}

float4 blur_sample(texture2d<float> tex, float2 coord, float2 tex_offset) {
    float2 coords[9];
    coords[0] = coord - tex_offset;
    coords[1] = coord + float2(0.0, -tex_offset.y);
    coords[2] = coord + float2(tex_offset.x, -tex_offset.y);
    coords[3] = coord + float2(-tex_offset.x, 0.0);
    coords[4] = coord;
    coords[5] = coord + float2(tex_offset.x, 0.0);
    coords[6] = coord + float2(-tex_offset.x, tex_offset.y);
    coords[7] = coord + float2(0.0, tex_offset.y);
    coords[8] = coord + tex_offset;

    const float weights[9] = {
        1.0, 2.0, 1.0,
        2.0, 4.0, 2.0,
        1.0, 2.0, 1.0
    };

    float4 blurred = float4(0.0);
    for (int n = 0; n < 9; ++n) {
        blurred += tex.sample(linear, coords[n]) * weights[n];
    }

    return blurred / 16.0;
}

float4 sample_image(texture2d<float> tex, float2 coord, float blur_str) {
    float4 original = tex.sample(linear, coord);
    if (blur_str == 0.0) return original;

    float2 constraints = 1.0 / float2(640.0, 360.0);
    float2 res_offset = 1.0 / float2(tex.get_width(), tex.get_height());
    float2 tex_offset = max(res_offset, constraints);

    float4 blur0 = blur_sample(tex, coord + float2(-res_offset.x, 0.0), tex_offset);
    float4 blur1 = blur_sample(tex, coord + float2(res_offset.x, 0.0), tex_offset);
    float4 blur2 = blur_sample(tex, coord + float2(0.0, res_offset.y), tex_offset);

    float4 blurred = (blur0 + blur1 + blur2) / 3.0;
    return mix(original, blurred, blur_str);
}

fragment float4 overlay_fs(Varyings in [[stage_in]], constant Params &p [[buffer(0)]],
    texture2d<float> image [[texture(0)]], texture2d_array<float> font [[texture(1)]]) {
    const float2 tc0 = in.uv;
    const float4 clip_rect = p.clip_rect;
    bool clip_fragments = (p.flags & 1u) != 0u;
    bool use_pulse_glow = (p.flags & 2u) != 0u;
    uint sampler_mode = (p.flags >> 2u) & 3u;
    uint sdf = (p.flags >> 4u) & 3u;
    bool use_gloss = (p.flags & 64u) != 0u;
    bool use_btn_gloss = (p.flags & 128u) != 0u;

    if (clip_fragments) {
        if (in.position.x < clip_rect.x || in.position.x > clip_rect.z ||
            in.position.y < clip_rect.y || in.position.y > clip_rect.w) {
            discard_fragment();
        }
    }

    float4 diff_color = p.color;
    if (use_pulse_glow) {
        diff_color.a *= (sin(p.timestamp) + 1.0) * 0.5;
    }

    if (use_gloss) {
        float gloss_h = p.sdf_params.x;
        float feather = p.sdf_params.y;
        float opacity = p.sdf_params.z;
        float u = tc0.x;
        float v = tc0.y;

        float g = v < gloss_h ? pow((gloss_h - v) / gloss_h, 1.8) : 0.0;

        float s = smoothstep(0.0, feather, u) * (1.0 - smoothstep(1.0 - feather, 1.0, u));

        diff_color = float4(1.0, 1.0, 1.0, g * s * opacity);
    }

    if (use_btn_gloss) {
        float u = tc0.x;
        float v = tc0.y;

        float glossH, opacity, bottomOpacity, curveLift, aspect, rFrac;
        bool combined = (sdf != SDF_DISABLED);

        if (combined) {
            glossH = p.sdf_origin.z;
            float packedVal = p.sdf_origin.w;
            opacity = floor(packedVal) / 100.0;
            bottomOpacity = fract(packedVal);
            aspect = p.sdf_params.x / max(p.sdf_params.y, 0.001);
            rFrac = p.sdf_params.z / max(p.sdf_params.y, 0.001);
            curveLift = glossH * 0.3;
        } else {
            glossH = p.sdf_params.x;
            curveLift = p.sdf_params.y;
            opacity = p.sdf_params.z;
            rFrac = p.sdf_params.w;
            aspect = p.sdf_origin.x;
            bottomOpacity = p.sdf_origin.y;
        }

        float u_edge = min(u, 1.0 - u);
        float edge_frac = max(rFrac / (2.0 * max(aspect, 0.001)), 0.08);
        float edge_t = smoothstep(0.0, edge_frac, u_edge);
        float boundary = glossH - (1.0 - edge_t) * curveLift;

        float g = 0.0;
        if (v < boundary) {
            float t = v / boundary;
            g = 1.0 - 0.6 * t - 0.4 * t * t;
        }

        float bzone = 0.15;
        float bt = max(0.0, (v - (1.0 - bzone)) / bzone);
        float bottom_g = bt * bt * bottomOpacity;

        float total = max(g * opacity, bottom_g);

        if (combined) {
            diff_color = float4(diff_color.rgb + float3(total), diff_color.a + total);
        } else {
            float2 p = float2((u - 0.5) * 2.0 * aspect, (v - 0.5) * 2.0);
            float2 hs = float2(aspect, 1.0);
            float2 q = abs(p) - (hs - rFrac);
            float d = length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - rFrac;
            float mask = 1.0 - smoothstep(-1.5, 1.5, d);
            diff_color = float4(1.0, 1.0, 1.0, total * mask);
        }
    }

    if (sdf != SDF_DISABLED) {
        float border_w = p.sdf_params.w;
        float d = SDF_fn(sdf, in.position.xy, p);
        // Outer color uses border_color RGB with alpha 0
        diff_color = SDF_blend(d, border_w, diff_color, p.sdf_border_color, float4(p.sdf_border_color.rgb, 0.0));
    }

    if (sampler_mode == SAMPLER_MODE_FONT3D)
        return font.sample(linear, float2(tc0.x, fract(tc0.y)), uint(tc0.y)).rrrr * diff_color;
    if (sampler_mode == SAMPLER_MODE_TEXTURE2D)
        return sample_image(image, tc0, p.blur) * diff_color;
    return diff_color;
}
)";

id<MTLTexture> empty_texture(id<MTLDevice> device, MTLTextureType type) {
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:1 height:1 mipmapped:NO];
    descriptor.textureType = type;
    descriptor.storageMode = MTLStorageModeShared;
    descriptor.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor];
    const uint32_t white = UINT32_MAX;
    if (type == MTLTextureType2DArray)
        [texture replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 slice:0 withBytes:&white bytesPerRow:4 bytesPerImage:4];
    else
        [texture replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:&white bytesPerRow:4];
    return texture;
}

id<MTLTexture> image_texture(MetalStateImpl &impl, const overlay::image_info_base *info) {
    if (!info || !info->get_data() || info->w == 0 || info->h == 0 || (info->channels != 1 && info->channels != 4))
        return nil;
    auto &cached = impl.presenter.overlay_images[info];
    cached.frame = impl.frame;
    if (cached.texture && !info->dirty && cached.pixels == info->get_data()
        && cached.texture.width == info->w && cached.texture.height == info->h)
        return cached.texture;

    const MTLPixelFormat format = info->channels == 4 ? MTLPixelFormatRGBA8Unorm : MTLPixelFormatR8Unorm;
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
        width:info->w height:info->h mipmapped:NO];
    descriptor.usage = MTLTextureUsageShaderRead;
    descriptor.storageMode = MTLStorageModeShared;
    id<MTLTexture> texture = [impl.device newTextureWithDescriptor:descriptor];
    if (!texture)
        return nil;
    [texture replaceRegion:MTLRegionMake2D(0, 0, info->w, info->h) mipmapLevel:0
        withBytes:info->get_data() bytesPerRow:static_cast<NSUInteger>(info->w) * info->channels];
    cached.texture = texture;
    cached.pixels = info->get_data();
    info->dirty = false;
    return texture;
}

id<MTLTexture> font_texture(MetalStateImpl &impl, const overlay::font *font) {
    const auto dimensions = font->get_glyph_data_dimensions();
    if (!dimensions.depth)
        return nil;
    auto &cached = impl.presenter.overlay_fonts[font];
    if (cached && cached.arrayLength == dimensions.depth)
        return cached;
    const auto &glyphs = font->get_glyph_data();
    const size_t page_size = static_cast<size_t>(dimensions.width) * dimensions.height;
    if (glyphs.size() < page_size * dimensions.depth)
        return nil;

    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm
        width:dimensions.width height:dimensions.height mipmapped:NO];
    descriptor.textureType = MTLTextureType2DArray;
    descriptor.arrayLength = dimensions.depth;
    descriptor.usage = MTLTextureUsageShaderRead;
    descriptor.storageMode = MTLStorageModeShared;
    id<MTLTexture> texture = [impl.device newTextureWithDescriptor:descriptor];
    if (!texture)
        return nil;
    for (uint32_t layer = 0; layer < dimensions.depth; ++layer) {
        [texture replaceRegion:MTLRegionMake2D(0, 0, dimensions.width, dimensions.height) mipmapLevel:0 slice:layer
            withBytes:glyphs.data() + layer * page_size bytesPerRow:dimensions.width bytesPerImage:page_size];
    }
    cached = texture;
    return cached;
}

void fill_effect(OverlayParams &params, const overlay::compiled_resource::command_config &config, const overlay::areaf &viewport) {
    using Effect = overlay::compiled_resource::effect_type;
    switch (config.active_effect) {
    case Effect::sdf: {
        auto sdf = config.effect.sdf;
        sdf.transform(viewport, { virtual_width, virtual_height });
        params.flags |= static_cast<uint32_t>(sdf.func) << 4;
        params.sdf_params[0] = sdf.hx;
        params.sdf_params[1] = sdf.hy;
        params.sdf_params[2] = sdf.br;
        params.sdf_params[3] = sdf.bw;
        params.sdf_origin[0] = sdf.cx;
        params.sdf_origin[1] = sdf.cy;
        if (sdf.btn_gloss_height > 0.f) {
            params.flags |= 128;
            params.sdf_origin[2] = sdf.btn_gloss_height;
            params.sdf_origin[3] = std::round(sdf.btn_gloss_opacity * 100.f) + sdf.btn_gloss_bottom_opacity;
        }
        params.sdf_border_color[0] = sdf.border_color.r;
        params.sdf_border_color[1] = sdf.border_color.g;
        params.sdf_border_color[2] = sdf.border_color.b;
        params.sdf_border_color[3] = sdf.border_color.a;
        break;
    }
    case Effect::gloss:
        params.flags |= 64;
        params.sdf_params[0] = config.effect.gloss.height;
        params.sdf_params[1] = config.effect.gloss.feather;
        params.sdf_params[2] = config.effect.gloss.opacity;
        break;
    case Effect::btn_gloss: {
        const auto &gloss = config.effect.btn_gloss;
        params.flags |= 128;
        params.sdf_params[0] = gloss.height;
        params.sdf_params[1] = gloss.curve_lift;
        params.sdf_params[2] = gloss.opacity;
        params.sdf_params[3] = gloss.border_radius_frac;
        params.sdf_origin[0] = gloss.aspect;
        params.sdf_origin[1] = gloss.bottom_opacity;
        break;
    }
    case Effect::none:
        break;
    }
}

void draw_overlay_command(MetalStateImpl &impl, id<MTLRenderCommandEncoder> encoder,
    const overlay::compiled_resource::command &command, const DisplayState &display) {
    using Primitive = overlay::primitive_type;
    const auto &config = command.config;
    const size_t count = command.verts.size();
    if (count < 2)
        return;

    Presenter &presenter = impl.presenter;
    id<MTLTexture> image = nil, font = nil;
    if (config.font_ref)
        font = font_texture(impl, config.font_ref);
    else if (config.texture_ref == overlay::raw_image)
        image = image_texture(impl, static_cast<const overlay::image_info_base *>(config.external_data_ref));
    else if (config.texture_ref > 0 && config.texture_ref < overlay::raw_image) {
        if (!presenter.overlay_resources_loaded) {
            presenter.overlay_resources.load_files();
            presenter.overlay_resources_loaded = true;
        }
        const size_t index = config.texture_ref - 1;
        const auto &icons = presenter.overlay_resources.texture_raw_data;
        if (index < icons.size())
            image = image_texture(impl, icons[index].get());
    }
    if ((config.font_ref && !font) || (config.texture_ref == overlay::raw_image && !image))
        return;

    const auto &clip = config.clip_rect;
    const float ratio_x = display.viewport_w / virtual_width;
    const float ratio_y = display.viewport_h / virtual_height;
    OverlayParams params{
        .viewport = { display.viewport_w, display.viewport_h, display.viewport_x, display.viewport_y },
        .color = { config.color.r, config.color.g, config.color.b, config.color.a },
        .clip_rect = { display.viewport_x + std::min(clip.x1, clip.x2) * ratio_x,
            display.viewport_y + std::min(clip.y1, clip.y2) * ratio_y,
            display.viewport_x + std::max(clip.x1, clip.x2) * ratio_x,
            display.viewport_y + std::max(clip.y1, clip.y2) * ratio_y },
        .flags = (config.clip_region ? 1u : 0u) | (config.pulse_glow ? 2u : 0u) | (font ? 8u : image ? 12u : 0u),
        .no_snap = config.disable_vertex_snap,
        .timestamp = config.get_sinus_value(),
        .blur = static_cast<float>(config.blur_strength),
    };
    fill_effect(params, config, { display.viewport_x, display.viewport_y,
        display.viewport_x + display.viewport_w, display.viewport_y + display.viewport_h });

    static_assert(sizeof(overlay::vertex) == 16);
    const auto primitive = config.primitives;
    const bool fan = primitive == Primitive::triangle_fan && count >= 3;
    const bool quads = primitive == Primitive::quad_list;
    const size_t output_count = fan ? (count - 2) * 3 : quads ? count / 4 * 6 : count;
    if (output_count == 0 || output_count > UINT32_MAX / sizeof(overlay::vertex))
        return;
    const size_t bytes = output_count * sizeof(overlay::vertex);
    auto &upload = presenter.overlay_vertices[presenter.next_upload];
    if (!upload.buffer || bytes > upload.buffer.length - upload.used) {
        const auto size = std::max(bytes, std::max<size_t>(upload.buffer.length * 2, 64 * 1024));
        id<MTLBuffer> buffer = [impl.device newBufferWithLength:size
            options:MTLResourceStorageModeShared | MTLResourceCPUCacheModeWriteCombined];
        if (!buffer)
            return;
        upload.buffer = buffer;
        upload.used = 0;
    }
    const NSUInteger offset = upload.used;
    upload.used += bytes;

    auto *vertices = reinterpret_cast<overlay::vertex *>(static_cast<uint8_t *>(upload.buffer.contents) + offset);
    MTLPrimitiveType mode = MTLPrimitiveTypeTriangle;
    if (fan) {
        for (size_t i = 1, out = 0; i + 1 < count; ++i) {
            vertices[out++] = command.verts[0];
            vertices[out++] = command.verts[i];
            vertices[out++] = command.verts[i + 1];
        }
    } else if (quads) {
        constexpr size_t indices[] = { 0, 1, 2, 2, 1, 3 };
        for (size_t i = 0, out = 0; i + 3 < count; i += 4)
            for (const size_t index : indices)
                vertices[out++] = command.verts[i + index];
    } else {
        std::memcpy(vertices, command.verts.data(), bytes);
        if (primitive == Primitive::line_list)
            mode = MTLPrimitiveTypeLine;
        else if (primitive == Primitive::line_strip)
            mode = MTLPrimitiveTypeLineStrip;
        else
            mode = MTLPrimitiveTypeTriangleStrip;
    }

    [encoder setVertexBuffer:upload.buffer offset:offset atIndex:0];
    [encoder setVertexBytes:&params length:sizeof(params) atIndex:1];
    [encoder setFragmentBytes:&params length:sizeof(params) atIndex:0];
    [encoder setFragmentTexture:(image ? image : presenter.overlay_empty_image) atIndex:0];
    [encoder setFragmentTexture:(font ? font : presenter.overlay_empty_font) atIndex:1];
    [encoder drawPrimitives:mode vertexStart:0 vertexCount:output_count];
}

} // namespace

bool init_overlay_pipeline(MetalStateImpl &impl, MTLPixelFormat format) {
    NSError *error = nil;
    id<MTLLibrary> library = [impl.device newLibraryWithSource:[NSString stringWithUTF8String:overlay_source] options:nil error:&error];
    if (!library) {
        LOG_ERROR("Metal: overlay shaders could not compile: {}", error ? error.localizedDescription.UTF8String : "unknown error");
        return false;
    }

    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.label = @"Vita overlays";
    descriptor.vertexFunction = [library newFunctionWithName:@"overlay_vs"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"overlay_fs"];
    auto attachment = descriptor.colorAttachments[0];
    attachment.pixelFormat = format;
    attachment.blendingEnabled = YES;
    attachment.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
    attachment.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    attachment.sourceAlphaBlendFactor = MTLBlendFactorZero;
    attachment.destinationAlphaBlendFactor = MTLBlendFactorOne;
    auto &presenter = impl.presenter;
    presenter.overlay_pipeline = [impl.device newRenderPipelineStateWithDescriptor:descriptor error:&error];
    if (!presenter.overlay_pipeline) {
        LOG_ERROR("Metal: overlay pipeline could not be created: {}", error ? error.localizedDescription.UTF8String : "unknown error");
        return false;
    }
    presenter.overlay_empty_image = empty_texture(impl.device, MTLTextureType2D);
    presenter.overlay_empty_font = empty_texture(impl.device, MTLTextureType2DArray);
    return presenter.overlay_empty_image && presenter.overlay_empty_font;
}

void draw_overlays(MetalStateImpl &impl, id<MTLRenderCommandEncoder> encoder,
    overlay::display_manager &manager, const DisplayState &display) {
    [encoder setRenderPipelineState:impl.presenter.overlay_pipeline];
    [encoder setCullMode:MTLCullModeNone];
    const auto timestamp = std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
    std::vector<std::shared_ptr<overlay::overlay>> views;
    {
        const std::shared_lock lock(manager);
        views = manager.get_views();
    }
    for (const auto &view : views) {
        if (!view || !view->visible.load(std::memory_order_relaxed))
            continue;
        view->set_render_viewport(static_cast<uint16_t>(std::min(display.viewport_w, 65535.f)),
            static_cast<uint16_t>(std::min(display.viewport_h, 65535.f)));
        const auto compiled = view->get_compiled();
        for (const auto &command : compiled.draw_commands)
            draw_overlay_command(impl, encoder, command, display);
        view->update(timestamp);
    }
    std::erase_if(impl.presenter.overlay_images, [&](const auto &item) { return item.second.frame != impl.frame; });
    std::vector<uint32_t> dirty;
    {
        const std::shared_lock lock(manager);
        for (const auto &view : manager.get_dirty())
            dirty.push_back(view->uid);
    }
    if (!dirty.empty())
        manager.dispose(dirty);
}

} // namespace renderer::metal
