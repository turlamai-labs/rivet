#lang racket/base

(require racket/file
         racket/list
         racket/path
         racket/string)

(provide (struct-out rivet-project)
         default-project-version
         default-project-build
         default-macos-min-version
         default-windows-min-version
         default-project-identifier
         find-project
         load-project
         project-ref
         project-path
         project-name
         project-display-name
         project-publisher
         project-version
         project-build
         project-identifier
         project-release-channel
         project-url-schemes
         project-file-associations
         project-resources
         project-device-rpcs
         project-swift-state-keys?
         project-cpp-state-keys?
         project-windows-icon
         project-macos-icon
         project-macos-localizations
         project-linux-icon
         project-dmg-background
         project-macos-resource-files
         project-windows-license
         project-windows-installer-bitmaps
         project-linux-formats
         project-linux-desktop-id
         project-flatpak-finish-args
         project-flatpak-manifest
         project-share-paths
         project-linux-binary-name
         project-cli-entries
         cli-entry-name
         cli-entry-module
         cli-entry-smoke-arguments
         cli-entry-file-name
         project-macos-min-version
         project-windows-min-version)

(struct rivet-project (root config) #:transparent)

(define config-name "rivet.rktd")
(define default-project-version "0.1.0")
(define default-project-build 1)
(define default-macos-min-version "14.0")
(define default-windows-min-version "10.0.19041.0")

(define (default-project-identifier name)
  (string-append
   "dev.rivet."
   (regexp-replace* #px"[^a-z0-9.-]"
                    (string-downcase name)
                    "-")))

;; Installer paths, .desktop entries, MSI identities and package metadata
;; all consume name/display-name/publisher. Validate before writing any output.
;; The internal slug is ASCII and contains no separators or shell/metacharacter
;; ambiguity; human-facing labels may use Unicode but not control/newline chars.
(define (installer-safe-slug? value)
  ;; An end-of-line regex anchor can accept a terminal newline: reject all
  ;; control/line separators as well as enforcing the ASCII slug shape.
  (and (single-line-package-label? value)
       (regexp-match? #px"^[A-Za-z0-9][A-Za-z0-9._-]*$" value)))

(define (single-line-package-label? value)
  (and (string? value)
       (positive? (string-length value))
       (for/and ([ch (in-string value)])
         (define code (char->integer ch))
         (and (>= code 32)
              (not (= code 127))
              (not (member code '(#x85 #x2028 #x2029)))))))

(define (macos-version-string? value)
  (and (string? value)
       (regexp-match? #px"^[0-9]+\\.[0-9]+(?:\\.[0-9]+)?$" value)))

(define (windows-version-string? value)
  (and (string? value)
       (regexp-match? #px"^[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+$" value)))

(define generated-root-names '(".git" ".rivet" "build" "dist"))

(define (safe-project-relative-path-string? value)
  (and (string? value)
       (positive? (string-length value))
       (let* ([path (string->path value)]
              [parts (explode-path path)])
         (and (relative-path? path)
              (pair? parts)
              (andmap path? parts)
              (not (member (string-downcase
                            (path->string (car parts)))
                           generated-root-names))))))

(define (path-string-has-extension? value extension)
  (and (safe-project-relative-path-string? value)
       (let ([suffix (path-get-extension (string->path value))])
         (and suffix
              (string-ci=? (bytes->string/utf-8 suffix) extension)))))

;; Declared agent command-line entries (see the `cli-entry` validation below).
;; `name` defaults to the project name; `smoke-arguments` defaults to a
;; single `version` argument, which the packaged executable must accept with
;; exit code 0 before `raco rivet verify` passes.
(define (cli-entry-name item [default-name #f])
  (hash-ref item 'name (lambda () default-name)))

(define (cli-entry-module item)
  (hash-ref item 'module))

(define (cli-entry-smoke-arguments item)
  (hash-ref item 'smoke-arguments (lambda () '("version"))))

;; The staged / installed file name: `.exe` on Windows, bare elsewhere.
(define (cli-entry-file-name item [default-name #f])
  (string-append (cli-entry-name item default-name)
                 (if (eq? (system-type 'os) 'windows) ".exe" "")))

(define (validate-config path value)
  (define (required key predicate description)
    (define item
      (hash-ref value key
                (lambda ()
                  (raise-arguments-error 'load-project
                                         "missing required project setting"
                                         "path" path
                                         "setting" key))))
    (unless (predicate item)
      (raise-arguments-error 'load-project
                             "invalid project setting"
                             "path" path
                             "setting" key
                             "expected" description
                             "value" item))
    item)

  (define (optional key predicate description)
    (when (hash-has-key? value key)
      (define item (hash-ref value key))
      (unless (predicate item)
        (raise-arguments-error 'load-project
                               "invalid project setting"
                               "path" path
                               "setting" key
                               "expected" description
                               "value" item))))

  (define non-empty-string?
    (lambda (v) (and (string? v) (positive? (string-length v)))))

  (required 'name installer-safe-slug?
            "installer-safe ASCII slug (letters/digits first, then letters/digits/._-)")
  (define backend
    (required 'backend
              (lambda (v)
                (and (string? v)
                     (positive? (string-length v))
                     (relative-path? (string->path v))))
              "non-empty relative path string"))
  (void backend)
  (required 'module non-empty-string? "non-empty string")
  (required 'entry non-empty-string? "non-empty string")
  (define protocol
    (required 'protocol exact-integer? "integer"))
  (unless (= protocol 1)
    (raise-arguments-error 'load-project
                           "unsupported Rivet project protocol"
                           "path" path
                           "configured" protocol
                           "supported" 1))

  ;; Release/platform metadata is optional for compatibility with 0.1
  ;; projects. New projects include it so build and packaging consume one
  ;; project-level source of truth instead of native-template literals.
  (optional 'version non-empty-string? "non-empty version string")
  (optional 'build
            (lambda (v)
              (and (exact-integer? v)
                   (positive? v)
                   (<= v #x7fffffffffffffff)))
            "positive signed 64-bit integer")
  (optional 'display-name single-line-package-label?
            "non-empty single-line display name without control characters")
  (optional 'publisher single-line-package-label?
            "non-empty single-line publisher string without control characters")
  (optional 'identifier
            (lambda (v)
              (and (string? v)
                   (regexp-match? #px"^[A-Za-z0-9][A-Za-z0-9.-]*$" v)))
            "bundle/application identifier containing letters, digits, '.' or '-'")
  (optional 'macos-min-version
            macos-version-string?
            "macOS version with two or three numeric components, for example 14.0")
  (optional 'windows-min-version
            windows-version-string?
            "Windows version with four numeric components, for example 10.0.19041.0")
  (optional 'release-channel
            (lambda (v) (memq v '(stable beta dev)))
            "one of stable, beta, or dev")
  (optional 'url-schemes
            (lambda (v)
              (and (list? v)
                   (andmap (lambda (item)
                             (and (string? item)
                                  (regexp-match? #px"^[A-Za-z][A-Za-z0-9+.-]*$" item)))
                           v)))
            "list of RFC 3986 URL scheme strings")
  (optional 'file-associations
            (lambda (v)
              (and (list? v)
                   (andmap
                    (lambda (item)
                      (and (hash? item)
                           (string? (hash-ref item 'extension #f))
                           (regexp-match? #px"^\\.[A-Za-z0-9][A-Za-z0-9._-]*$"
                                          (hash-ref item 'extension))))
                    v)))
            "list of hashes containing an extension such as .rivet")
  (optional 'resources
            (lambda (v)
              (and (list? v)
                   (andmap safe-project-relative-path-string? v)
                   (= (length v) (length (remove-duplicates v string-ci=?)))))
            "list of unique project-relative file or directory paths outside .git, .rivet, build, and dist")
  (optional 'swift-state-keys boolean? "boolean")
  (optional 'cpp-state-keys boolean? "boolean")
  (optional 'device-rpcs
            (lambda (v)
              (and (list? v)
                   (andmap
                    (lambda (name)
                      (and (symbol? name)
                           (let ([raw (symbol->string name)])
                             (and (positive? (string-length raw))
                                  (<= (bytes-length (string->bytes/utf-8 raw)) 124)
                                  (regexp-match? #px"^[A-Za-z0-9._-]+$" raw)))))
                    v)
                   (= (length v) (length (remove-duplicates v eq?)))))
            "unique RPC symbols whose names contain only letters, digits, '.', '-', or '_' and fit a device route")
  (optional 'windows-icon
            (lambda (v) (path-string-has-extension? v ".ico"))
            "project-relative .ico path")
  (optional 'macos-icon
            (lambda (v) (path-string-has-extension? v ".icns"))
            "project-relative .icns path")
  (optional 'macos-localizations
            (lambda (v)
              (define valid-language?
                (lambda (item)
                  (and (string? item)
                       (regexp-match? #px"^[A-Za-z]{1,8}(-[A-Za-z0-9]{1,8})*$"
                                      item))))
              (and (list? v)
                   (not (null? v))
                   (andmap valid-language? v)
                   (= (length v) (length (remove-duplicates v)))))
            "BCP 47 language identifiers that already ship in-app, e.g. (macos-localizations \"zh-Hans\" \"en\")")
  (optional 'dmg-background
            (lambda (v) (path-string-has-extension? v ".png"))
            "project-relative .png path")
  (optional 'windows-license
            (lambda (v) (path-string-has-extension? v ".rtf"))
            "project-relative .rtf path")
  (optional 'windows-installer-bitmaps
            (lambda (v)
              (and (hash? v)
                   (for/and ([(key item) (in-hash v)])
                     (and (memq key '(banner dialog))
                          (path-string-has-extension? item ".bmp")))))
            "hash whose optional banner and dialog values are project-relative .bmp paths")
  (optional 'macos-resource-files
            (lambda (v)
              (define relative-file?
                (lambda (item)
                  (and (string? item)
                       (not (string=? item ""))
                       (not (string-prefix? item "/"))
                       (not (regexp-match? #rx"(^|/)\\.\\." item)))))
              (and (list? v)
                   (not (null? v))
                   (andmap relative-file? v)
                   (= (length v) (length (remove-duplicates v)))))
            "unique project-relative file paths copied to the macOS bundle's Contents/Resources root")

  (optional 'linux-icon
            (lambda (v) (path-string-has-extension? v ".png"))
            "project-relative .png path")
  ;; The installed .desktop file basename is a portal identity on GNOME.
  ;; Override the legacy product-name basename with a stable reverse-DNS id
  ;; when an application uses GlobalShortcuts on Wayland. Keep the historical
  ;; default for compatibility with existing Rivet native installers.
  (optional 'linux-desktop-id
            (lambda (v)
              (and (string? v)
                   (regexp-match?
                    #px"^[A-Za-z][A-Za-z0-9_-]*(?:[.][A-Za-z][A-Za-z0-9_-]*)+$"
                    v)))
            "reverse-DNS desktop file ID, for example org.example.MyApp")
  (optional 'linux-formats
            (lambda (v)
              (and (list? v)
                   (andmap (lambda (item)
                             (member item '("deb" "rpm" "appimage" "flatpak")))
                           v)))
            "subset of (\"deb\" \"rpm\" \"appimage\" \"flatpak\") selecting native Linux installer formats; AppImage becomes the signed update payload when enabled")
  ;; Flatpak's sandbox surface is a product security decision, so Rivet never
  ;; supplies default permissions: a project that enables the format must
  ;; declare them (an explicit empty list is allowed).
  (optional 'flatpak-finish-args
            (lambda (v)
              (and (list? v)
                   (andmap (lambda (item)
                             (and (string? item)
                                  (string-prefix? item "--")
                                  (not (regexp-match? #rx"[\r\n]" item))))
                           v)))
            "list of Flatpak sandbox permissions such as \"--socket=x11\"")
  (optional 'flatpak-manifest
            (lambda (v)
              (or (path-string-has-extension? v ".yml")
                  (path-string-has-extension? v ".yaml")))
            "project-relative Flatpak manifest override used verbatim")
  (optional 'linux-binary-name
            (lambda (v)
              (and (string? v)
                   (positive? (string-length v))
                   (regexp-match? #px"^[A-Za-z0-9][A-Za-z0-9._-]*$" v)))
            "executable file name such as \"fulcrum\" (letters, digits, '.', '_', '-')")
  ;; Agent command-line entries shipped next to the desktop host. Each entry
  ;; names a project-relative Racket module whose `raco exe` build becomes
  ;; `<name>` (default: the project name) in the package root, so scripts and
  ;; agents call the product without a source checkout or a Racket install.
  (optional 'cli-entry
            (lambda (v)
              (and (list? v)
                   (andmap (lambda (item)
                             (and (hash? item)
                                  (path-string-has-extension?
                                   (hash-ref item 'module #f) ".rkt")
                                  (let ([name (hash-ref item 'name #f)])
                                    (or (not name)
                                        (and (string? name)
                                             (regexp-match? #px"^[A-Za-z0-9][A-Za-z0-9._-]*$" name))))
                                  (let ([smoke (hash-ref item 'smoke-arguments #f)])
                                    (or (not smoke)
                                        (and (list? smoke)
                                             (andmap string? smoke))))))
                           v)
                   (= (length v) (length (remove-duplicates v)))
                   ;; Nameless entries all default to the project name, so they
                   ;; collide with each other just like explicit duplicates.
                   (let ([names (map (lambda (item) (cli-entry-name item "project-name")) v)])
                     (= (length names) (length (remove-duplicates names string-ci=?))))))
            "list of unique hashes with a project-relative .rkt module, an optional executable name (letters, digits, '.', '_', '-') and optional smoke-arguments strings")
  ;; Paths a product reads from a shared or mapped location. `raco rivet
  ;; doctor` reports each mapped drive's redirector status, so a product does
  ;; not discover a dead department share only when its RPC loop stalls.
  (optional 'share-paths
            (lambda (v)
              (and (list? v)
                   (andmap (lambda (item)
                             (and (string? item)
                                  (positive? (string-length item))
                                  (not (regexp-match? #rx"[\r\n]" item))))
                           v)))
            "list of absolute or project-relative paths on shared or mapped storage")
  value)

(define (load-config path)
  (define value
    (call-with-input-file path
      (lambda (in) (read in))))
  (unless (hash? value)
    (raise-arguments-error 'load-project
                           "rivet.rktd must contain a hash"
                           "path" path
                           "value" value))
  (validate-config path value))

(define (load-project root)
  (define complete (simplify-path (path->complete-path root) #t))
  (define config-path (build-path complete config-name))
  (unless (file-exists? config-path)
    (raise-arguments-error 'load-project
                           "not a Rivet project (rivet.rktd is missing)"
                           "directory" complete))
  (rivet-project complete (load-config config-path)))

(define (find-project [start (current-directory)])
  (let loop ([dir (simplify-path (path->complete-path start) #t)])
    (define config-path (build-path dir config-name))
    (cond
      [(file-exists? config-path) (load-project dir)]
      [else
       (define parent (simplify-path (build-path dir 'up) #t))
       (and (not (equal? parent dir))
            (loop parent))])))

(define (project-ref project key [failure-thunk #f])
  (hash-ref (rivet-project-config project)
            key
            (or failure-thunk
                (lambda ()
                  (raise-arguments-error
                   'project-ref
                   "missing required Rivet project setting"
                   "key" key
                   "project" (rivet-project-root project))))))

(define (project-path project . pieces)
  (apply build-path (rivet-project-root project) pieces))

(define (project-name project)
  (define value (project-ref project 'name))
  ;; Direct rivet-project constructors must not bypass load-project validation.
  (unless (installer-safe-slug? value)
    (raise-arguments-error 'project-name "unsafe installer project slug"
                           "name" value))
  value)

(define (project-display-name project)
  (define value
    (project-ref project 'display-name (lambda () (project-name project))))
  (unless (single-line-package-label? value)
    (raise-arguments-error 'project-display-name
                           "unsafe installer display name" "display-name" value))
  value)

(define (project-publisher project)
  (define value
    (project-ref project 'publisher (lambda () (project-display-name project))))
  (unless (single-line-package-label? value)
    (raise-arguments-error 'project-publisher
                           "unsafe installer publisher" "publisher" value))
  value)

(define (project-version project)
  (project-ref project
               'version
               (lambda () default-project-version)))

(define (project-build project)
  (project-ref project
               'build
               (lambda () default-project-build)))

(define (project-identifier project)
  (project-ref project
               'identifier
               (lambda () (default-project-identifier (project-name project)))))

(define (project-release-channel project)
  (project-ref project 'release-channel (lambda () 'stable)))

(define (project-url-schemes project)
  (project-ref project 'url-schemes (lambda () '())))

(define (project-file-associations project)
  (project-ref project 'file-associations (lambda () '())))

(define (project-resources project)
  (project-ref project 'resources (lambda () '())))

(define (project-cpp-state-keys? project)
  (define value (project-ref project 'cpp-state-keys (lambda () #f)))
  (unless (boolean? value)
    (raise-argument-error 'project-cpp-state-keys? "boolean?" value))
  value)

(define (project-swift-state-keys? project)
  (define value (project-ref project 'swift-state-keys (lambda () #f)))
  (unless (boolean? value)
    (raise-arguments-error 'project-swift-state-keys? "expected boolean" "value" value))
  value)

(define (project-device-rpcs project)
  (project-ref project 'device-rpcs (lambda () '())))

(define (project-windows-icon project)
  (project-ref project 'windows-icon (lambda () #f)))

(define (project-macos-icon project)
  (project-ref project 'macos-icon (lambda () #f)))

;; Languages the application itself already localizes. Declaring them makes
;; AppKit localize the system-provided chrome (About/Quit menus, standard
;; alerts) into the user's language instead of the development region's.
(define (project-macos-localizations project)
  (project-ref project 'macos-localizations (lambda () '())))

;; The branded DMG layout switches on this key; projects without it keep the
;; plain single-folder image.
(define (project-dmg-background project)
  (project-ref project 'dmg-background (lambda () #f)))

;; Extra files copied verbatim into the macOS bundle's Contents/Resources
;; root (staged before signing, like every other bundle input). The
;; motivating consumer is InternetAccessPolicy.plist — Little Snitch-class
;; firewalls surface it to the user as the app's network policy.
(define (project-macos-resource-files project)
  (project-ref project 'macos-resource-files (lambda () '())))

;; The MSI license page shows this RTF verbatim. Projects that do not
;; configure one get their repository LICENSE text rendered into RTF.
(define (project-windows-license project)
  (project-ref project 'windows-license (lambda () #f)))

(define (project-windows-installer-bitmaps project)
  (project-ref project 'windows-installer-bitmaps (lambda () (hasheq))))

(define (project-linux-icon project)
  (project-ref project 'linux-icon (lambda () #f)))

(define (project-linux-formats project)
  (project-ref project 'linux-formats (lambda () '("deb" "rpm" "appimage"))))

(define (project-share-paths project)
  (project-ref project 'share-paths (lambda () '())))

(define (project-flatpak-finish-args project)
  (project-ref project 'flatpak-finish-args (lambda () #f)))

(define (project-flatpak-manifest project)
  (project-ref project 'flatpak-manifest (lambda () #f)))

(define (project-linux-desktop-id project)
  (project-ref project 'linux-desktop-id (lambda () (project-name project))))

;; The staged Linux executable name. Defaults to the scaffold binary name
;; so existing projects build unchanged; apps that want the product name
;; on disk set it in rivet.rktd and it flows through build, package,
;; verify, and the launch smoke.
(define (project-linux-binary-name project)
  (project-ref project 'linux-binary-name (lambda () "RivetHost")))

;; The declared agent command-line entries, with the project name applied as
;; the default executable name. Projects without `cli-entry` build unchanged.
(define (project-cli-entries project)
  (for/list ([item (in-list (project-ref project 'cli-entry (lambda () '())))])
    (hash 'name (cli-entry-name item (project-name project))
          'module (cli-entry-module item)
          'smoke-arguments (cli-entry-smoke-arguments item))))

(define (project-macos-min-version project)
  (project-ref project
               'macos-min-version
               (lambda () default-macos-min-version)))

(define (project-windows-min-version project)
  (project-ref project
               'windows-min-version
               (lambda () default-windows-min-version)))
