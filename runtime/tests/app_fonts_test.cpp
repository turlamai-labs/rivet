#include "rivet/app_fonts.hpp"

#include <cassert>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

namespace {

using rivet::app_fonts::collect_font_files;
using rivet::app_fonts::is_font_file;

void touch(std::filesystem::path const& path) {
  std::filesystem::create_directories(path.parent_path());
  std::ofstream file(path, std::ios::binary);
  file << "font";
}

}  // namespace

int main() {
  // The three desktop-embedded extensions match, case-insensitively;
  // anything else (including .woff) stays out.
  assert(is_font_file("brand.ttf"));
  assert(is_font_file("BRAND.TTF"));
  assert(is_font_file("brand.otf"));
  assert(is_font_file("brand.TTC"));
  assert(!is_font_file("brand.woff"));
  assert(!is_font_file("brand.ttf2"));
  assert(!is_font_file("brand"));
  assert(!is_font_file("brand.ttf.bak"));

  // A product that ships no fonts has no directory: empty, not an error.
  assert(collect_font_files(
             std::filesystem::path("rivet-app-fonts-nonexistent"))
             .empty());

  // Only the font files are collected, and the order is by filename, so
  // the registration order is deterministic across platforms and
  // launches.
  auto const root = std::filesystem::temp_directory_path() /
                    "rivet-app-fonts-test";
  std::filesystem::remove_all(root);
  std::filesystem::create_directories(root);
  touch(root / "b.ttf");
  touch(root / "a.otf");
  touch(root / "c.TTC");
  touch(root / "skip.woff");
  touch(root / "readme.txt");
  auto const fonts = collect_font_files(root);
  assert(fonts.size() == 3);
  assert(fonts[0].filename() == "a.otf");
  assert(fonts[1].filename() == "b.ttf");
  assert(fonts[2].filename() == "c.TTC");
  std::filesystem::remove_all(root);
  return 0;
}
