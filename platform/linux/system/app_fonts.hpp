#pragma once

// Per-config font registration for the GTK4 hosts: a product's brand
// fonts ship with the application (staged under <exe>/app/fonts by the
// packager's `resources` declaration) and register at startup, so no
// system font is installed for other applications.

#include <cstddef>

namespace rivet::system {

// Registers every font file under <exe>/app/fonts with fontconfig's
// per-config app fonts: Pango — GTK's text stack — resolves family names
// through fontconfig, so a registered family works in GTK widgets and
// CSS exactly like a system font, for this process only. Returns the
// number of font files registered; a missing directory registers zero.
// Never throws.
[[nodiscard]] std::size_t register_app_fonts();

}  // namespace rivet::system
