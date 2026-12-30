#lang racket/base

(require rackunit
         racket/file
         racket/runtime-path
         racket/string)

;; Printing is a product-owned recipe: the product renders a document to
;; PDF and hands it to the system. This gate keeps the handoff and the
;; recipe in place on all CI platforms.

(define-runtime-path windows-source
  "../../platform/windows/system/system_services.cpp")
(define-runtime-path linux-source
  "../../platform/linux/system/system_services.cpp")
(define-runtime-path macos-source
  "../../platform/macos/Sources/RivetSystem/Printing.swift")
(define-runtime-path services-doc
  "../../docs/system-services.md")
(define-runtime-path services-doc-zh
  "../../docs/system-services.zh-CN.md")

(check-true
 (string-contains? (file->string windows-source)
                   "ShellExecuteW")
 "the WinUI print handoff must go through ShellExecuteW")
(check-true
 (string-contains? (file->string windows-source)
                   "L\"print\"")
 "the WinUI print handoff must use the print verb")

(check-true
 (string-contains? (file->string linux-source)
                   "g_spawn_async")
 "the GTK print handoff must spawn lpr asynchronously")
(check-true
 (string-contains? (file->string linux-source)
                   "\"lpr\"")
 "the GTK print handoff must queue through CUPS's lpr")

(check-true
 (string-contains? (file->string macos-source)
                   "RivetPrinting")
 "the SwiftUI side must expose the print handoff")
(check-true
 (string-contains? (file->string macos-source)
                   "/usr/bin/lpr")
 "the SwiftUI print handoff must queue through CUPS's lpr")

(check-true
 (string-contains? (file->string services-doc)
                   "## Print a document")
 "the system services guide must document the print recipe")
(check-true
 (string-contains? (file->string services-doc-zh)
                   "## 打印文档")
 "the ZH system services guide must document the print recipe")
