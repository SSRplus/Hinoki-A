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

#include "metal_impl.h"

#include <display/state.h>
#include <mem/state.h>
#include <renderer/display_layout.h>
#include <util/presentation.h>
#include <util/log.h>

#include <algorithm>
#include <cmath>

namespace renderer::metal {

// Draws a part of a texture over the whole render area (a strip of 4 vertices)
static const char *present_source = R"(
#include <metal_stdlib>
using namespace metal;

struct Out {
    float4 position [[position]];
    float2 uv;
};

struct Rect {
    float4 uv; // u0 v0 u1 v1
};

vertex Out present_vs(uint vid [[vertex_id]], constant Rect &rect [[buffer(0)]]) {
    const float2 corner = float2((vid & 1) ? 1.0 : 0.0, (vid & 2) ? 1.0 : 0.0);
    Out out;
    out.position = float4(corner.x * 2.0 - 1.0, 1.0 - corner.y * 2.0, 0.0, 1.0);
    out.uv = mix(rect.uv.xy, rect.uv.zw, corner);
    return out;
}

fragment float4 present_fs(Out in [[stage_in]], texture2d<float> picture [[texture(0)]], sampler filter [[sampler(0)]]) {
    return float4(picture.sample(filter, in.uv).rgb, 1.0);
}
)";

static id<MTLRenderPipelineState> make_present_pipeline(id<MTLDevice> device, id<MTLLibrary> library, MTLPixelFormat format) {
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.vertexFunction = [library newFunctionWithName:@"present_vs"];
    descriptor.fragmentFunction = [library newFunctionWithName:@"present_fs"];
    descriptor.colorAttachments[0].pixelFormat = format;
    NSError *error = nil;
    id<MTLRenderPipelineState> pipeline = [device newRenderPipelineStateWithDescriptor:descriptor error:&error];
    if (!pipeline)
        LOG_ERROR("Metal: could not make the presentation pipeline: {}", error ? error.localizedDescription.UTF8String : "unknown error");
    return pipeline;
}

bool Presenter::init(MetalStateImpl &impl) {
    NSError *error = nil;
    id<MTLLibrary> library = [impl.device newLibraryWithSource:[NSString stringWithUTF8String:present_source] options:nil error:&error];
    if (!library) {
        LOG_ERROR("Metal: could not compile the presentation shader: {}", error ? error.localizedDescription.UTF8String : "unknown error");
        return false;
    }
    pipeline = make_present_pipeline(impl.device, library, layer ? layer.pixelFormat : MTLPixelFormatBGRA8Unorm);
    pipeline_rgba = make_present_pipeline(impl.device, library, MTLPixelFormatRGBA8Unorm);

    MTLSamplerDescriptor *sampler = [MTLSamplerDescriptor new];
    sampler.minFilter = MTLSamplerMinMagFilterNearest;
    sampler.magFilter = MTLSamplerMinMagFilterNearest;
    sampler.sAddressMode = MTLSamplerAddressModeClampToEdge;
    sampler.tAddressMode = MTLSamplerAddressModeClampToEdge;
    nearest = [impl.device newSamplerStateWithDescriptor:sampler];
    sampler.minFilter = MTLSamplerMinMagFilterLinear;
    sampler.magFilter = MTLSamplerMinMagFilterLinear;
    linear = [impl.device newSamplerStateWithDescriptor:sampler];

    // at most this many frames are on their way to the screen (the game waits beyond that)
    frames_in_flight = dispatch_semaphore_create(3);
    return pipeline != nil;
}

void Presenter::cleanup() {
    drawable = nil;
    command_buffer = nil;
    memory_frame = nil;
    scaler = nil;
    scaler_input = nil;
    scaler_output = nil;
}

