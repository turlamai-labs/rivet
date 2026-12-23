#lang racket/base

;; Agent command-line entries: `build-cli-entries!` turns each declared
;; module into a standalone executable in the stage root via `raco exe`, and
;; the output must run from the stage without a Racket installation on PATH.
;; Only the Windows package layout ships entries today; other platforms must
;; fail the build loudly instead of dropping the entry from the distributable.

(require racket/file
         racket/path
         racket/port
         racket/string
         racket/system
         rackunit
         "../../rivet-cli/project.rkt"
         (submod "../../rivet-cli/build.rkt" test-support))

(define temp-root (make-temporary-file "rivet-cli-entry-~a" 'directory))
(define stage (build-path temp-root "stage"))
(make-directory* stage)
(call-with-output-file (build-path temp-root "cli.rkt")
  #:exists 'truncate/replace
  (lambda (out)
    (display
     "#lang racket/base\n;; Stand-in for a product CLI: accepts any arguments and exits 0.\n(module+ main (displayln \"{\\\"status\\\":\\\"ok\\\"}\"))\n"
     out)))

(define project
  (rivet-project temp-root
                 (hasheq 'name "smoke"
                         'cli-entry (list (hasheq 'module "cli.rkt"))
                         'backend "app/backend.rkt"
                         'module "backend"
                         'entry "start"
                         'protocol 1)))

(dynamic-wind
  void
  (lambda ()
    (cond
      [(eq? (system-type 'os) 'windows)
       (define outputs (build-cli-entries! project stage))
       (check-equal? (map file-name-from-path outputs) (list (string->path "smoke.exe")))
       (define executable (build-path stage "smoke.exe"))
       (check-true (file-exists? executable) "raco exe must place the entry in the stage root")
       ;; The packaged executable may not depend on a developer-machine Racket:
       ;; run it with every Racket directory removed from PATH.
       (define clean-path
         (string-join
          (for/list ([dir (in-list (string-split (getenv "PATH") ";"))]
                     #:unless (regexp-match? #rx"(?i:racket)" dir))
            dir)
          ";"))
       (define output
         (with-output-to-string
           (lambda ()
             (parameterize ([current-directory stage])
               (putenv "PATH" clean-path)
               (check-true (system* (path->string executable) "version")
                           "the packaged entry must accept its default smoke arguments")))))
       (check-equal? output "{\"status\":\"ok\"}\n")]
      [else
       (check-exn #rx"cli-entry packaging currently supports Windows packages only"
                  (lambda () (build-cli-entries! project stage)))
       (check-equal? (directory-list stage) '())]))
  (lambda ()
    (when (directory-exists? temp-root)
      (delete-directory/files temp-root))))
