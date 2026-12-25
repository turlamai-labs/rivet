#lang racket/base

;; A generated project must carry a runnable three-platform CI contract, not
;; require the user to discover and copy docs/ci.md.

(require rackunit
         racket/file
         racket/path
         racket/string
         "../../rivet-cli/doctor.rkt"
         "../../rivet-cli/scaffold.rkt")

(define root (make-temporary-file "rivet-scaffold-ci-~a" 'directory))

(dynamic-wind
  void
  (lambda ()
    (define project (create-project! "CiDemo" root))
    (define workflow (build-path project ".github" "workflows" "native.yml"))
    (check-true (file-exists? workflow))
    (define text (file->string workflow))
    (for ([needle (in-list '("windows-latest"
                             "macos-latest"
                             "macos-15"
                             "ubuntu-24.04"
                             "raco rivet doctor"
                             "raco rivet schema check rivet-schema.json"
                             "raco rivet acceptance --json"
                             "setup-embed-racket"
                             "libgtk-4-dev"
                             "upload-artifact"))])
      (check-true (string-contains? text needle) needle))
    ;; The pin is the installed release tag, or the explicit `main` fallback.
    (check-regexp-match #px"rivet\\.git#(?:v[0-9]+\\.[0-9]+\\.[0-9]+|main)"
                        text)
    (define installed (installed-rivet-release-version))
    (when installed
      (check-true (string-contains? text (string-append "rivet.git#v" installed))))
    ;; PR CI runs the version gate and the updater trust-root test on every
    ;; platform, so a drifted VERSION or a broken verifier fails before a tag.
    (check-true (string-contains? text "raco rivet check-release-version"))
    (check-true (string-contains? text "raco test tests/update-test.rkt"))
    ;; The release workflow is real, not a comment-only checklist: it fails
    ;; closed without the update signing secret and without macOS signing
    ;; credentials on a tag.
    (define release-workflow (build-path project ".github" "workflows" "release.yml"))
    (check-true (file-exists? release-workflow))
    (check-false (file-exists? (build-path project ".github" "workflows" "release.yml.example")))
    (define release-text (file->string release-workflow))
    (for ([needle (in-list '("refusing"
                             "notarytool"
                             "secrets.UPDATE_ED25519_PRIVATE_KEY_B64"
                             "raco rivet release"))])
      (check-true (string-contains? release-text needle) needle))
    ;; Rivet builds on macOS with the arm64 Racket only; an x64 Racket is
    ;; refused by `raco rivet build` even on an Apple silicon Mac. The first
    ;; architecture after the macOS job header belongs to that job.
    (check-regexp-match #px"(?s:  macos:\r?\n.*?architecture: arm64\r?\n)" text)
    ;; The family ships no Intel macOS build.
    (check-false (string-contains? release-text "macos-x64"))
    (check-false (string-contains? release-text "racket-arch"))
    (define readme (file->string (build-path project "README.md")))
    (check-true (string-contains? readme ".github/workflows/native.yml"))
    (check-true (string-contains? readme "linux-icon"))
    (check-true (string-contains? readme ".github/workflows/release.yml"))
    (check-false (string-contains? readme "release.yml.example"))
    ;; The first run must reach a launched app before the full done-check.
    ;; `acceptance --json` rebuilds the native host, so listing it before `dev`
    ;; made every new developer build twice (about two extra minutes) before
    ;; seeing the window.
    ;; Locate the fenced block that follows the heading literally.
    (define block-open (regexp-match-positions #rx"## Start here\n\n```bash\n" readme))
    (check-true (pair? block-open) "the README must have a Start here code block")
    (define block-close
      (regexp-match-positions #rx"\n```" readme (cdar block-open)))
    (check-true (pair? block-close) "the Start here code block must be closed")
    (define start-here
      (substring readme (cdar block-open) (caar block-close)))
    (check-true (string-suffix? start-here "raco rivet dev")
                "the Start here block must end by launching the app")
    (check-false (string-contains? start-here "raco rivet acceptance")
                 "the Start here block must not run the full done-check before dev")

    ;; Every generated GTK4 app must use the product's own identity. A
    ;; hard-coded default GApplication ID allows one Rivet app to steal
    ;; another app's forwarded URL/file activations on the same session bus.
    (define linux-host
      (file->string (build-path project "linux" "src" "main.cpp")))
    (check-true
     (string-contains? linux-host
                       "gtk_application_new(rivet_app::kIdentifier")
     "generated Linux host must register its own product identity")
    (check-false
     (string-contains? linux-host "dev.rivet.host")
     "generated Linux host must not share a fixed default application ID")
    (for ([part (in-list '("G_APPLICATION_HANDLES_COMMAND_LINE"
                           "G_CALLBACK(on_command_line)"
                           "g_application_command_line_get_arguments"
                           "g_state.activations.push"))])
      (check-true (string-contains? linux-host part)
                  (format "generated Linux host must retain activation path: ~a"
                          part)))

    ;; A generated project must prove behavior, not only compile.
    (define smoke (build-path project "tests" "smoke.rkt"))
    (check-true (file-exists? smoke))
    (dynamic-require smoke #f)
    (define acceptance (file->string (build-path project "rivet-acceptance.rktd")))
    (check-true (string-contains? acceptance "(kind . unit)"))
    (check-true (string-contains? acceptance "\"raco\" \"test\" \"tests/\""))
    (check-true (string-contains? acceptance "starter-smoke")))
  (lambda () (delete-directory/files root)))
