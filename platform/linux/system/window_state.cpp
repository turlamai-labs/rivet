// Window-geometry persistence for the GTK4 hosts; see window_state.hpp
// for the contract. The document is the portable rivet::window_state wire
// format: size and the maximized flag are restored, position is owned by
// the compositor on Wayland and therefore kept zero rather than guessed.

#include "window_state.hpp"

#include "rivet/window_state.hpp"

#include "system_services_internal.hpp"

#include <cstdio>
#include <filesystem>
#include <fstream>
#include <optional>
#include <sstream>

namespace rivet::system {
namespace {

namespace state = ::rivet::window_state;

std::filesystem::path state_file(std::string const& identifier) {
  return std::filesystem::path(
             detail::xdg_state_home() + "/" +
             detail::sanitize_file_name(identifier)) /
         "window-state.json";
}

std::optional<state::WindowState> read_state(
    std::filesystem::path const& path) {
  std::ifstream stream(path, std::ios::binary);
  if (!stream) return std::nullopt;
  std::ostringstream buffer;
  buffer << stream.rdbuf();
  // The closed schema never needs this much; oversize input is corrupt.
  if (buffer.str().size() > 4096) return std::nullopt;
  return state::parse_window_state(buffer.str());
}

void write_state(std::filesystem::path const& path,
                 state::WindowState const& window) {
  std::error_code ignored;
  std::filesystem::create_directories(path.parent_path(), ignored);
  auto const staged =
      path.parent_path() / (path.filename().string() + ".tmp");
  {
    std::ofstream stream(staged, std::ios::binary | std::ios::trunc);
    if (!stream) return;
    stream << state::format_window_state(window);
    if (!stream.good()) return;
  }
  // rename over an existing file is atomic on POSIX.
  std::filesystem::rename(staged, path, ignored);
}

}  // namespace

void save_window_state(GtkWindow* window, std::string const& identifier) {
  if (window == nullptr || !gtk_widget_get_realized(GTK_WIDGET(window))) {
    return;
  }
  auto const path = state_file(identifier);

  // GTK4 exposes the current widget size but not the last unmaximized
  // geometry: when the window closes maximized, keep the size from the
  // previous document instead of persisting a maximized-frame size as the
  // restore size.
  state::WindowState window_state{};
  window_state.width = gtk_widget_get_width(GTK_WIDGET(window));
  window_state.height = gtk_widget_get_height(GTK_WIDGET(window));
  window_state.maximized = gtk_window_is_maximized(window) != FALSE;
  if (window_state.width <= 0 || window_state.height <= 0) return;

  if (window_state.maximized) {
    auto const previous = read_state(path);
    if (previous) {
      window_state.width = previous->width;
      window_state.height = previous->height;
    }
  }
  write_state(path, window_state);
}

bool restore_window_state(GtkWindow* window, std::string const& identifier) {
  if (window == nullptr) return false;
  auto const path = state_file(identifier);
  auto const saved = read_state(path);
  if (!saved) return false;

  gtk_window_set_default_size(window, saved->width, saved->height);
  if (saved->maximized) gtk_window_maximize(window);
  return true;
}

}  // namespace rivet::system
