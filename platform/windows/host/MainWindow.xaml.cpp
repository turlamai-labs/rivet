#include "pch.h"
#include "MainWindow.xaml.h"
#if __has_include("MainWindow.g.cpp")
#include "MainWindow.g.cpp"
#endif
#include "GeneratedBackend.hpp"
#include "state_scheduler.hpp"
#include "winui_window.hpp"
#include "window_state.hpp"
#include "app_fonts.hpp"

#include <cstdint>
#include <stdexcept>

#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Storage.h>

namespace winrt::RivetHost::implementation {
namespace {

std::filesystem::path executable_path() {
  std::wstring buffer(32768, L'\0');
  auto const length = ::GetModuleFileNameW(nullptr, buffer.data(),
                                          static_cast<DWORD>(buffer.size()));
  if (length == 0 || length == buffer.size()) {
    throw std::runtime_error("GetModuleFileNameW failed");
  }
  buffer.resize(length);
  return std::filesystem::path(buffer);
}

std::string utf8(std::filesystem::path const& path) {
  auto const wide = path.wstring();
  if (wide.empty()) {
    return {};
  }
  auto const size = ::WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS,
                                          wide.data(),
                                          static_cast<int>(wide.size()),
                                          nullptr, 0, nullptr, nullptr);
  if (size <= 0) {
    throw std::runtime_error("WideCharToMultiByte failed");
  }
  std::string result(static_cast<std::size_t>(size), '\0');
  if (::WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS,
                            wide.data(), static_cast<int>(wide.size()),
                            result.data(), size, nullptr, nullptr) != size) {
    throw std::runtime_error("WideCharToMultiByte failed");
  }
  return result;
}

rivet::windows::RacketRuntimeConfig runtime_config() {
  auto const exe = executable_path();
  auto const root = exe.parent_path();
  auto const runtime = root / L"runtime";

  rivet::windows::RacketRuntimeConfig config;
  config.executable_path = utf8(exe);
  config.petite_boot = utf8(runtime / L"petite.boot");
  config.scheme_boot = utf8(runtime / L"scheme.boot");
  config.racket_boot = utf8(runtime / L"racket.boot");
  config.backend_bundle = utf8(root / L"res" / L"core.zo");
  config.module_name = rivet_app::kModuleName;
  config.entry_symbol = rivet_app::kEntryName;
  config.dll_dir = runtime.wstring();
  return config;
}

}  // namespace

MainWindow::MainWindow() : MainWindow(std::vector<std::wstring>{}) {}

MainWindow::MainWindow(std::vector<std::wstring> initial_activations) {
  // Win32 gives us startup parameters before Racket is ready. Keep them in
  // the native model until the product elects to consume/validate them.
  activations_.push_all(std::move(initial_activations));
  InitializeComponent();
  Title(L"Rivet — Racket + WinUI 3");
  // A product's brand fonts ship under app\fonts and register
  // process-private at startup (a missing directory registers zero).
  (void)rivet::system::RegisterAppFonts();
  // Only titled windows opt in; absent brand resources keep the native default.
  (void)rivet::system::ApplyAppIcon(*this);
  // Ordinary window close and OS session end (logoff/shutdown) both funnel
  // into the same orderly backend stop. The console-control callback runs
  // on its own thread, so it only touches the thread-safe stop() — never
  // XAML state.
  Closed([this](auto const&, auto const&) {
    // The window geometry outlives this close: save it first, before the
    // orderly backend stop can spend the window's remaining lifetime.
    rivet::system::save_window_state(
        rivet::system::NativeWindowHandle(*this), rivet_app::kIdentifier);
    closed_ = true;
    if (state_relay_) state_relay_->close();
    projection_.reset();
    StopBackendOrderly();
  });
  // Restore the last normal-state placement before the window is shown: a
  // first launch or a corrupt state file falls back to the OS placement.
  (void)rivet::system::restore_window_state(
      rivet::system::NativeWindowHandle(*this), rivet_app::kIdentifier);
  try {
    rivet::system::InstallShutdownHook([this] { StopBackendOrderly(); });
  } catch (std::exception const&) {
    // Signal coverage is platform policy and never blocks startup; the
    // window-close path above still runs the orderly shutdown.
  }
  InitializeBackendAsync();
}

void MainWindow::StopBackendOrderly() {
  if (auto backend = std::atomic_load(&backend_); backend != nullptr) {
    backend->stop();
  }
}