static void draw_picture(id<MTLRenderCommandEncoder> encoder, id<MTLRenderPipelineState> pipeline, id<MTLTexture> texture, id<MTLSamplerState> sampler,
    float u0, float v0, float u1, float v1) {
    [encoder setRenderPipelineState:pipeline];
    const float rect[4] = { u0, v0, u1, v1 };
    [encoder setVertexBytes:rect length:sizeof(rect) atIndex:0];
    [encoder setFragmentTexture:texture atIndex:0];
    [encoder setFragmentSamplerState:sampler atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
}

// MetalFX spatial upscaling of the picture to the size it's shown at. nil if it can't be used.
static id<MTLTexture> upscale(MetalStateImpl &impl, id<MTLCommandBuffer> command_buffer, id<MTLTexture> source,
    uint32_t offset_y, uint32_t width, uint32_t height, uint32_t out_w, uint32_t out_h) {
    Presenter &presenter = impl.presenter;
    if (presenter.metalfx_failed || out_w <= width || out_h <= height || out_w > 16384 || out_h > 16384)
        return nil;
    if (@available(iOS 16.0, macOS 13.0, *)) {
        if (![MTLFXSpatialScalerDescriptor supportsDevice:impl.device]) {
            presenter.metalfx_failed = true;
            LOG_INFO("Metal: MetalFX is not available on this GPU");
            return nil;
        }
        if (!presenter.scaler || presenter.scaler_in_w != width || presenter.scaler_in_h != height
            || presenter.scaler_out_w != out_w || presenter.scaler_out_h != out_h) {
            MTLFXSpatialScalerDescriptor *descriptor = [MTLFXSpatialScalerDescriptor new];
            descriptor.inputWidth = width;
            descriptor.inputHeight = height;
            descriptor.outputWidth = out_w;
            descriptor.outputHeight = out_h;
            descriptor.colorTextureFormat = MTLPixelFormatRGBA8Unorm;
            descriptor.outputTextureFormat = MTLPixelFormatRGBA8Unorm;
            descriptor.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;
            presenter.scaler = [descriptor newSpatialScalerWithDevice:impl.device];
            if (!presenter.scaler) {
                presenter.metalfx_failed = true;
                LOG_WARN("Metal: MetalFX refused a {}x{} to {}x{} scaler", width, height, out_w, out_h);
                return nil;
            }
            MTLTextureDescriptor *input = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:width height:height mipmapped:NO];
            input.usage = presenter.scaler.colorTextureUsage | MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
            input.storageMode = MTLStorageModePrivate;
            presenter.scaler_input = [impl.device newTextureWithDescriptor:input];
            MTLTextureDescriptor *output = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:out_w height:out_h mipmapped:NO];
            output.usage = presenter.scaler.outputTextureUsage | MTLTextureUsageShaderRead;
            output.storageMode = MTLStorageModePrivate;
            presenter.scaler_output = [impl.device newTextureWithDescriptor:output];
            presenter.scaler_in_w = width;
            presenter.scaler_in_h = height;
            presenter.scaler_out_w = out_w;
            presenter.scaler_out_h = out_h;
            if (!presenter.scaler_input || !presenter.scaler_output) {
                presenter.scaler = nil;
                presenter.metalfx_failed = true;
                return nil;
            }
            LOG_INFO("Metal: MetalFX upscaling {}x{} to {}x{}", width, height, out_w, out_h);
        }

        // the part of the surface to show, as a texture of its own (with the surface's swizzle applied)
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = presenter.scaler_input;
        pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> encoder = [command_buffer renderCommandEncoderWithDescriptor:pass];
        const float tw = static_cast<float>(source.width), th = static_cast<float>(source.height);
        draw_picture(encoder, presenter.pipeline_rgba, source, presenter.nearest, 0.0f, offset_y / th, width / tw, (offset_y + height) / th);
        [encoder endEncoding];

        presenter.scaler.colorTexture = presenter.scaler_input;
        presenter.scaler.outputTexture = presenter.scaler_output;
        presenter.scaler.inputContentWidth = width;
        presenter.scaler.inputContentHeight = height;
        [presenter.scaler encodeToCommandBuffer:command_buffer];
        return presenter.scaler_output;
    }
    return nil;
}

