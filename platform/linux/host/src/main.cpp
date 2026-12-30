// Rivet Linux host scaffold — GTK4 window over one embedded Racket CS
// backend. Mirrors the WinUI scaffold: boot the runtime off the UI thread,
// render the counter State through the generated client, dispatch every
// completion back to the main loop before touching widgets.
#include <gtk/gtk.h>

#include <atomic>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

#include "GeneratedBackend.hpp"
#include "layout.hpp"
#include "rpc_bridge.hpp"
#include "state_scheduler.hpp"
#include "rivet/state_key.hpp"
#include "rivet/file_drop.hpp"
#include "system_services.hpp"
#include "window_state.hpp"
#include "activation_inbox.hpp"
#include "app_fonts.hpp"
#include "theme.hpp"

namespace {

struct AppState {
  GtkWindow* window{nullptr};
  GtkLabel* status{nullptr};
  GtkLabel* count_label{nullptr};
  GtkButton* increment{nullptr};

  std::unique_ptr<rivet::linux_runtime::Backend> backend;
  std::unique_ptr<rivet_app::API> api;
  std::mutex startup_mutex;
  std::thread startup_thread;
  std::unique_ptr<rivet::linux_runtime::Backend> startup_backend;
  std::string startup_error;
  std::atomic<bool> shutting_down{false};
  // Main-context-only; product logic chooses which pending URL/file opens
  // to validate and forward to typed Racket RPCs after backend readiness.
  rivet::system::ActivationInbox activations;
  // Main-context-only, activation-shaped: files the user drops onto the
  // window. Product logic drains it and owns the validation and typed
  // forwarding; a drop never dispatches a backend call by itself.
  rivet::DropInbox drop_inbox;
  std::int64_t count_value{0};
  rivet::StateProjection projection;
  std::shared_ptr<rivet::StateEventRelay> state_relay;
  const rivet::StateKey<std::int64_t> counter_key =
      rivet::primitive_state_key<std::int64_t>("counter");
  bool state_stream_lost{false};

  void set_status(std::string const& text) {
    gtk_label_set_text(status, text.c_str());
  }

