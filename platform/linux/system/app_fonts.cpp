#include "app_fonts.hpp"

#include <dlfcn.h>

#include <filesystem>
#include <string>
#include <vector>

#include "layout.hpp"
#include "rivet/app_fonts.hpp"

namespace rivet::system {
namespace {

// libfontconfig.so.1 is a transitive dependency of every GTK4 host (Pango
// resolves fonts through it), so the library is present at runtime even
// where a build machine never installed the fontconfig development header.
// Declare the two ABI-stable prototypes and resolve them with dlopen: no
// build-time dependency, and a host running without fontconfig (not a real
// deployment shape) simply registers zero fonts.
using FcConfig = struct _FcConfig;
using FcConfigGetCurrentFn = FcConfig* (*)(void);
using FcConfigAppFontAddFileFn = int (*)(FcConfig*, const char*);

FcConfigAppFontAddFileFn load_add_file(void* handle) {
  return reinterpret_cast<FcConfigAppFontAddFileFn>(
      ::dlsym(handle, "FcConfigAppFontAddFile"));
}

FcConfigGetCurrentFn load_current_config(void* handle) {
  return reinterpret_cast<FcConfigGetCurrentFn>(
      ::dlsym(handle, "FcConfigGetCurrent"));
}

}  // namespace

std::size_t register_app_fonts() {
  auto* handle = ::dlopen("libfontconfig.so.1", RTLD_NOW | RTLD_LOCAL);
  if (handle == nullptr) return 0;
  auto* add_file = load_add_file(handle);
  auto* current_config = load_current_config(handle);
  if (add_file == nullptr || current_config == nullptr) return 0;
  auto* config = current_config();
  if (config == nullptr) return 0;
  // The handle stays open for the process lifetime: fontconfig owns the
  // registered font data, and closing the handle could unload it.
  auto const root =
      rivet::linux_runtime::executable_path().parent_path() / "app" / "fonts";
  std::size_t registered = 0;
  for (auto const& font : rivet::app_fonts::collect_font_files(root)) {
    if (add_file(config, font.c_str())) {
      ++registered;
    }
  }
  return registered;
}

}  // namespace rivet::system
