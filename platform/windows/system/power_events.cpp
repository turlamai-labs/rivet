#include "power_events.hpp"

#include <system_error>

namespace rivet::system {
namespace {

constexpr wchar_t const* kPowerEventsWindowClass = L"RivetPowerEventsWindow";

}  // namespace

PowerEvents::PowerEvents() {
  WNDCLASSW window_class{};
  window_class.lpfnWndProc = &PowerEvents::WndProc;
  window_class.hInstance = ::GetModuleHandleW(nullptr);
  window_class.lpszClassName = kPowerEventsWindowClass;
  ::RegisterClassW(&window_class);
  window_ = ::CreateWindowExW(0, kPowerEventsWindowClass, L"", 0, 0, 0, 0, 0,
                              HWND_MESSAGE, nullptr, window_class.hInstance,
                              nullptr);
  if (window_ == nullptr) {
    // ThrowLastError is private to system_services.cpp; this unit reports
    // the failure the same way it would.
    throw std::system_error(static_cast<int>(::GetLastError()),
                             std::system_category(), "CreateWindowExW");
  }
  ::SetWindowLongPtrW(window_, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(this));
}

PowerEvents::~PowerEvents() {
  if (window_ != nullptr) ::DestroyWindow(window_);
}

void PowerEvents::SetSleepWakeHandler(SleepWakeHandler handler) {
  handler_ = std::move(handler);
}

LRESULT CALLBACK PowerEvents::WndProc(HWND window, UINT message, WPARAM wparam,
                                      LPARAM) noexcept {
  if (message != WM_POWERBROADCAST)
    return ::DefWindowProcW(window, message, wparam, 0);
  auto* self = reinterpret_cast<PowerEvents*>(
      ::GetWindowLongPtrW(window, GWLP_USERDATA));
  if (self == nullptr) return TRUE;
  switch (wparam) {
    case PBT_APMSUSPEND: {
      // The system is about to suspend; the callback has its window's
      // remaining lifetime to save state. Wrap it so one throw cannot't
      // break the pump.
      auto handler = self->handler_;
      if (handler) {
        try {
          handler(true);
        } catch (...) {
          ::OutputDebugStringW(L"Rivet sleep callback failed\n");
        }
      }
      return TRUE;
    }
    case PBT_APMRESUMECRITICAL:
    case PBT_APMRESUMEAUTOMATIC: {
      auto handler = self->handler_;
      if (handler) {
        try {
          handler(false);
        } catch (...) {
          ::OutputDebugStringW(L"Rivet wake callback failed\n");
        }
      }
      return TRUE;
    }
    default:
      // Other power broadcasts (battery/power-source change) are acked
      // without a callback; a future slice can route them.
      return TRUE;
  }
}

}  // namespace rivet::system
