#pragma once

// Process-private font registration for the WinUI 3 hosts: a product's
// brand fonts ship with the application (staged under <exe>\app\fonts by
// the packager's `resources` declaration) and register at startup, so no
// system font is installed or replaced for other applications.

#include <cstddef>
#include <filesystem>

namespace rivet::system {

// Registers every font file under <exe>\app\fonts as a process-private
// font (AddFontResourceExW with FR_PRIVATE): visible to this process's
// GDI text stack for the process lifetime, invisible to other
// applications, nothing installed, nothing to uninstall. A product that
// ships no fonts registers zero and this is a no-op. Returns the number
// of font files registered; never throws.
//
// XAML text resolves FontFamily through DirectWrite's system collection,
// which does not enumerate private fonts: an unpackaged WinUI product
// references its font files directly in XAML instead, with
// FontFamily("ms-appx:///app/fonts/<file>#<Family Name>"), which resolves
// against the executable's directory in WinUI 3 (the same provider its
// generated App.xaml.g.h hard-codes). The GDI registration above serves
// the non-XAML text stack (menus, native popups, GDI/Win2D drawing).
[[nodiscard]] std::size_t RegisterAppFonts();

}  // namespace rivet::system
