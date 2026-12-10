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

// SPIR-V (as the shader recompiler makes it for Vulkan) to Metal shading language. Plain C++: it only
// needs SPIRV-Cross, not Metal.

#include <cstdint>
#include <string>
#include <vector>

namespace renderer::metal {

// Where the resources of the Vulkan descriptor sets land in Metal
// Vertex stage: the vertex streams take buffers 0 to 15
constexpr uint32_t VERTEX_INFO_BUFFER = 16; // set 0 binding 0: RenderVertUniformBlock
constexpr uint32_t VERTEX_UNIFORM_BUFFER = 17; // set 0 binding 2: the GXM vertex uniforms
// Fragment stage
constexpr uint32_t FRAGMENT_INFO_BUFFER = 0; // set 0 binding 1: RenderFragUniformBlock
constexpr uint32_t FRAGMENT_UNIFORM_BUFFER = 1; // set 0 binding 3: the GXM fragment uniforms
// Textures and samplers: binding i of set 2 (vertex) or 3 (fragment) is texture i and sampler i
// The GXM mask (set 1 binding 1, read by fragment programs to reject what it masks)
constexpr uint32_t FRAGMENT_MASK_TEXTURE = 16;

struct MslShader {
    std::string source;
    // the function to look up in the library
    std::string entry;
    // the shader asked for exact math (SignedZeroInfNanPreserve): no fast math for it
    bool needs_precise_math = false;
    // the position is invariant (needs preserveInvariance)
    bool uses_invariance = false;
    // empty when it worked
    std::string error;
};

// point_size: the draw is a point list (Metal then needs a point size from the vertex function)
MslShader translate_to_msl(const std::vector<uint32_t> &spirv, bool is_vertex, bool point_size);

// The renderer's own compute shaders (frame generation): binding i of set 0 is texture i and sampler
// i (binding 2 is buffer 1 when it is a storage buffer), the push constants are buffer 0
MslShader translate_compute_to_msl(const std::vector<uint32_t> &spirv);

} // namespace renderer::metal
