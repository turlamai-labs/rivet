#lang racket/base

;; Subcommand modules are loaded lazily via dynamic-require. Loading them at
;; the top level means any stale bytecode cache in a linked checkout
;; (instantiate-linklet mismatch after `git pull` moves modules) crashes raco
;; command dispatch itself with a raw linklet dump, before any Rivet code —
;; including doctor — can run or explain the fix. With lazy loading the
;; failure happens inside the handler at the bottom of this file, which
;; prints the working remedy. See issue #145.

(require json
         racket/match
         "tolerant-log.rkt"
         "usage.rkt")

(define (say fmt . args)
  (apply printf (string-append "rivet: " fmt "\n") args))

(define (die fmt . args)
  (apply eprintf (string-append "rivet: error: " fmt "\n") args)
  (exit 1))

(define (command module symbol)
  (dynamic-require (string->symbol (string-append "rivet-cli/" module)) symbol))

(define (current-project!)
  (define find-project (command "project" 'find-project))
  (or (find-project)
      (error 'rivet "no rivet.rktd found in this directory or its parents")))

(define (usage)
  (displayln (usage-text)))

(define (create-and-report! name with-updates?)
  (define create-project! (command "scaffold" 'create-project!))
  (define root (create-project! name #:with-updates? with-updates?))
  (say "created ~a" root)
  (displayln "")
  (displayln "Next:")
  (displayln (format "  cd ~a" name))
  (displayln "  raco rivet doctor")
  (displayln "  raco rivet dev")
  (displayln "")
  (displayln "The generated README.md points to the backend and native UI files to edit.")
  (when with-updates?
    (displayln "Release infrastructure is generated: run scripts/update-keys.sh, then set the")
    (displayln "UPDATE_ED25519_PRIVATE_KEY_B64 repository secret before the first v* tag."))
  (displayln "Guide: https://github.com/turlamai-labs/rivet/blob/main/docs/getting-started.md")
  (displayln "中文教程: https://github.com/turlamai-labs/rivet/blob/main/docs/getting-started.zh-CN.md"))

(define (main)
  (define args (vector->list (current-command-line-arguments)))
  (match args
    [(or '() (list "help") (list "--help") (list "-h"))
     (usage)]
    [(or (list "version") (list "--version") (list "-V"))
     (displayln (rivet-version-line))]
    [(list "new" name) (create-and-report! name #t)]
    [(list "new" name "--with-updates") (create-and-report! name #t)]
    [(list "new" name "--without-updates") (create-and-report! name #f)]
    [(list "doctor")
     (define run-doctor (command "doctor" 'run-doctor))
     (exit (run-doctor))]
    [(list "doctor" "--json")
     (define run-doctor (command "doctor" 'run-doctor))
     (exit (run-doctor #:json? #t))]
    [(list "doctor" "--release")
     (define run-release-doctor (command "doctor" 'run-release-doctor))
     (exit (run-release-doctor))]
    [(list "entitlements" "--json")
     (define run-entitlements (command "entitlements" 'run-entitlements-command))
     (exit (run-entitlements 'json))]
    [(list "entitlements" "--plist")
     (define run-entitlements (command "entitlements" 'run-entitlements-command))
     (exit (run-entitlements 'plist))]
    [(list "entitlements" "--dev-overlay" "--plist")
     (define run-entitlements (command "entitlements" 'run-entitlements-command))
     (exit (run-entitlements 'dev-overlay))]
    [(list "entitlements" "--check" entitlements-app)
     (define run-entitlements (command "entitlements" 'run-entitlements-command))
     (exit (run-entitlements 'check entitlements-app))]
    [(list "entitlements" "--check-overlay" entitlements-app)
     (define run-entitlements (command "entitlements" 'run-entitlements-command))
     (exit (run-entitlements 'check-overlay entitlements-app))]
    [(list "inspect")
     (define run-inspect (command "inspect" 'run-inspect))
     (exit (run-inspect (current-project!)))]
    [(list "inspect" "--json")
     (define run-inspect (command "inspect" 'run-inspect))
     (exit (run-inspect (current-project!) #:json? #t))]
    [(cons "support-bundle" support-args)
     (define run-support-bundle (command "support" 'run-support-bundle))
     (exit (run-support-bundle support-args))]
    [(cons "acceptance" acceptance-args)
     (define run-acceptance-command
       (command "acceptance" 'run-acceptance-command))
     (exit (run-acceptance-command (current-project!) acceptance-args))]
    [(cons "matrix" matrix-args)
     ;; Matrix aggregation consumes report artifacts, not a project checkout,
     ;; so it runs anywhere: on an editing host far from the platform legs it
     ;; is judging (issue #287).
     (define run-matrix-command (command "matrix" 'run-matrix-command))
     (exit (run-matrix-command matrix-args))]
    [(cons "verify-remote" verify-remote-args)
     ;; Remote orchestration triggers the platform legs and pulls their
     ;; archived reports into the matrix from one editing host (issue #287).
     (define run-verify-remote-command
       (command "verify-remote" 'run-verify-remote-command))
     (exit (run-verify-remote-command verify-remote-args))]
    [(list "schema" "--json")
     (define schema-snapshot (command "codegen" 'schema-snapshot))
     (write-json (schema-snapshot (current-project!)))
     (newline)]
    [(list "schema" "--output" output)
     (define write-schema-snapshot! (command "codegen" 'write-schema-snapshot!))
     (define destination
       (write-schema-snapshot! (current-project!) output))
     (say "wrote schema baseline ~a" destination)]
    [(or (list "schema" "check" baseline)
         (list "schema" "check" baseline "--json"))
     (define check-schema-compatibility! (command "codegen" 'check-schema-compatibility!))
     (define report
       (check-schema-compatibility! (current-project!) baseline))
     (define json? (equal? args (list "schema" "check" baseline "--json")))
     (if json?
         (begin (write-json report)
                (newline))
         (begin
           (if (hash-ref report 'compatible)
               (say "schema is backward compatible with ~a" baseline)
               (begin
                 (say "schema has ~a breaking change~a compared with ~a"
                      (length (hash-ref report 'breaking-changes))
                      (if (= (length (hash-ref report 'breaking-changes)) 1) "" "s")
                      baseline)
                 (for ([item (in-list (hash-ref report 'breaking-changes))])
                   (printf "  - ~a\n" (hash-ref item 'message)))))
           (unless (null? (hash-ref report 'compatible-additions))
             (say "compatible additions: ~a"
                  (length (hash-ref report 'compatible-additions))))))
     (unless (hash-ref report 'compatible) (exit 1))]
    [(list "clean")
     (define clean-project! (command "clean" 'clean-project!))
     (define removed (clean-project! (current-project!)))
     (if (null? removed)
         (say "project is already clean")
         (begin
           (say "removed ~a generated path~a"
                (length removed)
                (if (= (length removed) 1) "" "s"))
           (for ([path (in-list removed)])
             (printf "  ~a\n" path))))]
    [(list "generate")
     (define generate-clients! (command "codegen" 'generate-clients!))
     (define client-outputs (command "codegen" 'client-outputs))
     (define project (current-project!))
     (define outputs (car (client-outputs project)))
     (generate-clients! project)
     (define kotlin? (for/or ([pair (in-list outputs)])
                       (regexp-match? #rx"[.]kt$" (path->string (car pair)))))
     (say (if kotlin?
              "generated Swift, C++, and Kotlin clients"
              "generated Swift and C++ clients (no companion API: no Kotlin client)"))]
    [(list "generate" "--check" "--json")
     (define check-generated-clients (command "codegen" 'check-generated-clients))
     (define check-report->json (command "codegen" 'check-report->json))
     (define report
       (check-report->json (check-generated-clients (current-project!))))
     (write-json report)
     (newline)
     (unless (hash-ref report 'fresh?) (exit 1))]
    [(list "generate" "--check")
     ;; CI freshness gate: regenerate in memory and compare with the tree,
     ;; so hand-edited generated files or stale version stamps cannot merge.
     (define check-generated-clients (command "codegen" 'check-generated-clients))
     (define result (check-generated-clients (current-project!)))
     (define stale (hash-ref result 'stale))
     (define missing (hash-ref result 'missing))
     (for ([path (in-list stale)])
       (say "stale: ~a (differs from a fresh regeneration)" path))
     (for ([path (in-list missing)])
       (say "missing: ~a" path))
     (if (and (null? stale) (null? missing))
         (say "generated clients are fresh")
         (begin
           (say "run `raco rivet generate` to refresh the generated files")
           (exit 1)))]
    [(list "build")
     (define build-project! (command "build" 'build-project!))
     (define output (build-project! (current-project!)))
     (say "built ~a" output)]
    [(list "build" "--ios")
     (define build-project! (command "build" 'build-project!))
     (define output (build-project! (current-project!) #:ios? #t))
     (say "built ~a" output)]
    [(list "dev")
     (define dev-project! (command "build" 'dev-project!))
     (dev-project! (current-project!))]
    [(list "package")
     (define package-project! (command "package" 'package-project!))
     (define output (package-project! (current-project!)))
     (say "packaged and verified ~a" output)]
    [(list "package" "--skip-launch-smoke")
     (define package-project! (command "package" 'package-project!))
     (define output
       (package-project! (current-project!) #:launch-smoke? #f))
     (say "packaged and verified ~a (launch smoke skipped)" output)]
    [(or (list "package" "--production")
         (list "package" "--production" "--skip-launch-smoke")
         (list "package" "--skip-launch-smoke" "--production"))
     (define package-project! (command "package" 'package-project!))
     (define launch-smoke?
       (not (member "--skip-launch-smoke" args)))
     (define output
       (package-project! (current-project!)
                         #:production? #t
                         #:launch-smoke? launch-smoke?))
     (say "production packaged, signed, and verified ~a~a"
          output
          (if launch-smoke? "" " (launch smoke skipped)"))]
    [(cons "release" release-args)
     (define release-project! (command "release" 'release-project!))
     (define production? (not (member "--development" release-args)))
     (define updates? (not (member "--without-updates" release-args)))
     (define update-payloads
       (let loop ([remaining release-args] [payloads '()])
         (match remaining
           ['() (reverse payloads)]
           [(list* "--update-payload" spec tail)
            (loop tail (cons spec payloads))]
           [(cons _ tail) (loop tail payloads)])))
     ;; Passing #:update-payloads only when payloads exist keeps a stale
     ;; compiled release.rkt (same-second mtime can fool raco make's
     ;; freshness check) working for the default release flow.
     (define-values (installer manifest sbom notices portable-zip)
       (if (null? update-payloads)
           (release-project! (current-project!)
                             #:production? production?
                             #:updates? updates?)
           (release-project! (current-project!)
                             #:production? production?
                             #:updates? updates?
                             #:update-payloads update-payloads)))
     (say "release installer: ~a" installer)
     (say "portable zip: ~a" portable-zip)
     (when (eq? (system-type 'os) 'unix)
       (for ([fmt (in-list ((command "project" 'project-linux-formats)
                            (current-project!)))])
         (define extra
           (case fmt
             [("deb") ((command "deb" 'deb-installer-path) (current-project!))]
             [("rpm") ((command "rpm" 'rpm-installer-path) (current-project!))]
             [("appimage") ((command "appimage" 'appimage-installer-path) (current-project!))]
             [("flatpak") ((command "flatpak" 'flatpak-bundle-path) (current-project!))]))
         (say "release ~a: ~a" fmt extra)))
     (if manifest
         (say "signed update manifest: ~a" manifest)
         (say "update manifest: skipped (--without-updates)"))
     (say "SBOM: ~a" sbom)
     (say "third-party notices: ~a" notices)]
    [(cons "manifest-compose" rest)
     ;; Fold the per-platform release manifests into the one family-wide
     ;; signed manifest. Runs once on the aggregation host after every
     ;; platform leg published its own update-<channel>.json.
     (define parse-manifest-compose-arguments
       (command "manifest-compose" 'parse-manifest-compose-arguments))
     (define-values (inputs output)
       (parse-manifest-compose-arguments rest))
     (define private-key-path
       (or (getenv "RIVET_UPDATE_PRIVATE_KEY")
           (error 'rivet "RIVET_UPDATE_PRIVATE_KEY is required to sign the family manifest")))
     (define key-id
       (or (getenv "RIVET_UPDATE_KEY_ID")
           (error 'rivet "RIVET_UPDATE_KEY_ID is required to sign the family manifest")))
     (define compose-manifests! (command "manifest-compose" 'compose-manifests!))
     (define compose-output
       (compose-manifests! inputs output
                           #:private-key-path private-key-path
                           #:key-id key-id))
     (say "family update manifest: ~a" compose-output)]
    [(cons "sign-manifest" rest)
     ;; Build the release update manifest from named artifacts, sign it
     ;; with the distribution signer, and (with a public key available)
     ;; verify the written bytes before publishing. Products keep only
     ;; their asset-naming conventions.
     (define parse-sign-manifest-arguments
       (command "sign-manifest" 'parse-sign-manifest-arguments))
     (define-values (artifacts options)
       (parse-sign-manifest-arguments rest))
     (define sign-manifest! (command "sign-manifest" 'sign-manifest!))
     (define output (sign-manifest! artifacts options))
     (say "signed update manifest: ~a" output)]
    [(cons "update-keys" rest)
     (define run-update-keys-command
       (command "update-keys" 'run-update-keys-command))
     ;; The command prints its report; discard the returned path so the
     ;; module's top-level value printer cannot add a second line.
     (void (run-update-keys-command rest))]
    [(cons "check-release-version" rest)
     (define run-check-release-version-command
       (command "check-release-version" 'run-check-release-version-command))
     (void (run-check-release-version-command rest))]
    [(cons "verify-release-assets" rest)
     (define run-verify-release-assets-command
       (command "verify-release-assets" 'run-verify-release-assets-command))
     (run-verify-release-assets-command rest)]
    [(cons "apple-review" review-args)
     (define run-apple-review-command
       (command "apple-review" 'run-apple-review-command))
     (exit (run-apple-review-command review-args))]
    [(list "verify")
     (define verify-project-package! (command "verify" 'verify-project-package!))
     (define output (verify-project-package! (current-project!)))
     (say "verified ~a" output)]
    [(list "verify" "--skip-launch-smoke")
     (define verify-project-package! (command "verify" 'verify-project-package!))
     (define output
       (verify-project-package! (current-project!) #:launch-smoke? #f))
     (say "verified ~a (launch smoke skipped)" output)]
    [(or (list "verify" "--production")
         (list "verify" "--production" "--skip-launch-smoke")
         (list "verify" "--skip-launch-smoke" "--production"))
     (define verify-project-package! (command "verify" 'verify-project-package!))
     (define launch-smoke?
       (not (member "--skip-launch-smoke" args)))
     (define output
       (verify-project-package! (current-project!)
                                #:production? #t
                                #:launch-smoke? launch-smoke?))
     (say "production trust verified ~a~a"
          output
          (if launch-smoke? "" " (launch smoke skipped)"))]
    [(list "i18n")
     ;; Single-source user-visible strings (issue #242): verify parity of
     ;; shared/i18n/{zh,en}.json and regenerate the embedded host tables.
     (define generate-i18n! (command "i18n" 'generate-i18n!))
     (define-values (keys files) (apply values (generate-i18n! (current-project!))))
     (say "i18n: ~a keys across zh/en; wrote ~a embedded table~a"
          keys files (if (= files 1) "" "s"))]
    [(cons "measure" measure-args)
     ;; Report packaged-app measurements (issue #262): dist artifact sizes
     ;; against optional budgets, and the launch-survival window.
     (define run-measure (command "measure" 'run-measure))
     (run-measure measure-args)]
    [(list "compliance")
     (define generate-compliance-artifacts!
       (command "compliance" 'generate-compliance-artifacts!))
     (define-values (sbom notices)
       (generate-compliance-artifacts! (current-project!)))
     (say "license audit passed; SBOM: ~a" sbom)
     (say "third-party notices: ~a" notices)]
    [_
     (usage)
     (exit 1)]))

(define (stale-cache-remedy)
  (eprintf "rivet: this error is typical of a stale bytecode cache in a linked\n")
  (eprintf "rivet: rivet checkout after `git pull` moved modules. Fix, from the\n")
  (eprintf "rivet: rivet checkout root:\n")
  (eprintf "  find . -name compiled -type d -prune -exec rm -rf {} +\n")
  (eprintf "  raco setup rivet\n")
  (eprintf "rivet: then rerun the command. See CONTRIBUTING.md.\n"))

(with-handlers ([exn:fail?
                 (lambda (e)
                   (when (regexp-match? #rx"instantiate-linklet: mismatch"
                                        (exn-message e))
                     (stale-cache-remedy))
                   (die "~a" (exn-message e)))])
  (call-with-tolerant-logging main))