winrt::fire_and_forget MainWindow::InitializeBackendAsync() {
  auto const dispatcher = DispatcherQueue();
  auto const weak = get_weak();
  auto backend = std::make_shared<rivet::windows::Backend>(runtime_config());

  try {
    // Booting the embedded runtime can block on file I/O, so only startup is
    // moved off the UI thread. RPC/State traffic below is completion-driven.
    co_await winrt::resume_background();
    backend->start();

    if (!dispatcher.TryEnqueue([weak, backend] {
      if (auto window = weak.get(); window && !window->closed_) {
        std::atomic_store(&window->backend_, backend);
        try {
          window->AttachStateStream();
          window->RequestCounter(std::nullopt);
        } catch (std::exception const& e) {
          window->LoseStateStream();
          window->SetErrorUi(e.what());
        }
      } else {
        std::thread([backend] { backend->stop(); }).detach();
      }
    })) {
      backend->stop();
    }
  } catch (std::exception const& e) {
    auto message = std::string(e.what());
    dispatcher.TryEnqueue([weak, message = std::move(message)] {
      if (auto window = weak.get()) {
        window->SetErrorUi(message);
      }
    });
  }
}

void MainWindow::Increment_Click(
    winrt::Windows::Foundation::IInspectable const&,
    Microsoft::UI::Xaml::RoutedEventArgs const&) {
  IncrementAsync();
}

// File > Exit funnels through the window close path, so the persisted
// geometry and the orderly backend stop both happen exactly as they do for
// the title-bar close.
void MainWindow::Exit_Click(
    winrt::Windows::Foundation::IInspectable const&,
    Microsoft::UI::Xaml::RoutedEventArgs const&) {
  Close();
}

// Help > About shows the identity the packager pinned into the generated
// backend header; nothing is read from the running machine.
void MainWindow::About_Click(
    winrt::Windows::Foundation::IInspectable const&,
    Microsoft::UI::Xaml::RoutedEventArgs const&) {
  using namespace winrt::Microsoft::UI::Xaml::Controls;
  using winrt::Microsoft::UI::Xaml::Controls::Primitives::FlyoutBase;

  TextBlock body;
  body.Text(winrt::hstring(
      std::wstring(L"Version ") + winrt::to_hstring(rivet_app::kVersion) +
      L" (build " + std::to_wstring(rivet_app::kBuild) + L")\n" +
      L"Channel: " + winrt::to_hstring(rivet_app::kReleaseChannel) +
      L"\n" + winrt::to_hstring(rivet_app::kIdentifier) +
      L"\n\nRivet application host\nRacket + WinUI 3"));

  ContentDialog dialog;
  dialog.Title(winrt::box_value(
      winrt::hstring(std::wstring(L"About ") +
                     winrt::to_hstring(rivet_app::kDisplayName))));
  dialog.Content(body);
  dialog.CloseButtonText(L"OK");
  dialog.DefaultButton(ContentDialogButton::Close);
  dialog.XamlRoot(Content().XamlRoot());
  (void)dialog.ShowAsync();
}

// DragOver must promise the copy operation or WinUI never raises Drop;
// the handler is otherwise a no-op.
void MainWindow::RootGrid_DragOver(
    winrt::Windows::Foundation::IInspectable const&,
    Microsoft::UI::Xaml::DragEventArgs const& e) {
  using winrt::Windows::ApplicationModel::DataTransfer::DataPackageOperation;
  e.AcceptedOperation(DataPackageOperation::Copy);
}

// Files dropped onto the window are recorded in the bounded native drop
// inbox — an activation-shaped input: the scaffold records, product logic
// drains (TakeDroppedFiles) and forwards validated items to its own typed
// RPC. Nothing here ever dispatches a backend call by itself.
void MainWindow::RootGrid_Drop(
    winrt::Windows::Foundation::IInspectable const&,
    Microsoft::UI::Xaml::DragEventArgs const& e) {
  (void)DropItemsAsync(e);
}

winrt::fire_and_forget MainWindow::DropItemsAsync(
    Microsoft::UI::Xaml::DragEventArgs const& e) {
  using namespace winrt::Windows::ApplicationModel::DataTransfer;
  using winrt::Windows::Foundation::Collections::IVectorView;
  using winrt::Windows::Storage::IStorageItem;
  e.Handled(true);
  auto weak = get_weak();
  std::vector<std::string> paths;
  try {
    // GetDataAsync resumes in the calling apartment (this UI thread), so
    // the inbox below stays on the thread that owns it.
    auto const data = co_await e.DataView().GetDataAsync(
        StandardDataFormats::StorageItems());
    auto const items = data.as<IVectorView<IStorageItem>>();
    paths.reserve(items.Size());
    for (auto const& item : items) {
      // hstring converts to wstring_view (which path accepts); it does not
      // construct a path directly.
      paths.push_back(
          utf8(std::filesystem::path(std::wstring_view(item.Path()))));
    }
  } catch (std::exception const&) {
    // A payload the shell cannot enumerate as storage items is not an
    // application error: keep the status line as it was.
    co_return;
  }
  if (auto window = weak.get(); window && !window->closed_) {
    window->SetDropUi(paths);
    window->drop_inbox_.push_all(std::move(paths));
  }
}

