#lang racket/base

;; The update scaffold (the default for `raco rivet new`) produces a
;; compiling, fail-closed backend surface, registers its config directory as
;; an application resource, and ships the release kit around it: the trust
;; root, the signing scripts, the updater test and the real release
;; workflow. `--without-updates` drops only the update pieces.

(require json
         net/base64
         rackunit
         racket/file
         racket/path
         racket/port
         racket/string
         racket/system
         "../../rivet-cli/codegen.rkt"
         "../../rivet-cli/doctor.rkt"
         "../../rivet-cli/project.rkt"
         "../../rivet-cli/scaffold.rkt")

(define root (make-temporary-file "rivet-scaffold-updates-~a" 'directory))

(define (check-status report name status)
  (define check
    (findf (lambda (entry) (string=? (hash-ref entry 'name) name))
           (hash-ref report 'checks)))
  (check-not-false check (format "missing release check ~a" name))
  (check-equal? (hash-ref check 'status) status
                (format "~a: ~a" name (hash-ref check 'detail))))

(dynamic-wind
  void
  (lambda ()
    (define project (create-project! "UpdateDemo" root))
    (define update-module (build-path project "app" "update.rkt"))
    (define config-path (build-path project "shared" "update.rktd"))
    (check-true (file-exists? update-module))
    (check-true (file-exists? config-path))

    (define config (call-with-input-file config-path read))
    (check-equal? (hash-ref config 'feed-url) "")
    (check-equal? (hash-ref config 'public-key-base64) "")
    (check-equal? (hash-ref config 'key-id) "")

    (define project-text (file->string (build-path project "rivet.rktd")))
    (check-true (string-contains? project-text "(resources . (\"shared\"))"))

    (dynamic-require update-module #f)
    (define configured? (dynamic-require update-module 'update-configured?))
    (define update-state (dynamic-require update-module 'update-state))
    (define check! (dynamic-require update-module 'check-for-updates!))
    (check-false (configured?))
    (check-equal? (hash-ref (update-state) 'phase) "idle")
    (check-exn #rx"not configured"
               (lambda () (check!)))

    (define readme (file->string (build-path project "README.md")))
    (check-true (string-contains? readme "Online updates (generated)"))
    (check-true (string-contains? readme "MsiHandoff"))

    ;; Release kit: version file, scripts, updater test and a real workflow.
    (for ([relative (in-list '("VERSION"
                               "scripts/update-keys.sh"
                               "scripts/make-update-manifest.sh"
                               "tests/update-test.rkt"
                               ".github/workflows/release.yml"))])
      (check-true (file-exists? (build-path project relative)) relative))
    ;; The generated updater test must pass as shipped.
    (dynamic-require (build-path project "tests" "update-test.rkt") #f)
    (check-equal? (string-trim (file->string (build-path project "VERSION"))) "0.1.0")
    (check-false (file-exists? (build-path project ".github" "workflows" "release.yml.example")))
    (define release (file->string (build-path project ".github" "workflows" "release.yml")))
    (for ([needle (in-list '("secrets.UPDATE_ED25519_PRIVATE_KEY_B64"
                             "secrets.DEVELOPER_ID_P12_B64"
                             "notarytool"
                             "check-release-version"
                             "make-update-manifest.sh"
                             "refusing to release without a signed update feed"
                             "gh release create"
                             "tags: ['v*']"))])
      (check-true (string-contains? release needle) needle))
    ;; Composite actions must resolve to the repository that ships them.
    (check-true (string-contains? release "uses: turlamai-labs/rivet/.github/actions/setup-embed-racket@"))
    (check-false (regexp-match? #px"uses: turlamai/rivet/" release))
    ;; The family ships no Intel macOS build.
    (check-false (string-contains? release "macos-x64"))
    (check-false (string-contains? release "macos:x64"))
    (define keys-script (file->string (build-path project "scripts" "update-keys.sh")))
    (check-true (string-contains? keys-script "--pin-config"))
    (check-false (regexp-match? #px"cat\\s+\"?\\$KEY_PATH" keys-script))
    (define manifest-script
      (file->string (build-path project "scripts" "make-update-manifest.sh")))
    (check-true (string-contains? manifest-script "public-key-base64"))
    (check-true (string-contains? manifest-script "--public-key"))
    ;; macOS is Apple silicon only: the feed carries one macOS payload, and
    ;; the script fails when that artifact is missing.
    (check-true (string-contains? manifest-script "macos:arm64:zip:macos-arm64.zip"))
    (check-false (string-contains? manifest-script "macos-x64"))
    (check-true (string-contains? readme "## Install"))
    (check-true (string-contains? readme "SHA256SUMS"))

    ;; The release doctor: the kit is complete on a fresh project, and the
    ;; not-yet-pinned trust root skips instead of passing. Pinning a real
    ;; key without a feed URL is a partial configuration and fails.
    (define project-record (load-project project))
    (write-schema-snapshot! project-record (build-path project "rivet-schema.json"))
    (define report (release-doctor-report project-record))
    (check-status report "release kit is complete" "pass")
    (check-status report "update trust root is configured" "skip")
    (call-with-output-file config-path
      #:exists 'truncate/replace
      (lambda (out)
        (display "#hasheq((feed-url . \"\") (public-key-base64 . \"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\") (key-id . \"k\"))" out)))
    (define partial (release-doctor-report project-record))
    (check-status partial "update trust root is configured" "fail")

    (define trimmed #f)

    ;; End to end (POSIX shells only): the key script pins a real public key,
    ;; the manifest script signs stub feed artifacts, and a signing key that
    ;; does not pair with the pinned key is refused without an output file.
    (define bash (and (not (eq? (system-type 'os) 'windows))
                      (find-executable-path "bash")))
    (when bash
      (define scratch (make-temporary-file "rivet-scaffold-sign-~a" 'directory))
      (dynamic-wind
        void
        (lambda ()
          (define key (build-path scratch "key.pem"))
          (define other (build-path scratch "other.pem"))
          ;; `raco rivet update-keys --json --force` regenerates the key at
          ;; the path and prints its DER; passing --pin-config keeps the pinned
          ;; public key paired with the returned DER.
          (define (der-of pem pin?)
            (define json-text
              (with-output-to-string
                (lambda ()
                  (unless (apply system* (find-executable-path "raco") "rivet" "update-keys"
                                 "--key" (path->string pem)
                                 "--key-id" "UpdateDemo-2026-01" "--json" "--force"
                                 (if pin? (list "--pin-config" "shared/update.rktd") (list)))
                    (error "update-keys failed")))))
            (base64-decode (string->bytes/utf-8 (hash-ref (read-json (open-input-string json-text))
                                                          'private-key-der-base64))))
          (parameterize ([current-directory project])
            (unless (system* bash "scripts/update-keys.sh" (path->string key) "UpdateDemo-2026-01")
              (error "update-keys.sh failed"))
            (define pinned (call-with-input-file config-path read))
            (check-equal? (hash-ref pinned 'key-id) "UpdateDemo-2026-01")
            (check-true (regexp-match? #px"^[A-Za-z0-9+/]{43}=$" (hash-ref pinned 'public-key-base64)))
            (define dist (build-path scratch "dist"))
            (make-directory* dist)
            (for ([artifact (in-list '("macos-arm64.zip" "windows-x64.zip" "linux-x64.tar.gz"))])
              (call-with-output-file (build-path dist (format "UpdateDemo-0.1.0-~a" artifact))
                (lambda (out) (displayln "stub" out))))
            (define key.der (build-path scratch "key.der"))
            (call-with-output-file key.der #:exists 'truncate/replace
              (lambda (out) (write-bytes (der-of key #t) out)))
            (define (manifest! der)
              (putenv "GITHUB_REPOSITORY" "turlamai-labs/UpdateDemo")
              (system* bash "scripts/make-update-manifest.sh" "v0.1.0"
                      (path->string dist) (path->string der)))
            (check-true (manifest! key.der) "the paired key must sign the feed")
            (check-true (file-exists? (build-path dist "update-manifest.json")))
            (delete-file (build-path dist "update-manifest.json"))
            (define other.der (build-path scratch "other.der"))
            (call-with-output-file other.der #:exists 'truncate/replace
              (lambda (out) (write-bytes (der-of other #f) out)))
            (check-false (manifest! other.der) "a foreign key must be refused")
            (check-false (file-exists? (build-path dist "update-manifest.json")))))
        (lambda () (delete-directory/files scratch))))

    ;; Removing a kit file fails the structural check.
    (delete-file (build-path project "scripts" "update-keys.sh"))
    (set! trimmed (release-doctor-report project-record))
    (check-status trimmed "release kit is complete" "fail")

    ;; Opting out leaves only the update pieces out; the release kit stays.
    (define plain-root (make-temporary-file "rivet-scaffold-plain-~a" 'directory))
    (dynamic-wind
      void
      (lambda ()
        (define plain (create-project! "PlainDemo" plain-root #:with-updates? #f))
        (check-false (file-exists? (build-path plain "app" "update.rkt")))
        (check-false (file-exists? (build-path plain "shared" "update.rktd")))
        (check-false
         (string-contains? (file->string (build-path plain "rivet.rktd"))
                           "shared"))
        (check-true (file-exists? (build-path plain ".github" "workflows" "release.yml")))
        (check-true (file-exists? (build-path plain "VERSION")))
        (define plain-report
          (release-doctor-report (load-project plain)))
        (check-status plain-report "release kit is complete" "pass")
        (check-status plain-report "update trust root is configured" "skip"))
      (lambda () (delete-directory/files plain-root))))
  (lambda () (delete-directory/files root)))
