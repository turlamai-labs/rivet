#pragma once

#include <cstddef>
#include <deque>
#include <string>
#include <utility>
#include <vector>

namespace rivet {

// Bounded, transport-neutral inbox for files the user drops onto a window.
// A drop is an activation-shaped input, so this mirrors the semantics of
// the platform ActivationInbox: the native layer only records — accepting
// a drop never implicitly invokes a backend RPC. Product logic drains the
// inbox with take() and owns which items to validate and forward to its
// own typed Racket RPC.
//
// Thread policy matches the platform drop sources: WinUI delivers Drop on
// the UI thread and GTK4 "drop" on the application main context, so keep
// the inbox on one of those threads, like the activation inboxes.
class DropInbox final {
 public:
  static constexpr std::size_t kMaxPending = 64;
  static constexpr std::size_t kMaxItemBytes = 4096;

  // A path is rejected whole rather than truncated: cutting a UTF-8 path
  // mid-character would corrupt it.
  void push(std::string path) {
    if (path.empty() || path.size() > kMaxItemBytes) {
      ++rejected_;
      return;
    }
    if (pending_.size() == kMaxPending) {
      pending_.pop_front();
      ++dropped_;
    }
    pending_.push_back(std::move(path));
  }

  void push_all(std::vector<std::string> paths) {
    for (auto& path : paths) push(std::move(path));
  }

  // Hand the recorded paths to product-owned validation and typed dispatch.
  // Draining is explicit: a drained item is gone from the inbox.
  [[nodiscard]] std::vector<std::string> take() {
    std::vector<std::string> result;
    result.reserve(pending_.size());
    while (!pending_.empty()) {
      result.push_back(std::move(pending_.front()));
      pending_.pop_front();
    }
    return result;
  }

  [[nodiscard]] std::size_t pending_count() const { return pending_.size(); }
  [[nodiscard]] std::size_t dropped_count() const { return dropped_; }
  [[nodiscard]] std::size_t rejected_count() const { return rejected_; }

 private:
  std::deque<std::string> pending_;
  std::size_t dropped_{0};
  std::size_t rejected_{0};
};

}  // namespace rivet
