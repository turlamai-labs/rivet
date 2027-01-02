#include "rivet/window_state.hpp"

#include <cassert>
#include <optional>
#include <string>

namespace {

using rivet::window_state::format_window_state;
using rivet::window_state::parse_window_state;
using rivet::window_state::WindowState;

bool parses(std::string const& text) {
  return parse_window_state(text).has_value();
}

}  // namespace

int main() {
  // The one shape format_window_state writes, round-tripped exactly.
  WindowState const saved{12, -34, 460, 320, false};
  auto const formatted = format_window_state(saved);
  assert(formatted == R"({"x":12,"y":-34,"width":460,"height":320,"maximized":false})");
  auto const reparsed = parse_window_state(formatted);
  assert(reparsed.has_value());
  assert(reparsed->x == 12 && reparsed->y == -34);
  assert(reparsed->width == 460 && reparsed->height == 320);
  assert(reparsed->maximized == false);

  // The maximized variant keeps the normal-state geometry it was saved with.
  auto const maximized = parse_window_state(
      R"({"x":-1920,"y":0,"width":800,"height":600,"maximized":true})");
  assert(maximized.has_value());
  assert(maximized->x == -1920 && maximized->maximized == true);
  assert(maximized->width == 800 && maximized->height == 600);

  // Whitespace between tokens is tolerated; the schema is still closed.
  assert(parses(R"( { "x" : 1 , "y" : 2 , "width" : 3 , "height" : 4 , "maximized" : true } )"));

  // Anything else restores nothing: missing keys, unknown keys, reordered
  // keys, duplicate keys, trailing bytes, and non-numeric values.
  assert(!parses(R"({"x":1,"y":2,"width":3,"height":4})"));
  assert(!parses(R"({"x":1,"y":2,"width":3,"height":4,"maximized":true,"z":0})"));
  assert(!parses(R"({"maximized":true,"x":1,"y":2,"width":3,"height":4})"));
  assert(!parses(R"({"x":1,"x":1,"y":2,"width":3,"height":4,"maximized":false})"));
  // Trailing whitespace is a valid JSON document; trailing bytes are not.
  assert(parses(formatted + " \n"));
  assert(!parses(formatted + "x"));
  assert(!parses(R"({"x":1,"y":2,"width":3,"height":4,"maximized":"true"})"));
  assert(!parses(""));
  assert(!parses("{}"));
  assert(!parses(R"({"x":1})"));

  // Sizes must be positive: a zero or negative extent is corrupt, not a
  // geometry anyone wants restored. Negative coordinates stay valid.
  assert(!parses(R"({"x":1,"y":2,"width":0,"height":4,"maximized":false})"));
  assert(!parses(R"({"x":1,"y":2,"width":3,"height":-4,"maximized":false})"));
  assert(parses(R"({"x":-100,"y":-100,"width":300,"height":200,"maximized":false})"));

  // The int32 range is the platform coordinate type; wider values are
  // rejected rather than clamped.
  assert(!parses(R"({"x":2147483648,"y":0,"width":3,"height":4,"maximized":false})"));

  return 0;
}