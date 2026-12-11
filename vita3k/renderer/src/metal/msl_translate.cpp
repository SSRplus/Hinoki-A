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

#include "msl_translate.h"

#include <spirv_msl.hpp>

#include <exception>

namespace renderer::metal {

static void bind(spirv_cross::CompilerMSL &compiler, spv::ExecutionModel stage, uint32_t set, uint32_t binding,
    uint32_t buffer, uint32_t texture, uint32_t sampler) {
    spirv_cross::MSLResourceBinding resource;
    resource.stage = stage;
    resource.desc_set = set;
    resource.binding = binding;
    resource.count = 1;
    resource.msl_buffer = buffer;
    resource.msl_texture = texture;
    resource.msl_sampler = sampler;
    compiler.add_msl_resource_binding(resource);
}

MslShader translate_to_msl(const std::vector<uint32_t> &spirv, bool is_vertex, bool point_size) {
    MslShader result;
    if (spirv.empty()) {
        result.error = "no SPIR-V";
        return result;
    }

    try {
        spirv_cross::CompilerMSL compiler(spirv);

        const spv::ExecutionModel model = is_vertex ? spv::ExecutionModelVertex : spv::ExecutionModelFragment;
        // the recompiler names the entry points main_vs and main_fs
        std::string entry_name;
        for (const spirv_cross::EntryPoint &entry : compiler.get_entry_points_and_stages()) {
            if (entry.execution_model == model) {
                entry_name = entry.name;
                break;
            }
        }
        if (entry_name.empty()) {
            result.error = "no entry point for this stage";
            return result;
        }
        compiler.set_entry_point(entry_name, model);

        spirv_cross::CompilerMSL::Options options;
        options.platform = spirv_cross::CompilerMSL::Options::iOS;
        options.msl_version = spirv_cross::CompilerMSL::Options::make_msl_version(2, 4);
        // the color the fragment reads back (subpass input): Metal framebuffer fetch, [[color(0)]]
        options.use_framebuffer_fetch_subpasses = true;
        // a fragment output with fewer components than its attachment still writes all of them
        options.pad_fragment_output_components = true;
        options.ios_support_base_vertex_instance = true;
        options.texture_buffer_native = true;
        options.enable_point_size_builtin = point_size;
        options.enable_point_size_default = point_size;
        options.default_point_size = 1.0f;
        options.enable_decoration_binding = false;
        compiler.set_msl_options(options);

        // Vulkan's clip space has y down, Metal's y up: flip it in the vertex function (as MoltenVK does)
        spirv_cross::CompilerGLSL::Options common = compiler.get_common_options();
        common.vertex.flip_vert_y = true;
        compiler.set_common_options(common);

        if (is_vertex) {
            bind(compiler, model, 0, 0, VERTEX_INFO_BUFFER, 0, 0);
            bind(compiler, model, 0, 2, VERTEX_UNIFORM_BUFFER, 0, 0);
            for (uint32_t i = 0; i < 16; i++)
                bind(compiler, model, 2, i, 0, i, i);
        } else {
            bind(compiler, model, 0, 1, FRAGMENT_INFO_BUFFER, 0, 0);
            bind(compiler, model, 0, 3, FRAGMENT_UNIFORM_BUFFER, 0, 0);
            bind(compiler, model, 1, 1, 0, FRAGMENT_MASK_TEXTURE, FRAGMENT_MASK_TEXTURE);
            for (uint32_t i = 0; i < 16; i++)
                bind(compiler, model, 3, i, 0, i, i);
        }

        result.source = compiler.compile();
        result.entry = compiler.get_cleansed_entry_point_name(entry_name, model);
        result.needs_precise_math = compiler.get_execution_mode_bitset().get(spv::ExecutionModeSignedZeroInfNanPreserve);
        result.uses_invariance = result.source.find("[[invariant]]") != std::string::npos;
    } catch (const std::exception &e) {
        result.source.clear();
        result.error = e.what();
    }

    return result;
}

MslShader translate_compute_to_msl(const std::vector<uint32_t> &spirv) {
    MslShader result;
    if (spirv.empty()) {
        result.error = "no SPIR-V";
        return result;
    }
    try {
        spirv_cross::CompilerMSL compiler(spirv);
        const auto entries = compiler.get_entry_points_and_stages();
        if (entries.empty()) {
            result.error = "no entry point";
            return result;
        }
        const std::string entry_name = entries.front().name;
        compiler.set_entry_point(entry_name, spv::ExecutionModelGLCompute);

        spirv_cross::CompilerMSL::Options options;
        options.platform = spirv_cross::CompilerMSL::Options::iOS;
        options.msl_version = spirv_cross::CompilerMSL::Options::make_msl_version(2, 4);
        compiler.set_msl_options(options);

        const spv::ExecutionModel model = spv::ExecutionModelGLCompute;
        for (uint32_t i = 0; i < 4; i++)
            bind(compiler, model, 0, i, i == 2 ? 1 : 2 + i, i, i);
        bind(compiler, model, spirv_cross::kPushConstDescSet, spirv_cross::kPushConstBinding, 0, 0, 0);

        result.source = compiler.compile();
        result.entry = compiler.get_cleansed_entry_point_name(entry_name, model);
    } catch (const std::exception &e) {
        result.source.clear();
        result.error = e.what();
    }
    return result;
}

} // namespace renderer::metal
