#pragma once

// Window-geometry persistence for the WinUI 3 hosts: restore the saved
// placement when the window is created and save the normal-state geometry
// when it closes, so a product's window reappears where the user left it.
// The state document is the portable rivet::window_state wire format in
// <Roaming AppData>\<identifier>\window-state.json. Failures fail closed:
// an unreadable or corrupt file restores nothing, and a failed save keeps
// the previous file instead of a truncated one.

#include <filesystem>
#include <optional>
#include <string>
#include <string_view>

#include <windows.h>

namespace rivet::system {

// The absolute state-file path under the user's roaming AppData for a
// project identifier (for example "dev.rivet.app"). nullopt when the OS
// cannot resolve the folder; callers then skip persistence entirely.
[[nodiscard]] std::optional<std::filesystem::path> window_state_path(
    std::string const& identifier);

// Persists the window's normal-state placement: rcNormalPosition and the
// maximized flag. The maximized window itself saves its last normal
// rectangle, which SetWindowPlacement restores alongside the maximized
// state. Never throws: a failed write leaves the previous file intact.
void save_window_state(HWND window, std::string const& identifier);

// Applies a persisted placement before the window is shown. Returns false
// when no parseable state exists (first launch, or a corrupt file) and
// touches nothing in that case.
[[nodiscard]] bool restore_window_state(HWND window,
                                         std::string const& identifier);

}  // namespace rivet::system