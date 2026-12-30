#lang racket/base

(require rackunit
         racket/file
         racket/runtime-path
         racket/string)

;; File drops land in a bounded native inbox in every generated host (the
;; scaffold copies these templates) — an activation-shaped input: the
;; scaffold records, the product owns validation and typed forwarding.
;; This static gate protects that wiring on all CI platforms; the native
;; suite (rivet_file_drop_test) proves the inbox behavior itself.

(define-runtime-path portable-source
  "../../runtime/include/rivet/file_drop.hpp")
(define-runtime-path windows-xaml
  "../../platform/windows/host/MainWindow.xaml")
(define-runtime-path windows-source
  "../../platform/windows/host/MainWindow.xaml.cpp")
(define-runtime-path linux-source
  "../../platform/linux/host/src/main.cpp")
(define-runtime-path macos-source
  "../../platform/macos/host/Sources/RivetHost/RivetHostApp.swift")

(check-true
 (string-contains? (file->string portable-source)
                   "static constexpr std::size_t kMaxPending = 64;")
 "the drop inbox must stay bounded at the activation-inbox capacity")
(check-true
 (string-contains? (file->string portable-source)
                   "path.empty() || path.size() > kMaxItemBytes")
 "an empty or oversize path must be rejected whole, never truncated")
(check-true
 (string-contains? (file->string portable-source)
                   "pending_.pop_front();")
 "a full inbox must drop the oldest item, not the newest drop")

(check-true
 (string-contains? (file->string windows-xaml)
                   "AllowDrop=\"True\"")
 "the generated WinUI host must accept drops on the root grid")
(check-true
 (string-contains? (file->string windows-source)
                   "StandardDataFormats::StorageItems()")
 "the generated WinUI host must read dropped files as storage items")
(check-true
 (string-contains? (file->string windows-source)
                   "drop_inbox_.push_all(std::move(paths))")
 "the generated WinUI host must record drops in the native inbox")

(check-true
 (string-contains? (file->string linux-source)
                   "gtk_drop_target_new(GDK_TYPE_FILE_LIST, GDK_ACTION_COPY)")
 "the generated GTK host must accept file drops with the copy action")
(check-true
 (string-contains? (file->string linux-source)
                   "gdk_file_list_get_files(list)")
 "the generated GTK host must read the dropped GFile list")
(check-true
 (string-contains? (file->string linux-source)
                   "g_state.drop_inbox.push(path);")
 "the generated GTK host must record drops in the native inbox")

(check-true
 (string-contains? (file->string macos-source)
                   ".dropDestination(for: URL.self)")
 "the generated SwiftUI host must accept URL drops")
(check-true
 (string-contains? (file->string macos-source)
                   "model.receiveDroppedFiles(urls)")
 "the generated SwiftUI host must route drops into the native model")
(check-true
 (string-contains? (file->string macos-source)
                   "private static let nativeDropLimit = 64")
 "the SwiftUI drop record must stay bounded like the activation URLs")