// The status bar names the newest drop's files; the inbox keeps the
// record for product-owned consumption.
void MainWindow::SetDropUi(std::vector<std::string> const& paths) {
  if (paths.empty()) return;
  std::wstring text = L"Received " + std::to_wstring(paths.size()) +
                      L" file(s): ";
  std::size_t shown = 0;
  for (auto const& path : paths) {
    if (shown == 3) {
      text += L"…";
      break;
    }
    if (shown != 0) text += L", ";
    text += winrt::to_hstring(path);
    ++shown;
  }
  StatusBar().Severity(
      Microsoft::UI::Xaml::Controls::InfoBarSeverity::Informational);
  StatusBar().Message(winrt::hstring(text));
}

void MainWindow::AttachStateStream() {
  auto schedule = rivet::windows::state_scheduler(DispatcherQueue());
  auto weak = get_weak();
  state_relay_ = rivet::StateEventRelay::create(schedule,
      [weak](rivet::StateEventInbox::Batch batch) {
        if (auto window = weak.get(); window && !window->closed_ &&
            !window->state_stream_lost_) {
          if (batch.overflow) {
            window->LoseStateStream();
            return;
          }
          try {
            for (auto& change : batch.changes) {
              if (change.name == "counter")
                window->projection_.apply(std::move(change.name),
                                          std::move(change.value));
            }
            window->RenderCounter();
          } catch (std::exception const&) {
            window->LoseStateStream();
          }
        }
      });
  std::weak_ptr<rivet::StateEventRelay> relay = state_relay_;
  auto backend = std::atomic_load(&backend_);
  backend->set_event_handler(
      [relay, schedule, weak](std::string const& name, rivet::Value const& value) {
        if (name != "$state") return;
        if (auto current = relay.lock()) {
          if (current->receive(name, value) ==
              rivet::StateEventRelay::Receipt::schedule_failed) {
            (void)schedule([weak] {
              if (auto window = weak.get(); window && !window->closed_)
                window->LoseStateStream();
            });
          }
        }
      });
}

void MainWindow::LoseStateStream() {
  state_stream_lost_ = true;
  if (state_relay_) state_relay_->close();
  projection_.reset();
  SetErrorUi("State stream unavailable; restart the application");
  IncrementButton().IsEnabled(false);
}

void MainWindow::RenderCounter() {
  auto value = rivet::read_state(projection_, counter_key_);
  if (value) {
    std::wstring text = L"Count: ";
    text += std::to_wstring(*value);
    CountText().Text(winrt::hstring(text));
  }
  IncrementButton().IsEnabled(value.has_value() && !state_stream_lost_ &&
      !projection_.activity("counter").has_value());
}

void MainWindow::IncrementAsync() {
  if (closed_ || state_stream_lost_ ||
      projection_.activity("counter").has_value()) return;
  auto value = rivet::read_state(projection_, counter_key_);
  if (!value) return;
  if (*value == INT64_MAX) {
    SetErrorUi("Counter limit reached");
    IncrementButton().IsEnabled(false);
    return;
  }
  RequestCounter(*value + 1);
}

void MainWindow::RequestCounter(std::optional<std::int64_t> next) {
  auto backend = std::atomic_load(&backend_);
  if (!backend || !backend->running()) {
    SetErrorUi("Racket backend is not running");
    return;
  }
  auto schedule = rivet::windows::state_scheduler(DispatcherQueue());
  auto weak = get_weak();
  auto ticket = projection_.begin("counter", next
      ? rivet::StateProjection::Activity::writing
      : rivet::StateProjection::Activity::refreshing);
  IncrementButton().IsEnabled(false);
  auto completion = [schedule, weak, ticket](rivet_app::Result<std::int64_t> result) {
    try {
      auto value = result.get();
      (void)schedule([weak, ticket, value] {
        if (auto window = weak.get(); window && !window->closed_ &&
            !window->state_stream_lost_) {
          try {
            window->projection_.complete(ticket, rivet::Value(value));
            window->SetReadyUi();
            window->RenderCounter();
          } catch (std::exception const&) {
            window->LoseStateStream();
          }
        }
      });
    } catch (std::exception const& e) {
      auto message = std::string(e.what());
      (void)schedule([weak, ticket, message = std::move(message)] {
        if (auto window = weak.get(); window && !window->closed_ &&
            !window->state_stream_lost_) {
          window->projection_.abandon(ticket);
          window->SetErrorUi(message);
          window->RenderCounter();
        }
      });
    }
  };
  try {
    rivet_app::API api(*backend);
    if (next) (void)api.set_counter_async(*next, completion);
    else (void)api.get_counter_async(completion);
  } catch (std::exception const& e) {
    projection_.abandon(ticket);
    SetErrorUi(e.what());
    RenderCounter();
  }
}

void MainWindow::SetReadyUi() {
  StatusBar().Severity(Microsoft::UI::Xaml::Controls::InfoBarSeverity::Success);
  StatusBar().Message(L"Embedded Racket CS is ready");
}

void MainWindow::SetErrorUi(std::string const& message) {
  StatusBar().Severity(Microsoft::UI::Xaml::Controls::InfoBarSeverity::Error);
  StatusBar().Message(winrt::to_hstring(message));
}

}  // namespace winrt::RivetHost::implementation
