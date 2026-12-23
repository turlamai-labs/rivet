#lang racket/base

(require rackunit
         racket/file
         racket/path
         "../../rivet-cli/project.rkt")

(define temp-root (make-temporary-file "rivet-project-~a" 'directory))

(define (write-config value)
  (call-with-output-file (build-path temp-root "rivet.rktd")
    #:exists 'truncate/replace
    (lambda (out) (write value out))))

(dynamic-wind
  void
  (lambda ()
    (write-config
     (hasheq 'name "demo"
             'display-name "Demo App"
             'publisher "Example Company"
             'version "1.2.3"
             'build 7
             'identifier "dev.example.demo"
             'resources '("assets" "locales/en.json")
             'device-rpcs '(greet sync-profile)
             'windows-icon "branding/app.ico"
             'macos-icon "branding/app.icns"
             'dmg-background "branding/dmg-background.png"
             'windows-license "branding/license-page.rtf"
             'windows-installer-bitmaps
             (hasheq 'banner "branding/wizard-banner.bmp"
                     'dialog "branding/wizard-dialog.bmp")
             'macos-min-version "14.1"
             'windows-min-version "10.0.19045.0"
             'cli-entry (list (hasheq 'module "src/cli.rkt")
                              (hasheq 'name "fb-helper"
                                      'module "tools/helper.rkt"
                                      'smoke-arguments '("--help")))
             'backend "app/backend.rkt"
             'module "backend"
             'entry "start"
             'protocol 1))
    (define project (load-project temp-root))
    (check-equal? (project-name project) "demo")
    ;; Declared agent entries resolve their default executable name from the
    ;; project name and keep their smoke arguments; order is preserved.
    (check-equal? (project-cli-entries project)
                  (list (hash 'name "demo"
                              'module "src/cli.rkt"
                              'smoke-arguments '("version"))
                        (hash 'name "fb-helper"
                              'module "tools/helper.rkt"
                              'smoke-arguments '("--help"))))
    (check-equal? (project-display-name project) "Demo App")
    (check-equal? (project-publisher project) "Example Company")
    (check-equal? (project-version project) "1.2.3")
    (check-equal? (project-build project) 7)
    (check-equal? (project-identifier project) "dev.example.demo")
    (check-equal? (project-resources project) '("assets" "locales/en.json"))
    (check-equal? (project-device-rpcs project) '(greet sync-profile))
    (check-equal? (project-windows-icon project) "branding/app.ico")
    (check-equal? (project-macos-icon project) "branding/app.icns")
    (check-equal? (project-dmg-background project)
                  "branding/dmg-background.png")
    (check-equal? (project-windows-license project)
                  "branding/license-page.rtf")
    (check-equal? (project-windows-installer-bitmaps project)
                  (hasheq 'banner "branding/wizard-banner.bmp"
                          'dialog "branding/wizard-dialog.bmp"))
    (check-equal? (project-macos-min-version project) "14.1")
    (check-equal? (project-windows-min-version project) "10.0.19045.0")
    (check-equal? (find-project temp-root) project)

    ;; 0.1 projects without release/platform metadata remain valid. All
    ;; consumers resolve the same compatibility defaults through project.rkt.
    (write-config
     (hasheq 'name "Demo_App"
             'backend "app/backend.rkt"
             'module "backend"
             'entry "start"
             'protocol 1))
    (define legacy-project (load-project temp-root))
    (check-equal? (project-name legacy-project) "Demo_App")
    (check-equal? (project-display-name legacy-project) "Demo_App")
    (check-equal? (project-publisher legacy-project) "Demo_App")
    (check-equal? (project-version legacy-project) default-project-version)
    (check-equal? (project-build legacy-project) default-project-build)
    (check-equal? (project-identifier legacy-project)
                  (default-project-identifier "Demo_App"))
    (check-equal? (project-identifier legacy-project) "dev.rivet.demo-app")
    (check-equal? (project-macos-min-version legacy-project)
                  default-macos-min-version)
    (check-equal? (project-windows-min-version legacy-project)
                  default-windows-min-version)
    (check-equal? (project-resources legacy-project) '())
    (check-equal? (project-device-rpcs legacy-project) '())
    (check-false (project-windows-icon legacy-project))
    (check-false (project-macos-icon legacy-project))
    (check-false (project-dmg-background legacy-project))
    (check-false (project-windows-license legacy-project))
    (check-equal? (project-windows-installer-bitmaps legacy-project)
                  (hasheq))
    (check-equal? (project-cli-entries legacy-project) '())

    ;; Agent command-line entries: module is mandatory and project-relative,
    ;; names are installer-safe and unique (case-insensitively, since Windows
    ;; file names collide), and smoke arguments are strings.
    (define (cli-entry-config entries)
      (hasheq 'name "demo"
              'cli-entry entries
              'backend "app/backend.rkt"
              'module "backend"
              'entry "start"
              'protocol 1))
    (for ([bad-entries (in-list (list (hasheq 'module "src/cli.rkt")
                                      "src/cli.rkt"
                                      (list (hasheq 'name "tool"))
                                      (list (hasheq 'module "src/cli.txt"))
                                      (list (hasheq 'module "../cli.rkt"))
                                      (list (hasheq 'module "src/cli.rkt" 'name "bad name"))
                                      (list (hasheq 'module "src/cli.rkt" 'name "-switch"))
                                      (list (hasheq 'module "src/cli.rkt" 'smoke-arguments "version"))
                                      (list (hasheq 'module "src/cli.rkt" 'smoke-arguments '(1)))
                                      (list (hasheq 'module "src/cli.rkt" 'name "Tool")
                                            (hasheq 'module "src/other.rkt" 'name "tool"))
                                      (list (hasheq 'module "src/cli.rkt")
                                            (hasheq 'module "src/cli.rkt"))))])
      (write-config (cli-entry-config bad-entries))
      (check-exn exn:fail? (lambda () (load-project temp-root))))

    (write-config
     (hasheq 'name "demo"
             'backend "app/backend.rkt"
             'module "backend"
             'entry "start"
             'protocol 99))
    (check-exn exn:fail? (lambda () (load-project temp-root)))

    (write-config
     (hasheq 'name "demo"
             'version "1.0.0"
             'build #x8000000000000000
             'backend "app/backend.rkt"
             'module "backend"
             'entry "start"
             'protocol 1))
    (check-exn #rx"positive signed 64-bit integer"
               (lambda () (load-project temp-root)))

    (write-config
     (hasheq 'name "demo"
             'backend (path->string (build-path temp-root "backend.rkt"))
             'module "backend"
             'entry "start"
             'protocol 1))
    (check-exn exn:fail? (lambda () (load-project temp-root)))

    (write-config
     (hasheq 'name "demo"
             'backend "app/backend.rkt"
             'module "backend"
             'protocol 1))
    (check-exn exn:fail? (lambda () (load-project temp-root)))

    (write-config
     (hasheq 'name "demo"
             'version "1.0.0"
             'build 0
             'backend "app/backend.rkt"
             'module "backend"
             'entry "start"
             'protocol 1))
    (check-exn exn:fail? (lambda () (load-project temp-root)))

    (write-config
     (hasheq 'name "demo"
             'publisher ""
             'backend "app/backend.rkt"
             'module "backend"
             'entry "start"
             'protocol 1))
    (check-exn #rx"non-empty single-line publisher string"
               (lambda () (load-project temp-root)))

    ;; Installation identity is a path component across MSI/DMG/Linux formats.
    ;; Reject traversal, absolute paths, embedded separators, spaces/control
    ;; characters and switch-like names before any installer is generated.
    (for ([bad-name (in-list (list "../escape" "/tmp/escape" "a/b"
                                   "a\\\\b" "My App" "bad\nname" "bad\n" "bad\r"
                                   ".hidden" "-switch"))])
      (write-config
       (hasheq 'name bad-name
               'backend "app/backend.rkt"
               'module "backend"
               'entry "start"
               'protocol 1))
      (check-exn #rx"installer-safe ASCII slug"
                 (lambda () (load-project temp-root))))
    ;; Product display names can be localized but cannot inject new metadata
    ;; lines into .desktop, DEB/RPM, or Windows installer fields.
    (for ([key (in-list '(display-name publisher))])
      (for ([bad-value (in-list (list "bad\nExec=/bin/false" "bad\rname"
                                      "bad\tname" "bad\u0085name" "bad\u2028name" "bad\u2029name"))])
        (write-config
         (hash-set (hasheq 'name "demo"
                           'backend "app/backend.rkt"
                           'module "backend"
                           'entry "start"
                           'protocol 1)
                   key bad-value))
        (check-exn #rx"non-empty single-line"
                   (lambda () (load-project temp-root)))))
    (write-config
     (hasheq 'name "demo"
             'display-name "示例应用 ✓"
             'publisher "测试发布者"
             'backend "app/backend.rkt"
             'module "backend"
             'entry "start"
             'protocol 1))
    (define international (load-project temp-root))
    (check-equal? (project-display-name international) "示例应用 ✓")
    (check-equal? (project-publisher international) "测试发布者")
    ;; Even direct constructors (without load-project) must reject unsafe
    ;; release identities when the installer accesses those fields.
    (define direct-root (hasheq 'name "../outside"))
    (check-exn #rx"unsafe installer project slug"
               (lambda () (project-name (rivet-project temp-root direct-root))))
    (check-exn #rx"unsafe installer display name"
               (lambda ()
                 (project-display-name
                  (rivet-project temp-root
                                 (hasheq 'name "demo" 'display-name "bad\nline")))))
    (check-exn #rx"unsafe installer publisher"
               (lambda ()
                 (project-publisher
                  (rivet-project temp-root
                                 (hasheq 'name "demo" 'publisher "bad\rline")))))

    (write-config
     (hasheq 'name "demo"
             'identifier "bad identifier"
             'backend "app/backend.rkt"
             'module "backend"
             'entry "start"
             'protocol 1))
    (check-exn exn:fail? (lambda () (load-project temp-root)))

    (write-config
     (hasheq 'name "demo"
             'macos-min-version "14"
             'backend "app/backend.rkt"
             'module "backend"
             'entry "start"
             'protocol 1))
    (check-exn exn:fail? (lambda () (load-project temp-root)))

    (write-config
     (hasheq 'name "demo"
             'windows-min-version "10.0.19041"
             'backend "app/backend.rkt"
             'module "backend"
             'entry "start"
             'protocol 1))
    (check-exn exn:fail? (lambda () (load-project temp-root)))

    (for ([bad-resources (in-list '(("../secret")
                                    ("assets/../secret")
                                    (".")
                                    (".git/private")
                                    ("dist/generated")
                                    ("assets" "ASSETS")))])
      (write-config
       (hasheq 'name "demo"
               'resources bad-resources
               'backend "app/backend.rkt"
               'module "backend"
               'entry "start"
               'protocol 1))
      (check-exn exn:fail? (lambda () (load-project temp-root))))

    (for ([bad-device-rpcs (in-list '(greet
                                      ("greet")
                                      (greet greet)
                                      (bad/name)
                                      (bad\ name)))])
      (write-config
       (hasheq 'name "demo"
               'device-rpcs bad-device-rpcs
               'backend "app/backend.rkt"
               'module "backend"
               'entry "start"
               'protocol 1))
      (check-exn exn:fail? (lambda () (load-project temp-root))))

    (for ([icon-config (in-list
                        (list (cons 'windows-icon "branding/app.png")
                              (cons 'windows-icon "../app.ico")
                              (cons 'macos-icon "branding/app.png")
                              (cons 'macos-icon ".rivet/app.icns")
                              (cons 'dmg-background "branding/app.jpg")
                              (cons 'dmg-background "/absolute/bg.png")
                              (cons 'dmg-background "dist/bg.png")
                              (cons 'windows-license "branding/license.txt")
                              (cons 'windows-installer-bitmaps "branding/banner.bmp")
                              (cons 'windows-installer-bitmaps
                                    (hasheq 'thumbnail "branding/thumb.bmp"))
                              (cons 'windows-installer-bitmaps
                                    (hasheq 'banner "branding/banner.png"))))])
      (write-config
       (hasheq 'name "demo"
               (car icon-config) (cdr icon-config)
               'backend "app/backend.rkt"
               'module "backend"
               'entry "start"
               'protocol 1))
      (check-exn exn:fail? (lambda () (load-project temp-root)))))
  (lambda ()
    (when (directory-exists? temp-root)
      (delete-directory/files temp-root))))
