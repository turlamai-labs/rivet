#pragma once

// The persisted window geometry shared by the native hosts: the normal-state
// position and size plus a maximized flag. Windows saves rcNormalPosition
// through GetWindowPlacement, Linux keeps the last non-maximized size from
// the state file, and macOS persists the frame itself through AppKit's
// frameAutosaveName; this struct is the state-file wire format the first
// two platforms own.
//
// The file format is fixed-order JSON written only by format_window_state:
// {"x":<int>,"y":<int>,"width":<int>,"height":<int>,"maximized":<bool>}.
// parse_window_state accepts that one shape (whitespace between tokens
// allowed) and rejects everything else — an unknown key, a missing key, or
// trailing bytes makes the whole document unparseable, so a corrupt file
// restores nothing rather than a guessed geometry. Coordinates may be
// negative (multi-monitor layouts); sizes must be positive and inside the
// int32 range, which is the platform coordinate type.

#include <charconv>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

namespace rivet::window_state {

struct WindowState {
  std::int32_t x = 0;
  std::int32_t y = 0;
  std::int32_t width = 0;
  std::int32_t height = 0;
  bool maximized = false;
};

namespace detail {

inline bool is_space(char c) {
  return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

inline void skip_spaces(std::string_view& text) {
  while (!text.empty() && is_space(text.front())) text.remove_prefix(1);
}

inline bool consume(std::string_view& text, std::string_view token) {
  if (text.size() < token.size() ||
      text.substr(0, token.size()) != token) {
    return false;
  }
  text.remove_prefix(token.size());
  return true;
}

inline bool consume_int(std::string_view& text, std::int32_t& out) {
  std::int64_t value = 0;
  auto const begin = text.data();
  auto const end = text.data() + text.size();
  auto const result = std::from_chars(begin, end, value);
  if (result.ec != std::errc{} || result.ptr == begin) return false;
  if (value < INT32_MIN || value > INT32_MAX) return false;
  text.remove_prefix(static_cast<std::size_t>(result.ptr - begin));
  out = static_cast<std::int32_t>(value);
  return true;
}

inline bool consume_key_value_int(std::string_view& text, std::string_view key,
                                   std::int32_t& out) {
  skip_spaces(text);
  if (!consume(text, key)) return false;
  skip_spaces(text);
  if (!consume(text, ":")) return false;
  skip_spaces(text);
  return consume_int(text, out);
}

inline bool consume_key_value_bool(std::string_view& text, std::string_view key,
                                    bool& out) {
  skip_spaces(text);
  if (!consume(text, key)) return false;
  skip_spaces(text);
  if (!consume(text, ":")) return false;
  skip_spaces(text);
  if (consume(text, "true")) {
    out = true;
    return true;
  }
  if (consume(text, "false")) {
    out = false;
    return true;
  }
  return false;
}

inline bool consume_comma(std::string_view& text) {
  skip_spaces(text);
  return consume(text, ",");
}

inline bool consume_open_brace(std::string_view& text) {
  skip_spaces(text);
  return consume(text, "{");
}

inline bool consume_close_brace(std::string_view& text) {
  skip_spaces(text);
  return consume(text, "}");
}

inline bool at_end(std::string_view& text) {
  skip_spaces(text);
  return text.empty();
}

}  // namespace detail

inline std::optional<WindowState> parse_window_state(std::string_view text) {
  WindowState state;
  if (!detail::consume_open_brace(text)) return std::nullopt;
  if (!detail::consume_key_value_int(text, "\"x\"", state.x)) return std::nullopt;
  if (!detail::consume_comma(text)) return std::nullopt;
  if (!detail::consume_key_value_int(text, "\"y\"", state.y)) return std::nullopt;
  if (!detail::consume_comma(text)) return std::nullopt;
  if (!detail::consume_key_value_int(text, "\"width\"", state.width)) return std::nullopt;
  if (!detail::consume_comma(text)) return std::nullopt;
  if (!detail::consume_key_value_int(text, "\"height\"", state.height)) return std::nullopt;
  if (!detail::consume_comma(text)) return std::nullopt;
  if (!detail::consume_key_value_bool(text, "\"maximized\"", state.maximized)) {
    return std::nullopt;
  }
  if (!detail::consume_close_brace(text)) return std::nullopt;
  if (!detail::at_end(text)) return std::nullopt;
  if (state.width <= 0 || state.height <= 0) return std::nullopt;
  return state;
}

inline std::string format_window_state(WindowState const& state) {
  std::string text = "{\"x\":";
  text += std::to_string(state.x);
  text += ",\"y\":";
  text += std::to_string(state.y);
  text += ",\"width\":";
  text += std::to_string(state.width);
  text += ",\"height\":";
  text += std::to_string(state.height);
  text += ",\"maximized\":";
  text += state.maximized ? "true" : "false";
  text += "}";
  return text;
}

}  // namespace rivet::window_state