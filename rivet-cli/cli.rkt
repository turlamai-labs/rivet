#lang racket/base

;; The agent CLI ships inside the application package as a standalone program
;; named <name>-cli, declared once in rivet.rktd as `cli`. The desktop host
;; embeds its Racket runtime as static data and exposes no Racket installation
;; the CLI could borrow, so the CLI carries its own: `raco exe` builds the
;; launcher, `raco distribute` patches a private runtime next to it, and the
;; whole tree moves into the package.
;;
;;   Windows  <package>/<name>-cli/<name>-cli.exe  + <package>/<name>-cli/lib/
;;   Linux    <package>/<name>-cli/bin/<name>-cli  + <package>/<name>-cli/lib/
;;   macOS    <name>.app/Contents/MacOS/<name>-cli + <name>.app/Contents/lib/
;;
;; The launcher finds its runtime through a path relative to its own location
;; (lib/ beside it on Windows, ../lib on Unix and macOS), which is why the
;; layout above is fixed instead of flattened.

(require racket/file
         racket/path
         racket/string
         racket/system
         "project.rkt"
         "racket-executable.rkt")

(provide cli-executable-name
         cli-file-name
         cli-directory-name
         build-cli-distribution!
         place-cli!
         packaged-cli-path
         packaged-cli-relative-path
         mark-cli-executable!
         write-cli-wrapper!
         verify-cli!)

;; The program name every installer, wrapper, and verification step uses.
(define (cli-executable-name project)
  (string-append (project-name project) "-cli"))

