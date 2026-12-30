#pragma once

// Window-geometry persistence for the GTK4 hosts: restore the saved size
// and maximized flag when the window is created and save the normal-state
// geometry on the window's close request. The state document is the
// portable rivet::window_state wire format under
// $XDG_STATE_HOME/<identifier>/window-state.json.
//
// Wayland does not let applications place their own windows, so this
// surface deliberately restores only the size and the maximized flag; the
// compositor owns the position. The x/y fields of the shared format stay
// zero on this platform.

#include <gtk/gtk.h>

#include <optional>
#include <string>

namespace rivet::system {

// Persists the window's current size when it is unmaximized, and the
// maximized flag together with the last unmaximized size (kept from the
// previous document) when it is maximized. A failed write leaves the
// previous file; saves never throw.
void save_window_state(GtkWindow* window, std::string const& identifier);

// Applies a persisted size (as the default size, which GTK then tracks
// through user resizes) and the maximized flag before the window is
// shown. Returns false when no parseable state exists; the window keeps
// its caller-provided default size in that case.
bool restore_window_state(GtkWindow* window, std::string const& identifier);

}  // namespace rivet::system