static void present_frame_impl(MetalState &state, DisplayState &display, MemState &mem) {
    MetalStateImpl &impl = *state.impl;
    Presenter &presenter = impl.presenter;
    if (!presenter.layer || !presenter.pipeline)
        return;

    DisplayFrameInfo frame;
    // when the game's frame was handed over (frame generation paces itself on these)
    std::chrono::steady_clock::time_point source_time{};
    {
        std::lock_guard<std::mutex> guard(display.display_info_mutex);
        frame = display.next_rendered_frame;
        if (state.should_display.exchange(false, std::memory_order_relaxed))
            source_time = display.frame_ready_at;
    }
    state.update_overlays();
    if (!frame.base)
        return;

    // the picture fills the drawable of the game's window
    const int drawable_w = state.frame ? state.frame->drawable_width() : 0;
    const int drawable_h = state.frame ? state.frame->drawable_height() : 0;
    if (drawable_w <= 0 || drawable_h <= 0)
        return;
    const CGSize size = presenter.layer.drawableSize;
    if (static_cast<int>(size.width) != drawable_w || static_cast<int>(size.height) != drawable_h)
        presenter.layer.drawableSize = CGSizeMake(drawable_w, drawable_h);

    // where the picture goes (and where touches land), as the Vulkan renderer places it
    const float fb_w = static_cast<float>(drawable_w);
    const float fb_h = static_cast<float>(drawable_h);
    display.viewport_drawable_w = drawable_w;
    display.viewport_drawable_h = drawable_h;
    {
        const float window_aspect = fb_w / fb_h;
        constexpr float vita_aspect = static_cast<float>(DEFAULT_RES_WIDTH) / DEFAULT_RES_HEIGHT;
        const bool pixel_perfect = state.fullscreen_hd_res_pixel_perfect && state.fullscreen
            && !(drawable_w % DEFAULT_RES_WIDTH) && !(drawable_h % (DEFAULT_RES_HEIGHT - 4));
        state.widescreen_x_scale = (state.widescreen_hack && window_aspect > vita_aspect) ? vita_aspect / window_aspect : 1.0f;
        if ((state.stretch_the_display_area || state.widescreen_hack) && !pixel_perfect && can_stretch(fb_w, fb_h)) {
            display.viewport_x = 0.0f;
            display.viewport_y = 0.0f;
            display.viewport_w = fb_w;
            display.viewport_h = fb_h;
        } else if (window_aspect > vita_aspect && !pixel_perfect) {
            display.viewport_w = fb_h * vita_aspect;
            display.viewport_h = fb_h;
            display.viewport_x = (fb_w - display.viewport_w) / 2.0f;
            display.viewport_y = 0.0f;
        } else {
            display.viewport_w = fb_w;
            display.viewport_h = fb_w / vita_aspect;
            display.viewport_x = 0.0f;
            display.viewport_y = tall_window_y(fb_h, display.viewport_h);
        }
    }

    // not too far ahead of the screen
    if (dispatch_semaphore_wait(presenter.frames_in_flight, dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC)) != 0) {
        LOG_WARN_ONCE("Metal: the screen did not take a frame for 250 ms, skipping one");
        return;
    }

    id<MTLCommandBuffer> command_buffer = [impl.queue commandBuffer];
    command_buffer.label = @"Present";

    // the picture: a surface the GPU drew, or the frame in guest memory
    uint32_t width = static_cast<uint32_t>(frame.image_size.x * state.res_multiplier);
    uint32_t height = static_cast<uint32_t>(frame.image_size.y * state.res_multiplier);
    uint32_t offset_y = 0;
    id<MTLTexture> source = impl.surfaces.retrieve_for_presentation(frame.base.address(), frame.pitch, width, height, offset_y);
    if (!source) {
        width = static_cast<uint32_t>(frame.image_size.x);
        height = static_cast<uint32_t>(frame.image_size.y);
        offset_y = 0;
        const void *pixels = frame.base.get(mem);
        if (!pixels || width == 0 || height == 0) {
            dispatch_semaphore_signal(presenter.frames_in_flight);
            return;
        }
        // a new texture each time: the previous frame may still be read by the GPU
        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:width height:height mipmapped:NO];
        descriptor.usage = MTLTextureUsageShaderRead;
        descriptor.storageMode = MTLStorageModeShared;
        presenter.memory_frame = [impl.device newTextureWithDescriptor:descriptor];
        if (!presenter.memory_frame) {
            [command_buffer commit];
            dispatch_semaphore_signal(presenter.frames_in_flight);
            return;
        }
        [presenter.memory_frame replaceRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0 withBytes:pixels bytesPerRow:frame.pitch * 4];
        source = presenter.memory_frame;
    }

    const uint32_t out_w = static_cast<uint32_t>(std::lround(display.viewport_w));
    const uint32_t out_h = static_cast<uint32_t>(std::lround(display.viewport_h));
    const bool smooth = presenter.filter != "Nearest";
    const bool metalfx = presenter.filter == "MetalFX";

    // Frame generation: in-between frames made from the last two, shown before this one
    std::array<id<MTLTexture>, 2> between{};
    unsigned slots = 0;
    double spacing = 0.0;
    const bool generation_on = vulkan::frame_generation_enabled().load(std::memory_order_relaxed);
    const bool allowed = source_time != std::chrono::steady_clock::time_point{} && source_time > presenter.last_source_time;
    if (generation_on && allowed && !presentation::low_latency().load(std::memory_order_relaxed)) {
        if (!presenter.frame_gen)
            presenter.frame_gen = std::make_unique<MetalFrameGenerator>(impl);
        if (presenter.frame_gen->ready()) {
            const unsigned refresh_hz = std::clamp(presentation::refresh_hz().load(std::memory_order_relaxed), 60u, 120u);
            presenter.last_source_time = source_time;
            slots = presenter.frame_gen->new_frame(source_time, refresh_hz);
            between = presenter.frame_gen->record(command_buffer, source, offset_y, width, height, slots);
            spacing = presenter.frame_gen->presentation_interval_s(slots + 1, refresh_hz);
        }
    } else if (presenter.frame_gen && (!generation_on || allowed)) {
        presenter.frame_gen->reset();
    }

    // Draws one picture (a part of `texture`) into a drawable of its own and hands it to the screen,
    // at least `after` seconds after the one before
    bool presented_any = false;
    const auto show = [&](id<MTLTexture> texture, uint32_t part_y, uint32_t part_w, uint32_t part_h, double after) {
        id<MTLTexture> picture = texture;
        float u0 = 0.0f, v0 = static_cast<float>(part_y) / texture.height;
        float u1 = static_cast<float>(part_w) / texture.width, v1 = static_cast<float>(part_y + part_h) / texture.height;
        if (metalfx) {
            if (id<MTLTexture> upscaled = upscale(impl, command_buffer, texture, part_y, part_w, part_h, out_w, out_h)) {
                picture = upscaled;
                u0 = 0.0f;
                v0 = 0.0f;
                u1 = 1.0f;
                v1 = 1.0f;
            }
        }

        id<CAMetalDrawable> drawable = [presenter.layer nextDrawable];
        if (!drawable)
            return;

        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = drawable.texture;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> encoder = [command_buffer renderCommandEncoderWithDescriptor:pass];
        [encoder setViewport:MTLViewport{ display.viewport_x, display.viewport_y, display.viewport_w, display.viewport_h, 0, 1 }];
        draw_picture(encoder, presenter.pipeline, picture, smooth ? presenter.linear : presenter.nearest, u0, v0, u1, v1);
        [encoder endEncoding];

        if (after > 0.0)
            [command_buffer presentDrawable:drawable afterMinimumDuration:after];
        else
            [command_buffer presentDrawable:drawable];
        presentation::counters().shown.fetch_add(1, std::memory_order_relaxed);
        presented_any = true;
    };

    for (unsigned i = 0; i < slots; i++) {
        // a slot whose frame couldn't be made shows the game's frame: the screen keeps its rhythm
        if (between[i])
            show(between[i], 0, presenter.frame_gen->width(), presenter.frame_gen->height(), presented_any ? spacing : 0.0);
        else
            show(source, offset_y, width, height, presented_any ? spacing : 0.0);
        vulkan::frame_generation_count().fetch_add(1, std::memory_order_relaxed);
    }
    show(source, offset_y, width, height, slots ? spacing : 0.0);

    dispatch_semaphore_t semaphore = presenter.frames_in_flight;
    [command_buffer addCompletedHandler:^(id<MTLCommandBuffer>) {
        dispatch_semaphore_signal(semaphore);
    }];
    impl.transient.attach(command_buffer);
    [command_buffer commit];
}

