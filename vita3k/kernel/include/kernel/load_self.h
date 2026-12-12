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

#include <util/fs.h>
#include <util/types.h>

#include <cstdint>
#include <string>

struct KernelState;
struct MemState;
struct KernelModule;

// Recompile mode: a module whose recompiled code was made for a fixed load address is loaded there (its segments at
// base + p_vaddr). The hook answers a module's path with that base, 0 for any other module.
using ModuleBaseHook = uint32_t (*)(const std::string &self_path);
void set_module_base_hook(ModuleBaseHook hook);

SceUID load_self(KernelState &kernel, MemState &mem, const void *self, const std::string &self_path, const fs::path &dump_path);
int unload_self(KernelState &kernel, MemState &mem, KernelModule &module);
