// Vita3K emulator project
// Copyright (C) 2026 Vita3K team
// SPDX-License-Identifier: GPL-2.0-or-later

#include "recomp.h"

#include "../bridge/vita3k_bridge.h"
#include "../ios_platform.h"
#include "../ios_session.h"

#include <emuenv/state.h>
#include <util/fs.h>
#include <util/log.h>

#include <fmt/format.h>

#include <dlfcn.h>
#include <unistd.h>

#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <string>
#include <vector>

namespace stdfs = std::filesystem;

namespace {

constexpr int NRC_API_VERSION = 1;

// What the recompiled build exports (runtime/platform/ios/nrc_entry.c in the Nativ checkout)
struct Module {
    void *handle = nullptr;
    int (*api_version)() = nullptr;
    const char *(*title_id)() = nullptr;
    int (*run)(const char *data_dir) = nullptr;
    std::string error;
};

Module g_module;
std::once_flag g_load_once;

stdfs::path app_folder() {
    Dl_info info{};
    if (!dladdr(reinterpret_cast<const void *>(&app_folder), &info) || !info.dli_fname)
        return {};
    return stdfs::path(info.dli_fname).parent_path();
}

void load_module() {
    std::call_once(g_load_once, [] {
        const stdfs::path folder = app_folder();
        if (folder.empty()) {
            g_module.error = "Hinoki could not find its own folder.";
            return;
        }
        const stdfs::path library = folder / "Frameworks" / "libnativ_recomp.dylib";
        std::error_code ec;
        if (!stdfs::exists(library, ec)) {
            g_module.error = "This build of Hinoki has no recompiled game.";
            return;
        }
        // RTLD_LOCAL: the library carries its own copies of SDL, FFmpeg and SPIRV-Cross, none of which may
        // be seen by (or replace) the ones Hinoki is built with
        void *handle = dlopen(library.c_str(), RTLD_NOW | RTLD_LOCAL);
        if (!handle) {
            const char *why = dlerror();
            g_module.error = fmt::format("The recompiled game could not be loaded ({}).", why ? why : "unknown error");
            LOG_ERROR("Recomp: {}", g_module.error);
            return;
        }
        Module m;
        m.handle = handle;
        m.api_version = reinterpret_cast<int (*)()>(dlsym(handle, "nrc_api_version"));
        m.title_id = reinterpret_cast<const char *(*)()>(dlsym(handle, "nrc_title_id"));
        m.run = reinterpret_cast<int (*)(const char *)>(dlsym(handle, "nrc_run"));
        if (!m.api_version || !m.title_id || !m.run || m.api_version() != NRC_API_VERSION) {
            g_module.error = "The recompiled game in this build doesn't match the app.";
            LOG_ERROR("Recomp: {}", g_module.error);
            return;
        }
        g_module = m;
        LOG_INFO("Recomp: loaded the build of {}", g_module.title_id());
    });
}

// Recomp/<title id> inside the app: launch.txt, build_id.txt, the memory images, the shader list
stdfs::path bundled_data(const std::string &title_id) {
    return app_folder() / "Recomp" / title_id;
}

// Documents/Recomp/<title id>: the folder the game runs in (its working directory): saves, settings, log
stdfs::path work_folder(const std::string &title_id) {
    return stdfs::path(ios::get_documents_path()) / "Recomp" / title_id;
}

void make_link(const stdfs::path &target, const stdfs::path &link) {
    std::error_code ec;
    stdfs::remove(link, ec);
    stdfs::create_symlink(target, link, ec);
    if (ec)
        LOG_ERROR("Recomp: could not link {} to {}: {}", link.string(), target.string(), ec.message());
}

// Every file of src as a link in dst (later layers replace earlier ones, as a patch replaces game files)
void link_tree(const stdfs::path &src, const stdfs::path &dst) {
    std::error_code ec;
    stdfs::create_directories(dst, ec);
    for (stdfs::recursive_directory_iterator it(src, stdfs::directory_options::skip_permission_denied, ec), end; !ec && it != end; it.increment(ec)) {
        const stdfs::path rel = stdfs::relative(it->path(), src, ec);
        if (ec)
            break;
        const stdfs::path out = dst / rel;
        if (it->is_directory(ec)) {
            stdfs::create_directories(out, ec);
        } else {
            stdfs::create_directories(out.parent_path(), ec);
            make_link(it->path(), out);
        }
    }
}

std::string read_text(const stdfs::path &path) {
    std::ifstream in(path);
    std::string text((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    while (!text.empty() && (text.back() == '\n' || text.back() == '\r' || text.back() == ' '))
        text.pop_back();
    return text;
}

// The game's folder as the recompiled build reads it (RECOMP_FS): fs/app0 is the game as Hinoki installed
// it (a patch over it when there is one), fs/sa0 the system fonts from the firmware Hinoki installed.
// Nothing is copied: they are links, so no second copy of a game that can be several GB.
// Returns the reason when something is missing
std::string prepare(const std::string &title_id, const stdfs::path &work) {
    auto *emuenv = ios::get_emuenv();
    if (!emuenv)
        return "Hinoki is not ready yet.";
    const stdfs::path vita_fs = emuenv->vita_fs_path.string();
    const stdfs::path game = vita_fs / "ux0" / "app" / title_id;
    const stdfs::path patch = vita_fs / "ux0" / "patch" / title_id;
    const stdfs::path fonts = vita_fs / "sa0";
    std::error_code ec;
    if (!stdfs::is_directory(game, ec))
        return fmt::format("{} is not installed in Hinoki.", title_id);

    const stdfs::path bundle = bundled_data(title_id);
    if (!stdfs::exists(bundle / "launch.txt", ec))
        return "The recompiled build has no launch data in the app.";

    stdfs::create_directories(work / "fs", ec);

    // The build's own files: links into the app (they are only read), and launch.txt as a copy
    // (the app folder changes when Hinoki is reinstalled, so the links are made again every time)
    for (const auto &entry : stdfs::directory_iterator(bundle, ec)) {
        if (!entry.is_regular_file(ec))
            continue;
        const std::string name = entry.path().filename().string();
        if (name == "launch.txt" || name == "shaders.txt" || name == "build_id.txt") {
            stdfs::copy_file(entry.path(), work / name, stdfs::copy_options::overwrite_existing, ec);
        } else {
            make_link(entry.path(), work / name);
        }
    }

    // fs/app0
    const stdfs::path app0 = work / "fs" / "app0";
    stdfs::remove_all(app0, ec);
    if (stdfs::is_directory(patch, ec)) {
        link_tree(game, app0);
        link_tree(patch, app0);
    } else {
        make_link(game, app0);
    }
    // fs/sa0
    if (stdfs::is_directory(fonts, ec))
        make_link(fonts, work / "fs" / "sa0");
    else
        LOG_WARN("Recomp: no system fonts in Hinoki ({}): text that uses them will be missing", fonts.string());

    // Saves and settings stay in the work folder: not Hinoki's save data (a different format of a save
    // slot would not be shared by accident)
    return {};
}

} // namespace

extern "C" {

bool v3k_nrc_available(void) {
    load_module();
    return g_module.handle != nullptr;
}

char *v3k_nrc_status(void) {
    load_module();
    if (g_module.handle)
        return strdup(fmt::format("Recompiled build of {}", g_module.title_id()).c_str());
    return strdup(g_module.error.c_str());
}

bool v3k_nrc_has_game(const char *title_id) {
    if (!title_id || !*title_id || !v3k_nrc_available())
        return false;
    return std::strcmp(g_module.title_id(), title_id) == 0 && stdfs::exists(bundled_data(title_id) / "launch.txt");
}

} // extern "C"

namespace ios::recomp {

bool wanted(const std::string &title_id) {
    const char *selected = std::getenv("HINOKI_RECOMP_GAME");
    return selected && title_id == selected && v3k_nrc_has_game(title_id.c_str());
}

int run(const std::string &title_id) {
    load_module();
    if (!g_module.handle) {
        v3k_set_session_message(g_module.error.c_str());
        return 1;
    }
    const stdfs::path work = work_folder(title_id);
    const std::string problem = prepare(title_id, work);
    if (!problem.empty()) {
        LOG_ERROR("Recomp: {}", problem);
        v3k_set_session_message(problem.c_str());
        return 1;
    }
    LOG_INFO("Recomp: running {} from {} (recompiled build, no emulation)", title_id, work.string());
    // The build takes over this thread: it makes its own window and runs until the game is closed. The
    // library's own SDL, with its own window, audio and controller handling, not Hinoki's
    const int result = g_module.run(work.c_str());
    LOG_INFO("Recomp: {} returned {}", title_id, result);
    return result;
}

} // namespace ios::recomp
