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

// Vertex stream layouts Metal accepts, used by the Vulkan renderer on Apple (MoltenVK) and by the
// Metal renderer. Plain C++, no Vulkan types.

#include <cstdint>
#include <vector>

struct SceGxmVertexProgram;

namespace renderer::vulkan {

// Metal needs every vertex attribute at a 4-byte aligned offset, inside the vertex (offset + size
// <= stride), and a stride that is a multiple of 4. PS Vita games pack vertices freely (a 3-byte
// normal followed by a colour at offset 15, for instance), and Metal then reads the wrong bytes:
// vertices fly off into long spikes. Streams that break these rules are repacked: each attribute
// gets its own aligned slot. The pipeline (vertex input) and the stream upload use the same layout.
struct MetalVertexSlot {
    uint32_t attribute; // index in SceGxmVertexProgram::attributes
    uint32_t src_offset;
    uint32_t size; // bytes the attribute reads
    uint32_t dst_offset;
};
struct MetalStreamLayout {
    bool repack = false;
    uint32_t src_stride = 0;
    uint32_t stride = 0; // stride to bind and to upload with
    std::vector<MetalVertexSlot> slots; // only when repack
};
MetalStreamLayout metal_stream_layout(const SceGxmVertexProgram &program, uint32_t stream_index);
// Whether attributes at unaligned offsets in streams with a valid stride are realigned too (on unless a
// game's fix says vertex-realign=off, passed as V3K_VERTEX_REALIGN)
bool metal_realign_aligned_streams();
// Offset of an attribute in the stream as bound (its slot when repacked)
uint32_t metal_attribute_offset(const MetalStreamLayout &layout, uint32_t attribute_index, uint32_t original_offset);
// Copies a stream into the repacked layout
std::vector<uint8_t> metal_repack_stream(const MetalStreamLayout &layout, const uint8_t *data, uint32_t size);

} // namespace renderer::vulkan
