#include "app_fonts.hpp"

#include <stdexcept>
#include <string>
#include <vector>

#include "rivet/app_fonts.hpp"

#include <windows.h>

// AddFontResourceExW lives in Gdi32; the shared system_services.cpp
// pragmas do not cover it.
#pragma comment(lib, "Gdi32.lib")

namespace rivet::system {
namespace {

std::filesystem::path executable_path() {
  std::wstring buffer(32768, L'\0');
  auto const length = ::GetModuleFileNameW(nullptr, buffer.data(),
                                          static_cast<DWORD>(buffer.size()));
  if (length == 0 || length == buffer.size()) {
    throw std::runtime_error("GetModuleFileNameW failed");
  }
  buffer.resize(length);
  return std::filesystem::path(buffer);
}

}  // namespace

std::size_t RegisterAppFonts() {
  auto const root = executable_path().parent_path() / L"app" / L"fonts";
  std::size_t registered = 0;
  for (auto const& font : rivet::app_fonts::collect_font_files(root)) {
    // FR_PRIVATE: this process only, no system install, no WM_FONTCHANGE
    // broadcast, nothing removed on process exit.
    if (::AddFontResourceExW(font.c_str(), FR_PRIVATE, nullptr) > 0) {
      ++registered;
    }
  }
  return registered;
}

}  // namespace rivet::system