  void set_count(std::int64_t value) {
    count_value = value;
    gtk_label_set_text(count_label,
                       ("Count: " + std::to_string(value)).c_str());
  }
};

AppState g_state;

void perform_orderly_shutdown();

// One completion, flattened once, dispatched once: unpack() runs on the
// backend reader thread, post_to_main moves the flattened result to the
// GTK main loop, and the closure frees itself there (issue #247).
void render_counter() {
  auto value = rivet::read_state(g_state.projection, g_state.counter_key);
  if (value) g_state.set_count(*value);
  gtk_widget_set_sensitive(GTK_WIDGET(g_state.increment),
      value.has_value() && !g_state.state_stream_lost &&
      !g_state.projection.activity("counter").has_value());
}

void lose_state_stream() {
  g_state.state_stream_lost = true;
  g_state.projection.reset();
  g_state.set_status("State stream unavailable; restart the application");
  gtk_widget_set_sensitive(GTK_WIDGET(g_state.increment), FALSE);
}

auto count_completion(rivet::StateProjection::Ticket ticket) {
  return [ticket](rivet_app::Result<std::int64_t> result) {
    rivet_app::post_to_main(
        [ticket, flat = rivet_app::unpack(std::move(result))]() mutable {
          if (g_state.shutting_down.load(std::memory_order_acquire) ||
              g_state.state_stream_lost) return;
          if (flat.ok) {
            g_state.projection.complete(ticket, rivet::Value(flat.value));
          } else {
            g_state.projection.abandon(ticket);
            g_state.set_status("State error: " + flat.error);
          }
          render_counter();
        });
  };
}

void attach_state_stream() {
  auto scheduler = rivet::linux_runtime::state_scheduler(g_main_context_default());
  g_state.state_relay = rivet::StateEventRelay::create(scheduler,
      [](rivet::StateEventInbox::Batch batch) {
        if (g_state.shutting_down.load(std::memory_order_acquire) ||
            g_state.state_stream_lost) return;
        if (batch.overflow) {
          lose_state_stream();
          return;
        }
        for (auto& change : batch.changes) {
          if (change.name == "counter")
            g_state.projection.apply(std::move(change.name), std::move(change.value));
        }
        try { render_counter(); }
        catch (std::exception const&) { lose_state_stream(); }
      });
  std::weak_ptr<rivet::StateEventRelay> weak = g_state.state_relay;
  g_state.backend->set_event_handler(
      [weak, scheduler](std::string const& name, rivet::Value const& value) {
        if (name != "$state") return;
        if (auto relay = weak.lock()) {
          auto receipt = relay->receive(name, value);
          if (receipt == rivet::StateEventRelay::Receipt::schedule_failed) {
            // The dispatcher may be shutting down; never touch GTK here.
            (void)scheduler([] {
              if (!g_state.shutting_down.load(std::memory_order_acquire))
                lose_state_stream();
            });
          }
        }
      });
}

int on_backend_finished(gpointer) {
  if (g_state.startup_thread.joinable()) {
    g_state.startup_thread.join();
  }

  std::unique_ptr<rivet::linux_runtime::Backend> backend;
  std::string error;
  {
    std::lock_guard lock(g_state.startup_mutex);
    backend = std::move(g_state.startup_backend);
    error = std::move(g_state.startup_error);
  }

  if (g_state.shutting_down.load(std::memory_order_acquire)) {
    if (backend != nullptr) {
      backend->stop();
    }
    return G_SOURCE_REMOVE;
  }

  if (!error.empty()) {
    g_state.set_status("Backend error: " + error);
    return G_SOURCE_REMOVE;
  }
  if (backend == nullptr) {
    g_state.set_status("Backend error: startup completed without a backend");
    return G_SOURCE_REMOVE;
  }

  g_state.backend = std::move(backend);
  g_state.api = std::make_unique<rivet_app::API>(*g_state.backend);

  // racket_boot installs Racket CS signal handlers. Install Rivet's process
  // shutdown bridge after the Hello handshake so SIGTERM/SIGINT keep reaching
  // the native application's orderly close path.
  try {
    rivet::system::InstallShutdownHook(perform_orderly_shutdown);
  } catch (std::exception const& hook_error) {
    std::fputs((std::string{"shutdown hook unavailable: "} +
                hook_error.what() + "\n")
                   .c_str(),
               stderr);
  }

  g_state.set_status("Embedded Racket CS is ready");
  try {
    attach_state_stream();
    auto ticket = g_state.projection.begin("counter",
        rivet::StateProjection::Activity::refreshing);
    try {
      (void)g_state.api->get_counter_async(count_completion(ticket));
    } catch (...) {
      g_state.projection.abandon(ticket);
      throw;
    }
  } catch (std::exception const& e) {
    lose_state_stream();
    g_state.set_status("State error: " + std::string(e.what()));
  }
  return G_SOURCE_REMOVE;
}

void start_backend() {
  // The runtime library owns the layout contract (issue #246); hosts locate
  // stage roots through it instead of re-deriving the paths.
  auto layout = rivet::linux_runtime::discover_layout();
  if (!layout.has_value()) {
    g_state.set_status(rivet::linux_runtime::layout_error_hint());
    return;
  }

  rivet::linux_runtime::RacketRuntimeConfig config;
  config.executable_path =
      rivet::linux_runtime::executable_path().string();
  config.petite_boot = layout->petite_boot.string();
  config.scheme_boot = layout->scheme_boot.string();
  config.racket_boot = layout->racket_boot.string();
  config.backend_bundle = layout->core.string();
  config.module_name = rivet_app::kModuleName;
  config.entry_symbol = rivet_app::kEntryName;

  // Booting the embedded runtime blocks on file I/O; only startup runs off
  // the main loop. Everything after completion dispatches back through
  // g_idle_add.
  g_state.startup_thread = std::thread([config = std::move(config)]() mutable {
    auto backend =
        std::make_unique<rivet::linux_runtime::Backend>(std::move(config));
    try {
      backend->start();
      {
        std::lock_guard lock(g_state.startup_mutex);
        g_state.startup_backend = std::move(backend);
      }
    } catch (std::exception const& e) {
      std::lock_guard lock(g_state.startup_mutex);
      g_state.startup_error = e.what();
    }
    g_idle_add(on_backend_finished, nullptr);
  });
}

// The close request is the last moment the window still exists with its
// user geometry; saving there leaves session teardown — which cannot run
// UI callbacks — free to stop the backend without the window.
gboolean on_close_request(GtkWindow* window, gpointer) {
  rivet::system::save_window_state(window, rivet_app::kIdentifier);
  return FALSE;  // let the default close handling proceed
}

// Help > About: the identity the packager pinned into the generated
// backend header, not anything read from the running machine.
void on_app_about(GSimpleAction*, GVariant*, gpointer) {
  if (g_state.window == nullptr) return;
  gtk_show_about_dialog(
      g_state.window,
      "program-name", rivet_app::kDisplayName,
      "version", rivet_app::kVersion,
      "comments", "Rivet application host - Racket + GTK4",
      NULL);
}

// App > Quit funnels through the window close request, so the persisted
// geometry and the orderly backend stop both happen exactly as they do for
// the title-bar close.
void on_app_quit(GSimpleAction*, GVariant*, gpointer) {
  if (g_state.window == nullptr) return;
  gtk_window_close(g_state.window);
}

// Files the user drops onto the window are recorded in the bounded native
// drop inbox — an activation-shaped input: the scaffold records and names
// the receipt in the status line, product logic drains the inbox and
// forwards validated items to its own typed Racket RPC. Nothing here ever
// dispatches a backend call by itself.
gboolean on_window_drop(GtkDropTarget* target, gdouble, gdouble, GdkDrag*,
                        gpointer) {
  auto const* value = gtk_drop_target_get_value(target);
  if (value == nullptr) return FALSE;
  // gdk_file_list_get_files takes a non-const GdkFileList*.
  auto* list = static_cast<GdkFileList*>(g_value_get_boxed(value));
  if (list == nullptr) return FALSE;
  std::size_t received = 0;
  std::string names;
  for (auto* node = gdk_file_list_get_files(list); node != nullptr;
       node = node->next) {
    auto* file = static_cast<GFile*>(node->data);
    auto* path = g_file_get_path(file);
    if (path == nullptr) continue;  // non-native file: no path to record
    g_state.drop_inbox.push(path);
    if (received < 3) {
      if (!names.empty()) names += ", ";
      names += path;
    }
    g_free(path);
    ++received;
  }
  if (received > 0) {
    g_state.set_status("Received " + std::to_string(received) +
                       " file(s): " + names);
  }
  return TRUE;  // the drop is accepted, not rejected
}

void on_increment_clicked(GtkButton*, gpointer) {
  if (g_state.api == nullptr || g_state.state_stream_lost ||
      g_state.projection.activity("counter").has_value()) return;
  gtk_widget_set_sensitive(GTK_WIDGET(g_state.increment), FALSE);
  if (g_state.count_value == INT64_MAX) {
    g_state.set_status("Counter limit reached");
    return;
  }
  auto const next = g_state.count_value + 1;
  auto ticket = g_state.projection.begin("counter",
      rivet::StateProjection::Activity::writing);
  try {
    (void)g_state.api->set_counter_async(next, count_completion(ticket));
  } catch (std::exception const& e) {
    g_state.projection.abandon(ticket);
    g_state.set_status("State error: " + std::string(e.what()));
    render_counter();
  }
}

void on_activate(GtkApplication* app, gpointer) {
  if (g_state.window != nullptr) {
    gtk_window_present(g_state.window);
    return;
  }

  // Plain GTK4 can receive a portal color scheme that disagrees with the
  // selected theme-name variant. Pin both before creating widgets so native
  // controls and application CSS cannot render on opposite palettes.
  // A product's brand fonts ship under app/fonts and register per-config
  // at startup (a missing directory registers zero): Pango then resolves
  // the family names like system fonts, for this process only.
  (void)rivet::system::register_app_fonts();
  (void)rivet::linux_ui::ApplyTheme();

  auto* window = gtk_application_window_new(app);
  gtk_window_set_title(GTK_WINDOW(window), "Rivet — Racket + GTK4");
  gtk_window_set_default_size(GTK_WINDOW(window), 460, 320);
  // The application menu (About, Quit) lives in a header-bar menu button,
  // the GTK4 CSD convention; F1 and Ctrl+Q are the conventional accels.
  const GActionEntry app_actions[] = {
      {"about", on_app_about},
      {"quit", on_app_quit},
  };
  g_action_map_add_action_entries(G_ACTION_MAP(app), app_actions,
                                  G_N_ELEMENTS(app_actions), nullptr);
  // Accel tables are plain arrays: a C99 compound literal is not valid
  // C++ and gcc rejects taking the address of its temporary.
  const char* about_accels[] = {"F1", nullptr};
  gtk_application_set_accels_for_action(app, "app.about", about_accels);
  const char* quit_accels[] = {"<Control>Q", nullptr};
  gtk_application_set_accels_for_action(app, "app.quit", quit_accels);
  auto* help_section = g_menu_new();
  g_menu_append(help_section, "_About", "app.about");
  auto* menu_model = g_menu_new();
  g_menu_append_submenu(menu_model, "_Help", G_MENU_MODEL(help_section));
  g_menu_append(menu_model, "_Quit", "app.quit");
  auto* header = gtk_header_bar_new();
  auto* menu_button = gtk_menu_button_new();
  gtk_menu_button_set_menu_model(GTK_MENU_BUTTON(menu_button),
                                 G_MENU_MODEL(menu_model));
  gtk_header_bar_pack_start(GTK_HEADER_BAR(header), menu_button);
  gtk_window_set_titlebar(GTK_WINDOW(window), header);

  // Wayland owns the window position, so only the size and the maximized
  // flag are ours to remember across launches (see window_state.hpp).
  (void)rivet::system::restore_window_state(GTK_WINDOW(window),
                                            rivet_app::kIdentifier);

  auto* root = gtk_box_new(GTK_ORIENTATION_VERTICAL, 16);
  gtk_widget_set_margin_top(root, 40);
  gtk_widget_set_margin_bottom(root, 40);
  gtk_widget_set_valign(root, GTK_ALIGN_CENTER);
  gtk_widget_set_halign(root, GTK_ALIGN_CENTER);

  auto* title = gtk_label_new("Rivet");
  gtk_widget_add_css_class(title, "title-1");
  auto* subtitle = gtk_label_new("Racket + GTK4");
  gtk_widget_add_css_class(subtitle, "dim-label");
  auto* status = gtk_label_new("Starting embedded Racket CS…");
  gtk_widget_add_css_class(status, "dim-label");
  auto* count = gtk_label_new("Count: 0");
  gtk_widget_add_css_class(count, "title-2");
  auto* increment = gtk_button_new_with_label("Increment in Racket");
  gtk_widget_set_sensitive(increment, FALSE);
  gtk_widget_set_hexpand(increment, TRUE);

  gtk_box_append(GTK_BOX(root), title);
  gtk_box_append(GTK_BOX(root), subtitle);
  gtk_box_append(GTK_BOX(root), status);
  gtk_box_append(GTK_BOX(root), count);
  gtk_box_append(GTK_BOX(root), increment);
  gtk_window_set_child(GTK_WINDOW(window), root);

  g_state.status = GTK_LABEL(status);
  g_state.count_label = GTK_LABEL(count);
  g_state.increment = GTK_BUTTON(increment);
  g_state.window = GTK_WINDOW(window);
  g_signal_connect(window, "close-request", G_CALLBACK(on_close_request),
                   nullptr);
  // The whole window accepts file drops; GTK shows the copy cursor from
  // the target's declared action.
  auto* drop_target =
      gtk_drop_target_new(GDK_TYPE_FILE_LIST, GDK_ACTION_COPY);
  g_signal_connect(drop_target, "drop", G_CALLBACK(on_window_drop), nullptr);
  gtk_widget_add_controller(window, GTK_EVENT_CONTROLLER(drop_target));
  g_signal_connect(increment, "clicked", G_CALLBACK(on_increment_clicked),
                   nullptr);

  gtk_window_present(GTK_WINDOW(window));
  start_backend();
}

void on_shutdown(GApplication* application, gpointer) {
  g_state.shutting_down.store(true, std::memory_order_release);
  // Only the GTK shutdown path owns the projection; the signal watcher
  // stops the backend without accessing UI-owned state.
  if (application != nullptr && g_state.state_relay) {
    g_state.state_relay->close();
    g_state.projection.reset();
  }
  if (g_state.startup_thread.joinable()) {
    g_state.startup_thread.join();
  }

  std::unique_ptr<rivet::linux_runtime::Backend> startup_backend;
  {
    std::lock_guard lock(g_state.startup_mutex);
    startup_backend = std::move(g_state.startup_backend);
  }
  if (startup_backend != nullptr) {
    startup_backend->stop();
  }
  if (g_state.backend != nullptr) {
    g_state.backend->stop();
  }
}

// SIGTERM/SIGINT bypass the GTK main loop, so the shutdown signal handler
// alone would leave the window alive over a dead backend. The watcher
// thread runs this same cleanup and then hard-exits; keep it synchronous
// and allocation-light.
void perform_orderly_shutdown() { on_shutdown(nullptr, nullptr); }

}  // namespace

