#include "power_events.hpp"

#include <cstdint>

#include <gio/gio.h>
#include <glib.h>

namespace rivet::system {
namespace {

constexpr char const* kLogindName = "org.freedesktop.login1";
constexpr char const* kLogindPath = "/org/freedesktop/login1";
constexpr char const* kLogindInterface = "org.freedesktop.login1.Manager";

GDBusConnection* system_bus() {
  // Like the session bus: a headless or containerized environment may have
  // no system bus at all; the capability is reported absent instead of
  // failing startup.
  static GDBusConnection* connection = [] {
    GError* error = nullptr;
    GDBusConnection* bus = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, &error);
    if (error) g_error_free(error);
    return bus;
  }();
  return connection;
}

}  // namespace

bool PowerEvents::available() {
  return system_bus() != nullptr;
}

PowerEvents::PowerEvents() {
  auto* bus = system_bus();
  if (bus == nullptr) return;
  // guint 0 is gio's invalid-subscription sentinel, so nullptr and the
  // failed subscription are the same check.
  subscription_ = reinterpret_cast<void*>(g_dbus_connection_signal_subscribe(
      bus, kLogindName, kLogindInterface, "PrepareForSleep", kLogindPath,
      nullptr, G_DBUS_SIGNAL_FLAGS_NONE, &PowerEvents::OnPrepareForSleep,
      this, nullptr));
  connection_ = bus;
}

PowerEvents::~PowerEvents() {
  if (subscription_ != nullptr) {
    g_dbus_connection_signal_unsubscribe(
        reinterpret_cast<GDBusConnection*>(connection_),
        static_cast<guint>(reinterpret_cast<std::uintptr_t>(subscription_)));
  }
}

void PowerEvents::SetSleepWakeHandler(SleepWakeHandler handler) {
  handler_ = std::move(handler);
}

void PowerEvents::OnPrepareForSleep(struct _GDBusConnection*,
                                    char const*, char const*, char const*,
                                    char const*, struct _GVariant* parameters,
                                    void* user_data) {
  auto* self = static_cast<PowerEvents*>(user_data);
  if (self == nullptr) return;
  gboolean start = FALSE;
  g_variant_get(parameters, "(b)", &start);
  auto handler = self->handler_;
  if (handler) {
    try {
      handler(start == TRUE);
    } catch (...) {
      // One listener throw must not take down the GTK main loop.
    }
  }
}

}  // namespace rivet::system
