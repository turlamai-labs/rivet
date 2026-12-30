#lang racket/base

(require rackunit
         racket/file
         racket/runtime-path
         racket/string)

;; System sleep and wake reach product code through one per-platform
;; helper with the same shape: a sleep-wake handler carrying one bool.
;; This static gate protects that wiring on all CI platforms.

(define-runtime-path windows-header
  "../../platform/windows/system/power_events.hpp")
(define-runtime-path windows-source
  "../../platform/windows/system/power_events.cpp")
(define-runtime-path linux-header
  "../../platform/linux/system/power_events.hpp")
(define-runtime-path linux-source
  "../../platform/linux/system/power_events.cpp")
(define-runtime-path macos-source
  "../../platform/macos/Sources/RivetSystem/PowerEvents.swift")
(define-runtime-path services-doc
  "../../docs/system-services.md")
(define-runtime-path services-doc-zh
  "../../docs/system-services.zh-CN.md")

(check-true
 (string-contains? (file->string windows-header)
                   "using SleepWakeHandler = std::function<void(bool sleeping)>")
 "the WinUI helper must expose the one-bool sleep/wake handler shape")
(check-true
 (string-contains? (file->string windows-source)
                   "case PBT_APMSUSPEND:")
 "the WinUI helper must route the suspend broadcast")
(check-true
 (string-contains? (file->string windows-source)
                   "case PBT_APMRESUMEAUTOMATIC:")
 "the WinUI helper must route the resume broadcast")

(check-true
 (string-contains? (file->string linux-header)
                   "using SleepWakeHandler = std::function<void(bool sleeping)>")
 "the GTK helper must expose the same one-bool handler shape")
(check-true
 (string-contains? (file->string linux-source)
                   "org.freedesktop.login1")
 "the GTK helper must subscribe to logind")
(check-true
 (string-contains? (file->string linux-source)
                   "\"PrepareForSleep\"")
 "the GTK helper must route the PrepareForSleep signal")

(check-true
 (string-contains? (file->string macos-source)
                   "NSWorkspace.willSleepNotification")
 "the SwiftUI helper must observe the workspace sleep notification")
(check-true
 (string-contains? (file->string macos-source)
                   "NSWorkspace.didWakeNotification")
 "the SwiftUI helper must observe the workspace wake notification")

(check-true
 (string-contains? (file->string services-doc)
                   "## Sleep and wake")
 "the system services guide must document the sleep-wake helpers")
(check-true
 (string-contains? (file->string services-doc-zh)
                   "## 睡眠与唤醒")
 "the ZH system services guide must document the sleep-wake helpers")
