#lang racket/base

(require rackunit
         racket/file
         racket/runtime-path
         racket/string)

;; Window-geometry persistence is wired into every generated host (the
;; scaffold copies these templates), so a new project remembers its window
;; across launches. This static gate protects that wiring on all CI
;; platforms; the native suites prove the platform behavior itself.

(define-runtime-path windows-source
  "../../platform/windows/host/MainWindow.xaml.cpp")
(define-runtime-path linux-source
  "../../platform/linux/host/src/main.cpp")
(define-runtime-path macos-source
  "../../platform/macos/host/Sources/RivetHost/RivetHostApp.swift")

(check-true
 (string-contains? (file->string windows-source)
                   "rivet::system::restore_window_state(")
 "the generated WinUI host must restore the persisted placement at startup")
(check-true
 (string-contains? (file->string windows-source)
                   "rivet::system::save_window_state(")
 "the generated WinUI host must save the placement on window close")

(check-true
 (string-contains? (file->string linux-source)
                   "rivet::system::restore_window_state(GTK_WINDOW(window),")
 "the generated GTK host must restore the persisted size at activation")
(check-true
 (string-contains? (file->string linux-source)
                   "rivet::system::save_window_state(window,")
 "the generated GTK host must save the size on the close request")

(check-true
 (string-contains? (file->string macos-source)
                   "WindowFrameAutosaver(name: \"RivetHostMainWindow\")")
 "the generated SwiftUI host must let AppKit persist the window frame")
