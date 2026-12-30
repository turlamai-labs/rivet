#pragma once

// System sleep and wake notifications for the Windows hosts.
// WM_POWERBROADCAST reaches windowed processes without a console the same
// way the console-control events do, so a product learns that the system
// is about to suspend (save state, pause work) and that it resumed.

#include <functional>

#include "system_services.hpp"

namespace rivet::system {

class PowerEvents final {
 public:
  // sleeping: true when the system is about to suspend (save state now),
  // false when it has resumed (safe to continue deferred work).
  using SleepWakeHandler = std::function<void(bool sleeping)>;

  static bool available() noexcept { return true; }

  // Create, set the handler, and destroy on one thread; that thread must
  // pump messages for the broadcasts to arrive. The handler runs on that
  // thread.
  PowerEvents();
  ~PowerEvents();
  PowerEvents(PowerEvents const&) = delete;
  PowerEvents& operator=(PowerEvents const&) = delete;

  void SetSleepWakeHandler(SleepWakeHandler handler);

 private:
  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam,
                                  LPARAM lparam) noexcept;

  HWND window_{};
  SleepWakeHandler handler_;
};

}  // namespace rivet::system
