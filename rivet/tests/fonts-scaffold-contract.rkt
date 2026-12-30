#lang racket/base

(require rackunit
         racket/file
         racket/runtime-path
         racket/string)

;; A product's brand fonts ship under app/fonts (the `resources`
;; declaration stages them there) and register at startup in every
;; generated host. This static gate protects that wiring on all CI
;; platforms; the native suite (rivet_app_fonts_test) proves the
;; directory scan itself.

(define-runtime-path portable-source
  "../../runtime/include/rivet/app_fonts.hpp")
(define-runtime-path windows-header
  "../../platform/windows/system/app_fonts.hpp")
(define-runtime-path windows-source
  "../../platform/windows/system/app_fonts.cpp")
(define-runtime-path windows-host
  "../../platform/windows/host/MainWindow.xaml.cpp")
(define-runtime-path linux-source
  "../../platform/linux/system/app_fonts.cpp")
(define-runtime-path linux-host
  "../../platform/linux/host/src/main.cpp")
(define-runtime-path macos-source
  "../../platform/macos/host/Sources/RivetHost/RivetHostApp.swift")

(check-true
 (string-contains? (file->string portable-source)
                   "lower == \".ttf\" || lower == \".otf\" || lower == \".ttc\"")
 "the portable scan must keep exactly the three desktop font extensions")
(check-true
 (string-contains? (file->string portable-source)
                   "left.filename() < right.filename()")
 "the collected fonts must be sorted by filename for a deterministic
registration order")

(check-true
 (string-contains? (file->string windows-header)
                   "ms-appx:///app/fonts/<file>#<Family Name>")
 "the WinUI host docs must name the FontFamily file-reference recipe for
XAML text")
(check-true
 (string-contains? (file->string windows-source)
                   "AddFontResourceExW(font.c_str(), FR_PRIVATE, nullptr)")
 "the WinUI host must register the shipped fonts process-private for the
GDI text stack")
(check-true
 (string-contains? (file->string windows-host)
                   "rivet::system::RegisterAppFonts();")
 "the generated WinUI host must register the shipped fonts at startup")

(check-true
 (string-contains? (file->string linux-source)
                   "dlopen(\"libfontconfig.so.1\"")
 "the GTK host must register fonts through fontconfig without a
build-time header dependency")
(check-true
 (string-contains? (file->string linux-source)
                   "FcConfigAppFontAddFile")
 "the GTK host must add each shipped font to the per-config app fonts")
(check-true
 (string-contains? (file->string linux-host)
                   "rivet::system::register_app_fonts();")
 "the generated GTK host must register the shipped fonts at startup")

(check-true
 (string-contains? (file->string macos-source)
                   "CTFontManagerRegisterFontsForURL(font as CFURL, .process")
 "the SwiftUI host must register the shipped fonts process-scoped through
CoreText")
(check-true
 (string-contains? (file->string macos-source)
                   "appendingPathComponent(\"app/fonts\", isDirectory: true)")
 "the SwiftUI host must resolve the fonts from the staged app/fonts
resource directory")
(check-true
 (string-contains? (file->string macos-source)
                   "_ = registerAppFonts()")
 "the generated SwiftUI host must register the shipped fonts at startup")
