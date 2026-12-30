#include "window_state.hpp"

#include "rivet/window_state.hpp"

#include <shlobj.h>

#include <cstddef>
#include <cstdio>
#include <memory>
#include <utility>

namespace rivet::system {
namespace {

using window_state::WindowState;

// GetWindowPlacement/SetWindowPlacement round-trips the last known normal
// rectangle, so a window closed maximized restores its normal rectangle
// together with the maximized flag instead of a full-screen normal frame.
[[nodiscard]] WindowState placement_to_state(WINDOWPLACEMENT const& placement) {
  auto const& rect = placement.rcNormalPosition;
  WindowState state;
  state.x = rect.left;
  state.y = rect.top;
  state.width = rect.right - rect.left;
  state.height = rect.bottom - rect.top;
  state.maximized =
      placement.showCmd == SW_SHOWMAXIMIZED || placement.showCmd == SW_MAXIMIZE;
  return state;
}

[[nodiscard]] WINDOWPLACEMENT state_to_placement(WindowState const& state) {
  WINDOWPLACEMENT placement{};
  placement.length = sizeof(WINDOWPLACEMENT);
  placement.rcNormalPosition = RECT{state.x, state.y, state.x + state.width,
                                    state.y + state.height};
  placement.showCmd =
      state.maximized ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
  return placement;
}

// Replacing the file through a sibling temp keeps readers (a concurrent
// restore in a second process) from observing a truncated document.
[[nodiscard]] bool write_state_file(std::filesystem::path const& path,
                                    WindowState const& state) {
  auto const text = window_state::format_window_state(state);
  auto const staged = path.parent_path() / (path.filename().wstring() + L".tmp");
  {
    FILE* stream = nullptr;
    if (::_wfopen_s(&stream, staged.c_str(), L"w") != 0 || stream == nullptr) {
      return false;
    }
    bool complete = std::fwrite(text.data(), 1, text.size(), stream) == text.size();
    complete = complete && std::fflush(stream) == 0;
    if (std::fclose(stream) != 0) complete = false;
    if (!complete) {
      std::error_code ignored;
      std::filesystem::remove(staged, ignored);
      return false;
    }
  }
  return ::MoveFileExW(staged.c_str(), temporary.c_str(),
                       MOVEFILE_REPLACE_EXISTING) != 0;
}

[[nodiscard]] std::optional<WindowState> read_state_file(
    std::filesystem::path const& path) {
  FILE* stream = nullptr;
  if (::_wfopen_s(&stream, path.c_str(), L"r") != 0 || stream == nullptr) {
    return std::nullopt;
  }
  std::string text;
  char buffer[256];
  while (std::size_t const read = std::fread(buffer, 1, sizeof buffer, stream)) {
    text.append(buffer, read);
    if (text.size() > 4096) {  // the closed schema never needs this much
      std::fclose(stream);
      return std::nullopt;
    }
  }
  std::fclose(stream);
  return window_state::parse_window_state(text);
}

}  // namespace

std::optional<std::filesystem::path> window_state_path(
    std::string const& identifier) {
  PWSTR raw = nullptr;
  if (FAILED(::SHGetKnownFolderPath(FOLDERID_RoamingAppData, 0, nullptr,
                                    &raw))) {
    return std::nullopt;
  }
  std::wstring roaming(raw);
  ::CoTaskMemFree(raw);
  return std::filesystem::path(roaming) / identifier / L"window-state.json";
}

void save_window_state(HWND window, std::string const& identifier) {
  auto const path = window_state_path(identifier);
  if (!path) return;
  std::error_code ignored;
  std::filesystem::create_directories(path->parent_path(), ignored);

  WINDOWPLACEMENT placement{};
  placement.length = sizeof(WINDOWPLACEMENT);
  if (!::GetWindowPlacement(window, &placement)) return;
  (void)write_state_file(*path, placement_to_state(placement));
}

bool restore_window_state(HWND window, std::string const& identifier) {
  auto const path = window_state_path(identifier);
  if (!path) return false;
  auto const state = read_state_file(*path);
  if (!state) return false;

  // The visible placement is set before the window is shown; the maximized
  // flag rides along with the normal rectangle in one SetWindowPlacement.
  auto const placement = state_to_placement(*state);
  return ::SetWindowPlacement(window, &placement) != 0;
}

}  // namespace rivet::system