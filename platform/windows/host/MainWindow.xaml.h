#pragma once

#include "pch.h"
#include "MainWindow.g.h"
#include "system_services.hpp"
#include "activation_inbox.hpp"
#include "winui_window.hpp"
#include "rivet/file_drop.hpp"
#include "rivet/state_key.hpp"
#include "rivet/state_event_relay.hpp"

namespace winrt::RivetHost::implementation {

struct MainWindow : MainWindowT<MainWindow> {
  MainWindow();
  explicit MainWindow(std::vector<std::wstring> initial_activations);

  // UI-thread-owned native activation inbox. A product can consume these
  // arguments only after validating the intended file/URL operation.
  [[nodiscard]] std::vector<std::wstring> TakeActivationArguments() {
    return activations_.take();
  }
  // Called only on the WinUI dispatcher after AppLifecycle redirects a
  // second instance. Keep input native until product validation.
  void ReceiveActivationArguments(std::vector<std::wstring> arguments) {
    activations_.push_all(std::move(arguments));
  }

  // Stable HWND access for platform-owned features such as global hotkeys,
  // clipboard listeners, window subclassing, topmost policy, and tray icons.
  [[nodiscard]] HWND WindowHandle() {
    return rivet::system::NativeWindowHandle(*this);
  }

  // Thread-safe orderly backend stop shared by the window-close path and
  // the console-control shutdown hook (logoff/CTRL events).
  void StopBackendOrderly();

  void Increment_Click(winrt::Windows::Foundation::IInspectable const& sender,
                       Microsoft::UI::Xaml::RoutedEventArgs const& args);
  void Exit_Click(winrt::Windows::Foundation::IInspectable const& sender,
                  Microsoft::UI::Xaml::RoutedEventArgs const& args);
  void About_Click(winrt::Windows::Foundation::IInspectable const& sender,
                   Microsoft::UI::Xaml::RoutedEventArgs const& args);

  // Drag-and-drop: DragOver must promise the copy operation or WinUI
  // never raises Drop on the root grid.
  void RootGrid_DragOver(winrt::Windows::Foundation::IInspectable const& sender,
                         Microsoft::UI::Xaml::DragEventArgs const& args);
  void RootGrid_Drop(winrt::Windows::Foundation::IInspectable const& sender,
                     Microsoft::UI::Xaml::DragEventArgs const& args);
  // Hands the recorded drop paths to product-owned validation and typed
  // dispatch; draining is explicit and never implicit backend RPC.
  [[nodiscard]] std::vector<std::string> TakeDroppedFiles() {
    return drop_inbox_.take();
  }

 private:
  winrt::fire_and_forget InitializeBackendAsync();
  void IncrementAsync();
  void AttachStateStream();
  void RenderCounter();
  void LoseStateStream();
  void RequestCounter(std::optional<std::int64_t> next);
  void SetReadyUi();
  void SetErrorUi(std::string const& message);
  void SetDropUi(std::vector<std::string> const& paths);
  winrt::fire_and_forget DropItemsAsync(
      Microsoft::UI::Xaml::DragEventArgs const& event_args);

  std::shared_ptr<rivet::windows::Backend> backend_;
  rivet::system::ActivationInbox activations_;
  // UI-thread-owned native drop inbox, activation-shaped: the scaffold
  // records dropped files here without dispatching anything.
  rivet::DropInbox drop_inbox_;
  rivet::StateProjection projection_;
  const rivet::StateKey<std::int64_t> counter_key_ =
      rivet::primitive_state_key<std::int64_t>("counter");
  std::shared_ptr<rivet::StateEventRelay> state_relay_;
  bool closed_{false};
  bool state_stream_lost_{false};
};

}  // namespace winrt::RivetHost::implementation

namespace winrt::RivetHost::factory_implementation {

struct MainWindow : MainWindowT<MainWindow, implementation::MainWindow> {};

}  // namespace winrt::RivetHost::factory_implementation
