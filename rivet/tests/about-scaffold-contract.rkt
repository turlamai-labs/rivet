#lang racket/base

(require rackunit
         racket/file
         racket/runtime-path
         racket/string)

;; The About baseline: every generated host exposes the application
;; identity the packager pinned into the generated backend header (never
;; read from the running machine) through the platform's own About
;; surface, and Quit funnels through the window-close path so persisted
;; geometry and the orderly backend stop behave exactly as a title-bar
;; close. This static gate protects that wiring on all CI platforms; the
;; native UI suites prove the dialogs themselves.

(define-runtime-path windows-xaml "../../platform/windows/host/MainWindow.xaml")
(define-runtime-path windows-source "../../platform/windows/host/MainWindow.xaml.cpp")
(define-runtime-path linux-source "../../platform/linux/host/src/main.cpp")
(define-runtime-path macos-source
  "../../platform/macos/host/Sources/RivetHost/RivetHostApp.swift")

(check-true
 (string-contains? (file->string windows-xaml) "Click=\"About_Click\"")
 "the generated WinUI host must offer Help > About")
(check-true
 (string-contains? (file->string windows-xaml) "Click=\"Exit_Click\"")
 "the generated WinUI host must offer File > Exit")
(check-true
 (and (string-contains? (file->string windows-source) "rivet_app::kDisplayName")
      (string-contains? (file->string windows-source) "rivet_app::kVersion"))
 "the WinUI About dialog must show the pinned identity, not machine state")
(check-true
 (string-contains? (file->string windows-source) "void MainWindow::Exit_Click")
 "the WinUI Exit item must exist as a handler that closes the window")

(check-true
 (string-contains? (file->string linux-source) "gtk_show_about_dialog")
 "the generated GTK host must show the platform About dialog")
(check-true
 (and (string-contains? (file->string linux-source) "rivet_app::kDisplayName")
      (string-contains? (file->string linux-source) "rivet_app::kVersion"))
 "the GTK About dialog must show the pinned identity")
(check-true
 (string-contains? (file->string linux-source) "\"app.quit\"")
 "the GTK host must register a Quit action with a Ctrl+Q accelerator")
(check-true
 (string-contains? (file->string linux-source)
                   "gtk_window_close(g_state.window)")
 "the GTK Quit action must funnel through the window close request")

(check-true
 (string-contains? (file->string macos-source)
                   "CommandGroup(replacing: .appInfo)")
 "the generated SwiftUI host must replace the stock About item")
(check-true
 (and (string-contains? (file->string macos-source)
                        "RivetGeneratedConfig.displayName")
      (string-contains? (file->string macos-source)
                        "RivetGeneratedConfig.version"))
 "the SwiftUI About panel must show the pinned identity")
