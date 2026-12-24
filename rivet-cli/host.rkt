#lang racket/base

;; Which machines Rivet builds on.
;;
;; macOS is Apple silicon only (owner decision of 2026-12-24): macOS 26 is
;; the last macOS for Intel Macs, so the family no longer builds, tests or
;; releases Intel macOS binaries anywhere. An Intel Mac therefore fails at
;; the entry points with the reason, not deep inside a native build.

(require racket/system)

(provide apple-silicon-macos-host?
         check-apple-silicon-host!)

(define (apple-silicon-macos-host?)
  (not (and (eq? (system-type 'os) 'macosx)
            (eq? (system-type 'arch) 'x86_64))))

(define (check-apple-silicon-host! who)
  (unless (apple-silicon-macos-host?)
    (error who
           "Rivet builds for Apple silicon Macs only, with the arm64 Racket; this Racket reports x86_64 (an Intel Mac, or an x64 Racket on an Apple silicon Mac)")))