// GApplication forwards command lines from secondary invocations to the
// registered primary instance over its session bus. The handler runs on the
// application's main context, so the activation inbox is not shared with the
// worker thread booting the embedded Racket runtime. Never pass these external
// strings directly into RPCs without product-owned validation.
gint on_command_line(GApplication* app,
                     GApplicationCommandLine* command_line, gpointer) {
  gint argc = 0;
  gchar** argv = g_application_command_line_get_arguments(command_line, &argc);
  for (gint index = 1; index < argc; ++index) {
    if (argv[index] != nullptr) {
      g_state.activations.push(argv[index]);
    }
  }
  g_strfreev(argv);
  g_application_activate(app);
  return 0;
}

int main(int argc, char** argv) {
  g_set_application_name("Rivet");
  // A hard-coded app ID would redirect unrelated Rivet products to this host.
  auto* app = gtk_application_new(rivet_app::kIdentifier,
                                  G_APPLICATION_HANDLES_COMMAND_LINE);
  g_signal_connect(app, "activate", G_CALLBACK(on_activate), nullptr);
  g_signal_connect(app, "command-line", G_CALLBACK(on_command_line), nullptr);
  g_signal_connect(app, "shutdown", G_CALLBACK(on_shutdown), nullptr);
  int const status = g_application_run(G_APPLICATION(app), argc, argv);
  g_object_unref(app);
  return status;
}
