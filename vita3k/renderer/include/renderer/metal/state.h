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

#pragma once

// The native Metal renderer (Apple only), next to the Vulkan one (which reaches Metal through
// MoltenVK). It takes the same SPIR-V the Vulkan renderer makes from the game's shaders, has
// SPIRV-Cross turn it into Metal shading language, and draws with Metal directly.
//
// This header is read by the emulator's plain C++ files: no Metal type appears here. The Metal
// objects live in the Impl structures, defined in src/metal/metal_impl.h (Objective-C++ only).

#include <renderer/state.h>
#include <renderer/texture_cache.h>
#include <renderer/types.h>

#include <memory>

struct Config;
struct MemState;

namespace renderer::metal {

struct MetalStateImpl;
struct MetalContextImpl;
struct MetalRenderTargetImpl;
struct MetalTextureCacheImpl;

struct MetalState;

class MetalTextureCache : public TextureCache {
public:
    MetalState &state;
    MetalTextureCacheImpl *impl = nullptr;

    explicit MetalTextureCache(MetalState &state);
    ~MetalTextureCache() override;

    bool init(bool hashless_texture_cache, const fs::path &texture_folder, std::string_view game_id);
    void cleanup();

    uint64_t texture_memory(size_t index) const override;
    void release_texture(size_t index) override;
    void select(size_t index, const SceGxmTexture &texture) override;
    void configure_texture(const SceGxmTexture &texture) override;
    void upload_texture_impl(SceGxmTextureBaseFormat base_format, uint32_t width, uint32_t height, uint32_t mip_index, const void *pixels, int face, uint32_t pixels_per_stride) override;
    void upload_done() override;
    void configure_sampler(size_t index, const SceGxmTexture &texture, bool no_linear, bool has_mipmaps) override;
    void import_configure_impl(SceGxmTextureBaseFormat base_format, uint32_t width, uint32_t height, bool is_srgb, uint16_t nb_components, uint16_t mipcount, bool swap_rb) override;
};

struct MetalState : public renderer::State {
    MemState *mem = nullptr;
    MetalStateImpl *impl = nullptr;
    MetalTextureCache texture_cache;

    MetalState();
    ~MetalState() override;

    bool init() override;
    bool create(const Config &config);
    void late_init(const Config &cfg, const std::string_view game_id, MemState &mem) override;
    void set_async_compilation(bool enable) override;
    void cleanup() override;

    TextureCache *get_texture_cache() override {
        return &texture_cache;
    }

    void render_frame(DisplayState &display, const GxmState &gxm, MemState &mem) override;
    void swap_window() override;
    std::vector<uint32_t> dump_frame(DisplayState &display, uint32_t &width, uint32_t &height) override;

    uint32_t get_features_mask() override;
    int get_supported_filters() override;
    void set_screen_filter(const std::string_view &filter) override;
    // on the render thread (the SetScreenFilter command)
    void apply_screen_filter(const std::string_view &filter);
    int get_max_anisotropic_filtering() override;
    void set_anisotropic_filtering(int anisotropic_filtering) override;
    int get_max_2d_texture_width() override;

    std::string_view get_gpu_name() override;

    void precompile_shader(const ShadersHash &hash) override;
    void preclose_action() override;
    void save_caches() override;
};

struct MetalContext : public renderer::Context {
    MetalState &state;
    MemState &mem;
    MetalContextImpl *impl = nullptr;

    MetalContext(MetalState &state, MemState &mem);
    ~MetalContext() override;
};

struct MetalRenderTarget : public renderer::RenderTarget {
    uint16_t width = 0;
    uint16_t height = 0;
    MetalRenderTargetImpl *impl = nullptr;

    MetalRenderTarget() = default;
    ~MetalRenderTarget() override;
};

struct MetalFragmentProgram : public renderer::FragmentProgram {
    // the blending of the program, as Vulkan describes it (gxm_to_vulkan does the translation)
    bool blend_enable = false;
    uint8_t src_color = 0, dst_color = 0, color_op = 0;
    uint8_t src_alpha = 0, dst_alpha = 0, alpha_op = 0;
    uint8_t write_mask = 0xF;
    uint64_t blending_hash = 0;
};

} // namespace renderer::metal
