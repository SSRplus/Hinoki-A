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

#include <util/align.h>
#include <util/log.h>

#include <chrono>
#include <cstring>
#include <thread>

namespace renderer::metal {

static constexpr MTLResourceOptions shared_options = MTLResourceStorageModeShared | MTLResourceCPUCacheModeWriteCombined;

void TransientBuffers::init(id<MTLDevice> new_device) {
    device = new_device;
    ring = [device newBufferWithLength:RING_SIZE options:shared_options];
    if (!ring)
        LOG_ERROR("Metal: could not allocate the draw data ring ({} MiB)", RING_SIZE >> 20);
    head = 0;
    committed = 0;
    done->store(0);
}

Allocation TransientBuffers::allocate(uint32_t size, uint32_t alignment) {
    Allocation result;
    if (size == 0)
        size = 4;

    const auto make_own = [&]() {
        id<MTLBuffer> buffer = [device newBufferWithLength:size options:shared_options];
        if (!buffer) {
            LOG_ERROR("Metal: could not allocate {} bytes for draw data", size);
            return;
        }
        overflow.push_back(buffer);
        result.buffer = buffer;
        result.offset = 0;
        result.data = static_cast<uint8_t *>(buffer.contents);
    };

    if (!ring || size > RING_SIZE / 4) {
        make_own();
        return result;
    }

    uint64_t position = head % RING_SIZE;
    uint64_t start = align(position, static_cast<uint64_t>(alignment));
    uint64_t skipped = start - position;
    if (start + size > RING_SIZE) {
        // wrap: the end of the ring is skipped
        skipped = RING_SIZE - position;
        start = 0;
    }
    const uint64_t new_head = head + skipped + size;

    if (new_head - done->load(std::memory_order_acquire) > RING_SIZE) {
        // the GPU still reads the part of the ring this would overwrite
        if (new_head - RING_SIZE > committed) {
            // and it isn't even committed: no waiting can free it
            make_own();
            return result;
        }
        const auto give_up = std::chrono::steady_clock::now() + std::chrono::milliseconds(100);
        while (new_head - done->load(std::memory_order_acquire) > RING_SIZE) {
            if (std::chrono::steady_clock::now() > give_up) {
                LOG_WARN_ONCE("Metal: the draw data ring stayed full, using separate buffers");
                make_own();
                return result;
            }
            std::this_thread::sleep_for(std::chrono::microseconds(200));
        }
    }

    head = new_head;
    result.buffer = ring;
    result.offset = static_cast<uint32_t>(start);
    result.data = static_cast<uint8_t *>(ring.contents) + start;
    return result;
}

Allocation TransientBuffers::upload(const void *data, uint32_t size, uint32_t alignment) {
    Allocation result = allocate(size, alignment);
    if (result.data && data && size)
        memcpy(result.data, data, size);
    return result;
}

void TransientBuffers::attach(id<MTLCommandBuffer> command_buffer) {
    committed = head;
    const uint64_t position = head;
    auto finished = done;
    __block std::vector<id<MTLBuffer>> own = std::move(overflow);
    overflow.clear();
    [command_buffer addCompletedHandler:^(id<MTLCommandBuffer>) {
        uint64_t previous = finished->load(std::memory_order_relaxed);
        while (previous < position && !finished->compare_exchange_weak(previous, position, std::memory_order_release))
            ;
        own.clear();
    }];
}

void TransientBuffers::cleanup() {
    ring = nil;
    overflow.clear();
}

} // namespace renderer::metal
