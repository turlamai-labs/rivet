#pragma once

#include <algorithm>
#include <cstddef>
#include <filesystem>
#include <system_error>
#include <vector>

namespace rivet::app_fonts {

// The font-file extensions every platform host registers, compared in
// lowercase. Desktop-embedded formats only (.woff stays a web format).
inline bool is_font_file(std::filesystem::path const& path) {
  auto const extension = path.extension().string();
  std::string lower;
  lower.reserve(extension.size());
  std::transform(extension.begin(), extension.end(),
                 std::back_inserter(lower),
                 [](unsigned char c) {
                   return static_cast<char>(c >= 'A' && c <= 'Z'
                                                ? c - 'A' + 'a'
                                                : c);
                 });
  return lower == ".ttf" || lower == ".otf" || lower == ".ttc";
}

// The font files under a product's fonts directory, sorted by filename so
// the registration order is deterministic across platforms and launches.
// A product that ships no fonts (the common case) has no directory here:
// the result is empty. An unreadable directory registers nothing rather
// than throwing: fonts are presentation, never a startup gate.
inline std::vector<std::filesystem::path> collect_font_files(
    std::filesystem::path const& fonts_directory) {
  std::vector<std::filesystem::path> fonts;
  std::error_code error;
  if (!std::filesystem::is_directory(fonts_directory, error)) {
    return fonts;
  }
  std::filesystem::directory_iterator it(fonts_directory, error);
  if (error) return fonts;
  for (std::filesystem::directory_iterator end; it != end;
       it.increment(error)) {
    if (error) return fonts;
    if (!it->is_regular_file(error) || error) continue;
    if (is_font_file(it->path())) fonts.push_back(it->path());
  }
  std::sort(fonts.begin(), fonts.end(),
            [](std::filesystem::path const& left,
               std::filesystem::path const& right) {
              return left.filename() < right.filename();
            });
  return fonts;
}

}  // namespace rivet::app_fonts