;; The launcher file name on the current platform.
(define (cli-file-name project)
  (define name (cli-executable-name project))
  (if (eq? (system-type 'os) 'windows)
      (string-append name ".exe")
      name))

;; Directory that holds the CLI tree inside a Windows or Linux package.
(define (cli-directory-name project)
  (cli-executable-name project))

;; raco distribute has placed the launcher at the top level on Windows and
;; under bin/ on Unix; locate it instead of assuming a version's layout.
(define (find-distributed-cli distribution file-name)
  (define candidates
    (list (build-path distribution file-name)
          (build-path distribution "bin" file-name)))
  (or (findf file-exists? candidates)
      (error 'package-project!
             "distributed CLI executable not found under ~a"
             distribution)))

;; Copy a file or directory tree. Directories are merged into an existing
;; destination (the macOS bundle and the AppImage lib dir may already have one).
(define (copy-entry! source destination)
  (cond
    [(directory-exists? source)
     (make-directory* destination)
     (for ([entry (in-list (directory-list source))])
       (copy-entry! (build-path source entry) (build-path destination entry)))]
    [else
     (make-directory* (path-only destination))
     (copy-file source destination #t)]))

;; Build the declared CLI into a fresh distribution tree and return the tree.
;; The caller places it and deletes it. The launcher is read-only after
;; `raco exe`; distribute rewrites its copy, so the write bit is restored.
(define (build-cli-distribution! project)
  (define entry (project-cli project))
  (unless entry
    (error 'build-cli-distribution! "the project declares no `cli` entry"))
  (unless (file-exists? entry)
    (error 'package-project!
           "the declared `cli` entry does not exist"
           "cli" entry))
  (define raco (resolve-raco-executable))
  (define work (make-temporary-file "rivet-cli-~a" 'directory))
  (define built (build-path work (cli-file-name project)))
  (unless (zero? (system*/exit-code raco "exe" "-o"
                                    (path->string built)
                                    (path->string entry)))
    (error 'package-project! "raco exe failed for the CLI entry ~a" entry))
  (file-or-directory-permissions
   built
   (bitwise-ior (file-or-directory-permissions built 'bits) user-write-bit))
  (define distribution (build-path work "distribution"))
  (unless (zero? (system*/exit-code raco "distribute"
                                    (path->string distribution)
                                    (path->string built)))
    (error 'package-project! "raco distribute failed for the CLI entry ~a" entry))
  distribution)

;; Move a built CLI distribution into the package and return the launcher.
;;
;; `root` is the package directory on Windows and Linux, and the .app's
;; Contents directory on macOS: the launcher joins the app executable in
;; MacOS/, its runtime goes to lib/ where the launcher's ../lib rpath points.
;; Linux is normalized to <name>-cli/bin + <name>-cli/lib regardless of how
;; the launcher was laid out, so installers and the Flatpak manifest can name
;; the program without probing the tree. Callers delete the distribution.
(define (place-cli! project distribution root)
  (define file-name (cli-file-name project))
  (define launcher (find-distributed-cli distribution file-name))
  ;; Everything except the launcher belongs to the runtime tree.
  (define (copy-runtime! home)
    (for ([entry (in-list (directory-list distribution))]
          #:unless (or (equal? (path->string entry) file-name)
                       (equal? (path->string entry) "bin")))
      (copy-entry! (build-path distribution entry) (build-path home entry)))
    (define bin (build-path distribution "bin"))
    (when (directory-exists? bin)
      (for ([entry (in-list (directory-list bin))]
            #:unless (equal? (path->string entry) file-name))
        (copy-entry! (build-path bin entry) (build-path home "bin" entry)))))
  (cond
    [(eq? (system-type 'os) 'macosx)
     (define target (build-path root "MacOS" file-name))
     (copy-entry! launcher target)
     (mark-executable! target)
     (define lib (build-path distribution "lib"))
     (when (directory-exists? lib)
       (copy-entry! lib (build-path root "lib")))
     target]
    [else
     (define home (build-path root (cli-directory-name project)))
     (define target
       (if (eq? (system-type 'os) 'unix)
           (build-path home "bin" file-name)
           (build-path home file-name)))
     (copy-entry! launcher target)
     (when (eq? (system-type 'os) 'unix)
       ;; copy-file does not carry the executable bit.
       (mark-executable! target))
     (copy-runtime! home)
     target]))

;; Path of the shipped CLI launcher inside a finished package (.app on macOS).
(define (packaged-cli-path project package)
  (build-path package (packaged-cli-relative-path project)))

;; Launcher path relative to the package root, in slash form, so the Linux
;; installers (deb/rpm wrappers and the Flatpak /app/bin link) can name it.
(define (packaged-cli-relative-path project)
  (define file-name (cli-file-name project))
  (cond
    [(eq? (system-type 'os) 'windows)
     (string-append (cli-directory-name project) "/" file-name)]
    [(eq? (system-type 'os) 'macosx) (string-append "Contents/MacOS/" file-name)]
    [else (string-append (cli-directory-name project) "/bin/" file-name)]))

;; Launcher path relative to the package root, as path elements so it can be
;; appended to any staging root with apply build-path.
(define (packaged-cli-relative-parts project)
  (string-split (packaged-cli-relative-path project) "/"))

;; Executable bit for a staged launcher. Windows only models the read-only
;; flag, so it has nothing to set.
(define (mark-executable! path)
  (unless (eq? (system-type 'os) 'windows)
    (file-or-directory-permissions path #o755)))

;; Make the launcher executable inside a staging tree whose entries were
;; copied from the package; copy-file does not carry the executable bit.
(define (mark-cli-executable! project staging-root)
  (define launcher (apply build-path staging-root (packaged-cli-relative-parts project)))
  (unless (file-exists? launcher)
    (error 'package-project!
           "the staged installer payload does not contain the CLI launcher"
           "expected" launcher))
  (mark-executable! launcher))

;; A /usr/bin/<name>-cli wrapper: the payload lives under `install-root`
;; (/opt/<name> for deb and rpm). Arguments pass through unchanged.
(define (write-cli-wrapper! project destination install-root)
  (make-directory* (path-only destination))
  (define launcher
    (string-append (string-trim install-root #rx"/" #:left? #f) "/"
                   (packaged-cli-relative-path project)))
  (call-with-output-file destination
    #:exists 'truncate/replace
    (lambda (out)
      (display "#!/bin/sh\nexec \"" out)
      (display launcher out)
      (display "\" \"$@\"\n" out)))
  (mark-executable! destination)
  destination)

;; The shipped CLI must exist and must answer --help with exit code 0: that
;; is the contract agents rely on (docs/configuration.md, "Agent CLI").
;; Runs headless, so every platform verification runs it.
(define (verify-cli! project package)
  (define executable (packaged-cli-path project package))
  (unless (file-exists? executable)
    (error 'verify-package!
           "the project declares a CLI but the package does not contain its executable"
           "expected" executable))
  (define code (system*/exit-code (path->string executable) "--help"))
  (unless (zero? code)
    (error 'verify-package!
           "the shipped CLI did not answer --help with exit code 0"
           "executable" executable
           "exit-code" code))
  (printf "rivet: shipped CLI --help passed: ~a\n" executable))

(module+ test
  (require rackunit)

  (define fake-project (rivet-project (string->path "/nowhere") (hash 'name "Widget")))

  (check-equal? (cli-executable-name fake-project) "Widget-cli")
  (check-equal? (cli-directory-name fake-project) "Widget-cli")

  (check-equal? (packaged-cli-relative-path fake-project)
                (if (eq? (system-type 'os) 'windows)
                    "Widget-cli/Widget-cli.exe"
                    "Widget-cli/bin/Widget-cli"))

  ;; The wrapper execs the launcher relative to the payload root and passes
  ;; the caller's arguments through; a trailing slash on the root is tolerated.
  (let ([p (make-temporary-file "rivet-cli-wrapper-~a")])
    (dynamic-wind
      void
      (lambda ()
        (write-cli-wrapper! fake-project p "/opt/Widget/")
        (check-equal? (file->string p)
                      (string-append "#!/bin/sh\nexec \"/opt/Widget/"
                                     (packaged-cli-relative-path fake-project)
                                     "\" \"$@\"\n")))
      (lambda () (delete-file p)))))