static std::vector<uint32_t> dump_picture_impl(MetalState &state, DisplayState &display, uint32_t &width, uint32_t &height) {
    MetalStateImpl &impl = *state.impl;
    DisplayFrameInfo frame;
    {
        std::lock_guard<std::mutex> guard(display.display_info_mutex);
        frame = display.next_rendered_frame;
    }
    width = static_cast<uint32_t>(frame.image_size.x * state.res_multiplier);
    height = static_cast<uint32_t>(frame.image_size.y * state.res_multiplier);
    uint32_t offset_y = 0;
    id<MTLTexture> source = impl.surfaces.retrieve_for_presentation(frame.base.address(), frame.pitch, width, height, offset_y);
    if (!source || !impl.presenter.pipeline_rgba || width == 0 || height == 0)
        return {};

    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:width height:height mipmapped:NO];
    descriptor.usage = MTLTextureUsageRenderTarget;
    descriptor.storageMode = MTLStorageModeShared;
    id<MTLTexture> target = [impl.device newTextureWithDescriptor:descriptor];
    if (!target)
        return {};

    id<MTLCommandBuffer> command_buffer = [impl.queue commandBuffer];
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target;
    pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> encoder = [command_buffer renderCommandEncoderWithDescriptor:pass];
    const float tw = static_cast<float>(source.width), th = static_cast<float>(source.height);
    draw_picture(encoder, impl.presenter.pipeline_rgba, source, impl.presenter.nearest, 0.0f, offset_y / th, width / tw, (offset_y + height) / th);
    [encoder endEncoding];
    [command_buffer commit];
    [command_buffer waitUntilCompleted];

    std::vector<uint32_t> pixels(static_cast<size_t>(width) * height);
    [target getBytes:pixels.data() bytesPerRow:width * 4 fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
    return pixels;
}

void present_frame(MetalState &state, DisplayState &display, MemState &mem) {
    // the render thread has no autorelease pool of its own: one per call, or Metal's objects pile up
    @autoreleasepool {
        present_frame_impl(state, display, mem);
    }
}

std::vector<uint32_t> dump_picture(MetalState &state, DisplayState &display, uint32_t &width, uint32_t &height) {
    // the render thread has no autorelease pool of its own: one per call, or Metal's objects pile up
    @autoreleasepool {
        return dump_picture_impl(state, display, width, height);
    }
}

} // namespace renderer::metal
