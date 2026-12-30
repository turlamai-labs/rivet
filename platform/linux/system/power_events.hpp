#pragma once

// System sleep and wake notifications for the GTK4 hosts. logind
// broadcasts PrepareForSleep on the system bus just before suspending and
// again after resuming, so a product learns to save state and pause work
// before the system goes down, and to continue deferred work after it
// wakes.

#include <functional>

// gio's opaque types, forward-declared at global scope exactly as gio
// spells them, so the declarations merge with gio's own headers: the
// callback's signature stays identical to GDBusSignalCallback without
// pulling gio into every translation unit. An alias inside the
// namespace would introduce a second, incompatible struct.
struct _GDBusConnection;
struct _GVariant;

namespace rivet::system {

class PowerEvents final {
 public:
  // sleeping: true when the system is about to suspend (save state now),
  // false when it has resumed.
  using SleepWakeHandler = std::function<void(bool sleeping)>;

  static bool available();

  // Subscribes on the default main context: the handler is dispatched on
  // the GTK main loop's thread, like the activation inbox and the state
  // relay. Keep the object alive for as long as the handler must fire.
  PowerEvents();
  ~PowerEvents();
  PowerEvents(PowerEvents const&) = delete;
  PowerEvents& operator=(PowerEvents const&) = delete;

  void SetSleepWakeHandler(SleepWakeHandler handler);

 private:
  // A static member keeps the gio callback shape while reaching this
  // class's private state, the way the WinUI host's WndProc does.
  static void OnPrepareForSleep(struct _GDBusConnection* connection,
                                char const* sender_name,
                                char const* object_path,
                                char const* interface_name,
                                char const* signal_name,
                                struct _GVariant* parameters, void* user_data);

  void* subscription_{nullptr};
  void* connection_{nullptr};
  SleepWakeHandler handler_;
};

}  // namespace rivet::system
