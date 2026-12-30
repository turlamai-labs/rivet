#lang racket/base

(require racket/file
         racket/format
         racket/list
         racket/path
         racket/port
         racket/string
         racket/system
         "../rivet/distribution/crypto.rkt"
         "appimage.rkt"
         "cli.rkt"
         "deb.rkt"
         "flatpak.rkt"
         "linux-package.rkt"
         "package.rkt"
         "project.rkt"
         "rpm.rkt"
         "signing-options.rkt"
         "tar.rkt")

(provide create-installer!
         attached-image-location
         detach-mounted-image!)

(define (run! who executable . arguments)
  (unless executable (error who "required executable was not found"))
  (unless (apply system* executable arguments)
    (raise-arguments-error who
                           "external command failed"
                           "executable" executable
                           "arguments" arguments)))

(define (run-sensitive! who executable description args)
  ;; Never include argv in the error: a GPG passphrase may be in it.
  (unless executable (error who "required executable was not found"))
  (unless (apply system* executable args)
    (error who "~a failed; sensitive command arguments were omitted" description)))

(define (gpg-detach-sign! artifact settings)
  (define gpg (find-executable-path "gpg"))
  (unless gpg
    (error 'create-linux-installer!
           "RIVET_LINUX_GPG_KEY is set but gpg was not found"))
  (define signature
    (string->path (string-append (path->string artifact) ".asc")))
  (when (file-exists? signature) (delete-file signature))
  (define args
    (append
     (list "--batch" "--yes" "--armor" "--detach-sign")
     (let ([homedir (linux-gpg-signing-homedir settings)])
       (if homedir (list "--homedir" homedir) '()))
     (let ([passphrase (linux-gpg-signing-passphrase settings)])
       (if passphrase
           (list "--pinentry-mode" "loopback" "--passphrase" passphrase)
           '()))
     (list "--local-user" (linux-gpg-signing-key settings)
           "--output" (path->string signature)
           (path->string artifact))))
  (run-sensitive! 'create-linux-installer! gpg
                  "Linux GPG artifact signing" args)
  signature)

(define (xml-escape value)
  (regexp-replace*
   #px"[&<>\"]" value
   (lambda (match)
     (case (string-ref match 0)
       [(#\&) "&amp;"] [(#\<) "&lt;"] [(#\>) "&gt;"] [else "&quot;"]))))

;; Every project must own its UpgradeCode or two Rivet apps would treat each
;; other as upgrades and silently replace one another. Derive a stable GUID
;; from the project identifier under a fixed Rivet installer namespace (any
;; stable GUID serves here; it is not a registered RFC namespace). The digest
;; is SHA-256 rather than the RFC 4122 v5 SHA-1 so no extra dependency is
;; pulled in; the version/variant nibbles are still set so the value is a
;; well-formed UUID everywhere GUIDs are displayed.
(define upgrade-code-namespace
  "b2a3c0de5f4e4a678b2c1d0e9f6a7b88")

(define (digest->hex digest)
  (string-append*
   (for/list ([byte (in-bytes digest)])
     (string (string-ref "0123456789abcdef" (quotient byte 16))
             (string-ref "0123456789abcdef" (remainder byte 16))))))

(define (upgrade-code-for identifier)
  (stable-guid upgrade-code-namespace identifier))

;; The machine-PATH component's KeyPath is the INSTALLFOLDER directory (the
;; CLI directory exists exactly when the installation does), so WiX cannot
;; derive an automatic Guid="*" from a file path; this explicit per-product
;; GUID keeps the component identity fixed across one product's upgrades
;; while staying distinct between products.
(define cli-path-namespace
  "c3b4d1ef6a5f4b789c3d2e1f0a7b8c99")

(define (cli-path-code-for identifier)
  (stable-guid cli-path-namespace identifier))

(define (stable-guid namespace identifier)
  (define digest
    (sha256-bytes (bytes-append (string->bytes/utf-8 namespace)
                                (string->bytes/utf-8 identifier))))
  (define hex (digest->hex digest))
  (define variant
    (string-ref "89ab" (remainder (string->number (substring hex 16 17) 16) 4)))
  (string-append (substring hex 0 8) "-" (substring hex 8 12) "-"
                 "5" (substring hex 13 16) "-"
                 (string variant) (substring hex 17 20) "-"
                 (substring hex 20 32)))

(define (wix-id prefix value)
  (string-append prefix
                 (regexp-replace* #px"[^A-Za-z0-9_.]" value "_")))

;; ---------------------------------------------------------------------------
;; MSI license page

(define default-license-notice
  "This software is distributed under the terms of its accompanying license. The complete license text ships with the application. By continuing the installation you accept those terms.")

(define (rtf-escape-char ch)
  (define code (char->integer ch))
  (case ch
    [(#\\) "\\\\"]
    [(#\{) "\\{"]
    [(#\}) "\\}"]
    [(#\newline) "\\par\n"]
    [(#\return) ""]
    [(#\tab) "\\tab "]
    [else
     (cond
       [(< code 128) (string ch)]
       ;; RTF \uN takes a signed 16-bit code unit.
       [(<= code #xFFFF)
        (format "\\u~a?" (if (>= code #x8000) (- code #x10000) code))]
       [else
        (define value (- code #x10000))
        (format "\\u~a?\\u~a?"
                (+ #xD800 (quotient value #x400))
                (+ #xDC00 (remainder value #x400)))])]))

(define (text->rtf text)
  (string-append
   "{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl{\\f0\\fswiss\\fcharset0 Segoe UI;}}\\fs18 "
   (apply string-append (map rtf-escape-char (string->list text)))
   "\\par}"))

(define (project-license-text project)
  (for/or ([name (in-list '("LICENSE" "LICENSE.txt" "COPYING" "COPYING.txt"))])
    (define candidate (project-path project name))
    (and (file-exists? candidate)
         (with-handlers ([exn:fail? (lambda (_) #f)])
           (file->string candidate)))))

;; The wizard's license page always needs an RTF: the configured file is used
;; verbatim, otherwise the repository license text renders into RTF, and a
;; project with neither gets a neutral notice. The generated file lands next
;; to product.wxs in the scratch tree, never in the project source.
(define (resolve-wix-license! project source)
  (define configured (project-windows-license project))
  (if configured
      (let ([path (project-path project configured)])
        (unless (file-exists? path)
          (raise-arguments-error 'write-wix-source!
                                 "configured windows license does not exist"
                                 "license" configured
                                 "source" path))
        path)
      (let ([generated (build-path (path-only source) "license.rtf")])
        (make-parent-directory* generated)
        (call-with-output-file generated
          #:exists 'truncate/replace
          (lambda (out)
            (display (text->rtf (or (project-license-text project)
                                    default-license-notice))
                     out)))
        generated)))

(define (write-wix-source! project package source
                           #:windows-arm64?
                           [windows-arm64?
                            (and (eq? (system-type 'os) 'windows)
                                 (case (system-type 'arch)
                                   [(aarch64 arm64) #t]
                                   [else #f]))])
  (define name (project-name project))
  (define exe-file (string-append (project-windows-exe-name project) ".exe"))
  (define install-target (string-append "[INSTALLFOLDER]" exe-file))
  (define identifier (project-identifier project))
  (define display-name (project-display-name project))
  (define publisher (project-publisher project))
  (define schemes (project-url-schemes project))
  (define associations (project-file-associations project))
  (define registrations? (or (pair? schemes) (pair? associations)))
  ;; Add/Remove Programs shows a generic tile unless the package pins an
  ;; icon; the shortcuts and the exe already carry the resource icon. The
  ;; elements must author as direct Package children: WiX drops unreferenced
  ;; fragments, so a standalone Icon/Property fragment never reaches the MSI.
  (define icon-xml
    (let* ([configured (project-windows-icon project)]
           [icon (and configured (project-path project configured))])
      (when icon
        (unless (file-exists? icon)
          (raise-arguments-error 'write-wix-source!
                                 "configured windows icon does not exist"
                                 "icon" configured
                                 "source" icon)))
      (if icon
          (format "    <Icon Id=\"RivetAppIcon.ico\" SourceFile=\"~a\" />\n    <Property Id=\"ARPPRODUCTICON\" Value=\"RivetAppIcon.ico\" />\n"
                  (xml-escape (path->string icon)))
          "")))
  (define license-path (resolve-wix-license! project source))
  (define bitmaps (project-windows-installer-bitmaps project))
  (define (bitmap-variable wix-id key)
    (define configured (hash-ref bitmaps key #f))
    (and configured
         (let ([path (project-path project configured)])
           (unless (file-exists? path)
             (raise-arguments-error 'write-wix-source!
                                    "configured windows installer bitmap does not exist"
                                    "bitmap" configured
                                    "source" path))
           (format "    <WixVariable Id=\"~a\" Value=\"~a\" />\n"
                   wix-id
                   (xml-escape (path->string path))))))
  ;; Use the short WiX minimal wizard and its Finish-page Launch checkbox.
   ;; Standard installs use Program Files without asking for a rarely changed
   ;; directory; app-specific wizard artwork still overlays the stock UI.
  ;; Honor the user's selection on first install and repair/reinstall, but not
  ;; after complete removal (REMOVE="ALL" means the target no longer exists).
  ;; NOT Installed would incorrectly suppress the repair/reinstall action.
  ;; WiX 5's Util extension has no ARM64 WixShellExec binary, so ARM64 uses a
  ;; plain Directory/ExeCommand custom action instead.
  (define launch-action
    (if windows-arm64?
        (string-append
         "    <CustomAction Id=\"LaunchApplication\" Directory=\"INSTALLFOLDER\" "
         "ExeCommand=\"" install-target "\" Execute=\"immediate\" "
         "Impersonate=\"yes\" Return=\"asyncNoWait\" />\n")
        (format (string-append
                 "    <Property Id=\"WixShellExecTarget\" Value=\"~a\" />\n"
                 "    <CustomAction Id=\"LaunchApplication\" BinaryRef=\"Wix4UtilCA_X64\" DllEntry=\"WixShellExec\" Impersonate=\"yes\" />\n")
                install-target)))
  (define installer-ui-xml
    (format (string-append
             "    <WixVariable Id=\"WixUILicenseRtf\" Value=\"~a\" />\n"
             "~a~a"
                          "    <Property Id=\"WIXUI_EXITDIALOGOPTIONALCHECKBOXTEXT\" Value=\"~a\" />\n"
             "~a"
             "    <ui:WixUI Id=\"WixUI_Minimal\" />\n"
             "    <UI>\n"
             "      <Publish Dialog=\"ExitDialog\" Control=\"Finish\" Event=\"DoAction\" Value=\"LaunchApplication\" Condition=\"WIXUI_EXITDIALOGOPTIONALCHECKBOX = 1 and NOT (REMOVE = &quot;ALL&quot;)\" Order=\"2\" />\n"
             "    </UI>\n")
            (xml-escape (path->string license-path))
            (or (bitmap-variable "WixUIBannerBmp" 'banner) "")
            (or (bitmap-variable "WixUIDialogBmp" 'dialog) "")
            (xml-escape (string-append "Launch " display-name))
            launch-action))
  ;; The shipped agent CLI lands in [INSTALLFOLDER]<name>-cli\ beside the
  ;; host. Appending that directory to the machine PATH makes `<name>-cli`
  ;; reachable from any shell; the MSI Environment table entry is
  ;; machine-scoped (System="yes", matching this package's perMachine scope)
  ;; and is removed at uninstall, like the Start Menu shortcut.
  (define cli-path-component
    (if (project-cli project)
        (format "    <Component Id=\"CliPathComponent\" Guid=\"~a\" Directory=\"INSTALLFOLDER\">\n      <Environment Id=\"RivetCliPath\" Name=\"PATH\" Value=\"[INSTALLFOLDER]~a\" Part=\"last\" Action=\"set\" System=\"yes\" />\n    </Component>\n"
                (cli-path-code-for identifier)
                (xml-escape (cli-directory-name project)))
        ""))
  (call-with-output-file source
    #:exists 'truncate/replace
    (lambda (out)
      (fprintf out
               "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<Wix xmlns=\"http://wixtoolset.org/schemas/v4/wxs\" xmlns:ui=\"http://wixtoolset.org/schemas/v4/wxs/ui\">\n  <Package Name=\"~a\" Manufacturer=\"~a\" Version=\"~a\" UpgradeCode=\"~a\" Scope=\"perMachine\">\n    <MajorUpgrade DowngradeErrorMessage=\"A newer version is already installed.\" />\n    <MediaTemplate EmbedCab=\"yes\" />\n    <Feature Id=\"Main\"><ComponentGroupRef Id=\"ProductComponents\" /><ComponentGroupRef Id=\"ShortcutComponents\" /></Feature>\n~a~a  </Package>\n  <Fragment><StandardDirectory Id=\"ProgramFiles6432Folder\"><Directory Id=\"INSTALLFOLDER\" Name=\"~a\" /></StandardDirectory></Fragment>\n  <Fragment><StandardDirectory Id=\"ProgramMenuFolder\"><Directory Id=\"ApplicationProgramsFolder\" Name=\"~a\" /></StandardDirectory></Fragment>\n  <Fragment><ComponentGroup Id=\"ShortcutComponents\" Directory=\"ApplicationProgramsFolder\">\n    <Component Id=\"StartMenuShortcutComponent\" Guid=\"*\">\n      <Shortcut Id=\"StartMenuApplicationShortcut\" Name=\"~a\" Description=\"~a\" Target=\"~a\" WorkingDirectory=\"INSTALLFOLDER\" />\n      <RemoveFolder Id=\"RemoveApplicationProgramsFolder\" Directory=\"ApplicationProgramsFolder\" On=\"uninstall\" />\n      <RegistryValue Root=\"HKLM\" Key=\"Software\\~a\\Shortcuts\" Name=\"StartMenu\" Type=\"integer\" Value=\"1\" KeyPath=\"yes\" />\n    </Component>\n~a  </ComponentGroup></Fragment>\n  <Fragment><ComponentGroup Id=\"ProductComponents\" Directory=\"INSTALLFOLDER\">\n"
               (xml-escape display-name)
               (xml-escape publisher)
               (xml-escape (project-version project))
               (upgrade-code-for identifier)
               icon-xml
               installer-ui-xml
               (xml-escape name)
               (xml-escape display-name)
               (xml-escape display-name)
               (xml-escape display-name)
               (xml-escape install-target)
               (xml-escape identifier)
               cli-path-component)
      ;; WiX v4 recursively harvests the verified package at build time,
      ;; preserving the runtime/res hierarchy without a second file list.
      (fprintf out "    <Files Include=\"~a\\**\" />\n"
               (xml-escape (path->string package)))
      (when registrations?
        (display "    <Component Id=\"NativeActivationRegistration\" Guid=\"*\">\n" out)
        ;; This MSI uses Scope="perMachine". Install activation registrations in
        ;; HKLM for all users, not in the elevated installer service's HKCU.
        ;; HKCU here would leave ordinary users unable to ShellExecute the URI.
        (define key-path? #t)
        (define (registry key name value)
          (fprintf out
                   "      <RegistryValue Root=\"HKLM\" Key=\"~a\"~a Type=\"string\" Value=\"~a\"~a />\n"
                   (xml-escape key)
                   (if (string=? name "")
                       ""
                       (format " Name=\"~a\"" (xml-escape name)))
                   (xml-escape value)
                   (if key-path? " KeyPath=\"yes\"" ""))
          (set! key-path? #f))
        (for ([scheme (in-list schemes)])
          (define root (string-append "Software\\Classes\\" scheme))
          (registry root "" (string-append "URL:" scheme))
          (registry root "URL Protocol" "")
          (registry (string-append root "\\shell\\open\\command") ""
                    (string-append "\"" install-target "\" \"%1\"")))
        (for ([association (in-list associations)])
          (define extension (hash-ref association 'extension))
          (define class (string-append identifier extension))
          (registry (string-append "Software\\Classes\\" extension) "" class)
          (registry (string-append "Software\\Classes\\" class) ""
                    (hash-ref association 'description
                              (lambda () (string-append (project-display-name project)
                                                        " Document"))))
          (registry (string-append "Software\\Classes\\" class
                                   "\\shell\\open\\command") ""
                    (string-append "\"" install-target "\" \"%1\"")))
        (display "    </Component>\n" out))
      (display "  </ComponentGroup></Fragment>\n</Wix>\n" out))))

;; The wizard's install-dir sequence and the launch action live in the UI and
;; Util extensions. The wix CLI resolves -ext references only from its local
;; extension cache, so the matching extension versions are installed on
;; demand right before the build.
(define (ensure-wix-extensions! who wix)
  (define version-output
    (with-output-to-string (lambda () (system* wix "--version"))))
  (define version-match (regexp-match #px"^[0-9]+\\.[0-9]+\\.[0-9]+" version-output))
  (define version (and version-match (car version-match)))
  (for ([extension (in-list '("WixToolset.UI.wixext" "WixToolset.Util.wixext"))])
    (run! who wix "extension" "add" "-g"
          (if version (string-append extension "/" version) extension))))

(define (create-windows-installer! project package production?)
  (define wix (or (find-executable-path "wix")
                  (find-executable-path "wix.exe")))
  (unless wix
    (error 'create-installer!
           "WiX Toolset was not found; install it with `dotnet tool install --global wix --version 5.*` (WiX 7 aborts with WIX7015 unless the Open Source Maintenance Fee EULA is accepted, so pin the 5.x line)"))
  (define dist (project-path project "dist"))
  (define source (project-path project ".rivet" "installer" "product.wxs"))
  (make-parent-directory* source)
  (write-wix-source! project package source)
  (define architecture
    (case (system-type 'arch) [(aarch64 arm64) "arm64"] [else "x64"]))
  (define output
    (build-path dist
                (format "~a-~a-windows-~a.msi"
                        (project-name project)
                        (project-version project)
                        architecture)))
  (ensure-wix-extensions! 'create-installer! wix)
  (run! 'create-installer! wix "build" "-arch" architecture
        "-ext" "WixToolset.UI.wixext"
        "-ext" "WixToolset.Util.wixext"
        "-o" (path->string output) (path->string source))
  (when production?
    (sign-windows-production! output (load-windows-production-signing)))
  output)

;; Default DMGs need the same drag-to-Applications affordance as branded ones.
;; Use ditto: Racket's recursive copy dereferences nested framework symlinks,
;; damaging the code-signature layout of an already signed app bundle.
(define (create-plain-macos-dmg! project app output hdiutil)
  (define ditto (find-executable-path "ditto"))
  (unless ditto
    (error 'create-installer! "ditto is required to preserve signed macOS app bundles"))
  (define staging (project-path project ".rivet" "installer" "plain-dmg-staging"))
  (delete-directory/files staging #:must-exist? #f)
  (make-directory* staging)
  (dynamic-wind
    void
    (lambda ()
      (run! 'create-installer! ditto (path->string app)
            (path->string (build-path staging (file-name-from-path app))))
      (make-file-or-directory-link "/Applications"
                                   (build-path staging "Applications"))
      (run! 'create-installer! hdiutil "create" "-fs" "HFS+"
            "-format" "UDZO" "-volname" (project-display-name project)
            "-srcfolder" (path->string staging) (path->string output)))
    (lambda ()
      (delete-directory/files staging #:must-exist? #f))))

(define (create-macos-installer! project app production?)
  (define hdiutil (find-executable-path "hdiutil"))
  (unless hdiutil (error 'create-installer! "hdiutil was not found"))
  (define output
    (project-path project "dist"
                  (format "~a-~a-macos.dmg"
                          (project-name project)
                          (project-version project))))
  (make-directory* (project-path project "dist"))
  (when (file-exists? output) (delete-file output))
  (if (project-dmg-background project)
      (create-branded-macos-dmg! project app output hdiutil)
      (create-plain-macos-dmg! project app output hdiutil))
  (when production?
    (define settings (load-macos-production-signing))
    (run! 'create-installer! (find-executable-path "codesign")
          "--force" "--timestamp" "--sign"
          (macos-signing-identity settings) (path->string output))
    (define xcrun (find-executable-path "xcrun"))
    (run! 'create-installer! xcrun "notarytool" "submit"
          (path->string output) "--keychain-profile"
          (macos-signing-notary-profile settings) "--wait")
    (run! 'create-installer! xcrun "stapler" "staple" (path->string output)))
  output)

;; Branded DMG layout constants. The window geometry defines the staged
;; background's point size (products may author 2x artwork for sharpness;
;; it is downsampled before staging), and both icons sit on the horizontal
;; midline.
(define dmg-window-origin-x 200)
(define dmg-window-origin-y 120)
(define dmg-window-width 660)
(define dmg-window-height 400)
(define dmg-icon-size 80)
(define dmg-app-icon-position '(130 . 160))
(define dmg-applications-icon-position '(450 . 160))

(define (applescript-escape value)
  (regexp-replace* #px"[\\\\\"]" value (lambda (m) (string-append "\\" m))))

;; The volume style can only be authored through Finder's AppleScript
;; interface (.DS_Store icon views have no hdiutil switches), so the layout
;; script is generated per project and run against the attached read/write
;; image. Window bounds are screen coordinates; icon positions are window
;; coordinates.
(define (dmg-style-applescript volume-name app-name
                               #:window-origin [origin-x dmg-window-origin-x]
                               [origin-y dmg-window-origin-y])
  (define bottom-right
    (format "{~a, ~a, ~a, ~a}"
            origin-x origin-y
            (+ origin-x dmg-window-width)
            (+ origin-y dmg-window-height)))
  (format (string-append
           "tell application \"Finder\"\n"
           "\ttell disk \"~a\"\n"
           "\t\topen\n"
           "\t\tset current view of container window to icon view\n"
           "\t\tset statusbar visible of container window to false\n"
           "\t\tset theViewOptions to the icon view options of container window\n"
           "\t\tset arrangement of theViewOptions to not arranged\n"
           "\t\tset icon size of theViewOptions to ~a\n"
           "\t\tset background picture of theViewOptions to file \".background:background.png\"\n"
           "\t\tset bounds of container window to ~a\n"
           "\t\tset position of item \"~a\" of container window to {~a, ~a}\n"
           "\t\tset position of item \"Applications\" of container window to {~a, ~a}\n"
           "\t\tclose\n"
           "\t\tupdate\n"
           "\tend tell\n"
           "end tell\n")
          (applescript-escape volume-name)
          dmg-icon-size
          bottom-right
          (applescript-escape app-name)
          (car dmg-app-icon-position) (cdr dmg-app-icon-position)
          (car dmg-applications-icon-position) (cdr dmg-applications-icon-position)))

;; Finder draws the icon-view backdrop at the image's DPI-derived point
;; size, not scaled to the window: a 2x artwork once rendered cropped to
;; its top-left quarter (#322), and resampling alone was not enough —
;; `sips -z` keeps the source DPI, so a 144dpi source staged at the
;; window's pixel size still drew at half the window (#444). Stage the
;; raster at the window's point size AND 72dpi (one pixel per point) so
;; what Finder draws matches the window exactly; products keep authoring
;; 2x artwork for sharpness, and the artwork aspect must already match
;; the window geometry (a mismatch resamples distorted rather than
;; hiding layout).
(define (stage-dmg-background! background staged-background sips)
  (copy-file background staged-background)
  (define window-size (list dmg-window-width dmg-window-height))
  (unless (equal? (raster-pixel-size staged-background sips) window-size)
    (run! 'create-installer! sips "-z"
          (number->string dmg-window-height)
          (number->string dmg-window-width)
          (path->string staged-background)))
  (run! 'create-installer! sips
        "-s" "dpiHeight" "72" "-s" "dpiWidth" "72"
        (path->string staged-background))
  (define staged-size (raster-pixel-size staged-background sips))
  (unless (equal? staged-size window-size)
    (error 'create-installer!
           "the staged dmg background did not resample to the window size (expected ~s, staged ~s): ~a"
           window-size staged-size staged-background))
  (define staged-dpi (raster-dpi-size staged-background sips))
  (unless (and staged-dpi (andmap (lambda (v) (and v (= v 72))) staged-dpi))
    (error 'create-installer!
           "the staged dmg background must draw at one pixel per point (expected 72dpi, staged ~s): ~a"
           staged-dpi staged-background)))

(define (delete-optional! path)
  (when (file-exists? path) (delete-file path))
  (when (directory-exists? path) (delete-directory/files path)))

;; Identify hdiutil's mounted filesystem device instead of the Finder path.
(define (attached-image-location output)
  (define mounted-line
    (for/last ([line (in-list (string-split (string-trim output) "\n"))]
               #:when (and (string-prefix? line "/dev/") (string-contains? line "\t/")))
      line))
  (unless mounted-line
    (error 'create-installer! "hdiutil did not report a mounted filesystem"))
  (define fields (string-split mounted-line "\t" #:trim? #f))
  (values (string-trim (first fields)) (string-trim (last fields))))

;; A vanished mountpoint does not mean that the image's backing device was
;; ejected. In particular, hdiutil can unmount diskNs1 but leave diskN active
;; and keep its read/write image locked against conversion.
(define (whole-image-device device)
  (define match
    (regexp-match #px"^(/dev/disk[0-9]+)(?:s[0-9]+)?$" device))
  (if match (cadr match) device))

(define (disk-image-device-listed? information device)
  ;; hdiutil info lists attached device rows before each image-path entry.
  ;; Match complete device tokens; disk2 must not match disk20 or disk2s1.
  (for/or ([line (in-list (string-split information "\n"))])
    (define field (first (string-split (string-trim line) "\t" #:trim? #f)))
    (string=? field device)))

(define (disk-image-device-attached? hdiutil device)
  (define report
    (with-output-to-string
      (lambda () (run! 'create-installer! hdiutil "info"))))
  (disk-image-device-listed? report device))

;; Keep retries bounded. Accept detach only when the actual backing device,
;; not merely its former mountpoint, has disappeared. Callers that do not
;; supply #:attached? retain their original mount-based test contract.
(define (detach-mounted-image! hdiutil device mount-path
                               #:run! [runner run!]
                               #:mounted? [mounted? (lambda ()
                                                     (directory-exists? mount-path))]
                               #:attached? [attached? mounted?]
                               #:retries [retries 5]
                               #:pause [pause sleep])
  (define (attempt force?)
    (cond
      [(not (attached?)) #t]
      [else
       (with-handlers ([exn:fail? (lambda (_) (not (attached?)))])
         (if force?
             (runner 'create-installer! hdiutil "detach" "-force" device)
             (runner 'create-installer! hdiutil "detach" device))
         (not (attached?)))]))
  (unless (or (for/or ([_ (in-range retries)])
                (define ok (attempt #f))
                (unless ok (pause 2))
                ok)
              (attempt #t)
              ;; DiskImages may release the device asynchronously after a
              ;; successful forced eject. Never mistake the removed mount for
              ;; confirmation of a detached backing image.
              (for/or ([_ (in-range 5)])
                (pause 1)
                (not (attached?))))
    (raise-arguments-error 'create-installer!
                           "hdiutil could not detach the branded DMG backing device"
                           "device" device
                           "mount-path" mount-path)))

;; `sips -g` answers one "  pixelWidth: 1320" style line per requested
;; property; the dimensions decide whether the staged backdrop needs
;; resampling and verify the result afterwards.
(define (raster-pixel-size path sips)
  (define output
    (with-output-to-string
      (lambda ()
        (run! 'create-installer! sips
              "-g" "pixelWidth" "-g" "pixelHeight"
              (path->string path)))))
  (define width (regexp-match #px"pixelWidth:\\s*([0-9]+)" output))
  (define height (regexp-match #px"pixelHeight:\\s*([0-9]+)" output))
  (unless (and width height)
    (error 'create-installer!
           "could not read the dmg background pixel size"
           "background" path))
  (list (string->number (cadr width))
        (string->number (cadr height))))

(define (raster-dpi-size path sips)
  (define output
    (with-output-to-string
      (lambda ()
        (run! 'create-installer! sips
              "-g" "dpiWidth" "-g" "dpiHeight"
              (path->string path)))))
  (define width (regexp-match #px"dpiWidth:\\s*([0-9.]+)" output))
  (define height (regexp-match #px"dpiHeight:\\s*([0-9.]+)" output))
  (list (and width (string->number (cadr width)))
        (and height (string->number (cadr height)))))

;; Commercial drag-to-install image: stage the volume contents (bundle,
;; /Applications link, hidden background asset), attach a read/write image,
;; let Finder size the window and place both icons, then convert to the
;; compressed output. Projects without a declared background keep the plain
;; single-folder image instead.
;; Finder and Spotlight can briefly retain the just-unmounted read/write
;; image. A successful hdiutil detach is not a promise that a following
;; convert can immediately reopen the image exclusively. Keep conversion
;; strictly bounded: persistent errors still fail the installer build.
(define (convert-detached-dmg! hdiutil source output
                               #:run! [runner run!]
                               #:pause [pause sleep]
                               #:attempts [attempts 6])
  (let retry ([remaining attempts])
    (with-handlers ([exn:fail?
                     (lambda (e)
                       (if (> remaining 1)
                           (begin (pause 2)
                                  (retry (sub1 remaining)))
                           (raise e)))])
      (runner 'create-installer! hdiutil "convert" (path->string source)
              "-format" "UDZO" "-ov" "-o" (path->string output)))))

;; A detached image may remain locked by diskimages-helper despite a successful
;; eject. Retry the original briefly, then work on a private same-directory
;; copy of the *detached* image: the copy has an independent backing-file lock.
;; On every failure remove partial output; an invalid image never ships.
(define (convert-released-dmg! hdiutil source output
                               #:run! [runner run!]
                               #:pause [pause sleep]
                               #:attempts [attempts 2])
  (define (convert source-path)
    (convert-detached-dmg! hdiutil source-path output
                           #:run! runner #:pause pause #:attempts attempts)
    (unless (file-exists? output)
      (error 'create-installer! "hdiutil reported conversion success without an output DMG")))
  (with-handlers ([exn:fail?
                   (lambda (e)
                     (delete-optional! output)
                     (raise e))])
    (with-handlers ([exn:fail?
                     (lambda (_original-error)
                       (define copy-path
                         (make-temporary-file "rivet-dmg-copy-~a.dmg"
                                              #f (path-only source)))
                       (dynamic-wind
                         void
                         (lambda ()
                           (copy-file source copy-path #t)
                           (convert copy-path))
                         (lambda ()
                           (delete-optional! copy-path))))])
      (convert source))))

(define (create-branded-macos-dmg! project app output hdiutil)
  (define background (project-path project (project-dmg-background project)))
  (unless (file-exists? background)
    (raise-arguments-error 'create-installer!
                           "configured dmg background does not exist"
                           "background" (project-dmg-background project)
                           "source" background))
  (define scratch-root (project-path project ".rivet" "installer"))
  (make-directory* scratch-root)
  ;; A prior DiskImages helper may still hold the old backing file.
  ;; Never reuse its pathname for another image creation.
  (define scratch (make-temporary-file "branded-dmg-~a" 'directory scratch-root))
  (define staging (build-path scratch "dmg-staging"))
  (define staging-app (build-path staging (file-name-from-path app)))
  (define rw-image (build-path scratch "dmg-rw.dmg"))
  (define script-path (build-path scratch "dmg-style.applescript"))
  (define volume-name (project-display-name project))
  (define app-name (path->string (file-name-from-path app)))
  (delete-directory/files staging #:must-exist? #f)
  (make-directory* staging)
  ;; The macOS .app is already signed and contains a versioned
  ;; Racket.framework. Racket copy-directory/files dereferences symlinks,
  ;; turning Versions/Current and the framework's top-level Racket link into
  ;; duplicate real files. This changes the nested bundle layout after
  ;; codesign and makes the resulting branded DMG fail strict verification
  ;; ("bundle format is ambiguous"). Use ditto, as package.rkt already does
  ;; when staging the original framework; it preserves signed bundle links.
  (define ditto (find-executable-path "ditto"))
  (unless ditto
    (error 'create-installer!
           "ditto is required to preserve signed macOS app bundles"))
  (run! 'create-installer! ditto (path->string app) (path->string staging-app))
  (make-file-or-directory-link "/Applications"
                               (build-path staging "Applications"))
  (make-directory* (build-path staging ".background"))
  (define staged-background (build-path staging ".background" "background.png"))
  (define sips (find-executable-path "sips"))
  (unless sips
    (error 'create-installer! "sips is required to stage the dmg background"))
  (stage-dmg-background! background staged-background sips)
  (delete-optional! rw-image)
  (run! 'create-installer! hdiutil "create" "-fs" "HFS+" "-volname" volume-name
        "-srcfolder" (path->string staging)
        "-format" "UDRW" "-ov" (path->string rw-image))
  ;; Mount through /Volumes: Finder only addresses volumes there, which the
  ;; layout script relies on. The mounted name can drift from the requested
  ;; volume name when a same-named volume is already present, so the script
  ;; addresses the resolved disk.
  (define attach-output
    (with-output-to-string
      (lambda ()
        (run! 'create-installer! hdiutil "attach" (path->string rw-image)
              "-noautoopen" "-readwrite"))))
  (define-values (mounted-device mount-path)
    (attached-image-location attach-output))
  (define disk-name (last (string-split mount-path "/")))
  (call-with-output-file script-path
    #:exists 'truncate/replace
    (lambda (out)
      (display (dmg-style-applescript disk-name app-name) out)))
  (define whole-device (whole-image-device mounted-device))
  (define (detach!)
    ;; Finder can close the mount while diskimages-helper still retains
    ;; the underlying device. Eject the whole disk and verify the hdiutil
    ;; attachment table, even if /Volumes/<name> is no longer present.
    (detach-mounted-image! hdiutil whole-device mount-path
                           #:attached?
                           (lambda ()
                             (disk-image-device-attached? hdiutil whole-device))))
  (with-handlers ([exn:fail?
                   (lambda (e)
                     (with-handlers ([exn:fail? void]) (detach!))
                     (raise e))])
    (run! 'create-installer! (find-executable-path "osascript")
          (path->string script-path))
    (when (find-executable-path "sync")
      (run! 'create-installer! (find-executable-path "sync")))
    (detach!))
  (convert-released-dmg! hdiutil rw-image output)
  ;; Only remove the workspace after verified detach and conversion.
  ;; On failure preserve it for inspection rather than deleting a mounted image.
  (delete-directory/files scratch)
  output)

(define (create-linux-installer! project package production?)
  (define output (linux-installer-path project))
  (define gpg-settings (and production? (load-linux-gpg-signing)))
  (make-directory* (project-path project "dist"))
  ;; The archive root keeps the verified package's own name so extraction is
  ;; self-contained, mirroring the DMG's top-level application directory.
  (define archive
    (gzip-archive-bytes
     (tar-directory->bytes
      package
      #:root-name (path->string (file-name-from-path package)))))
  (call-with-output-file output
    #:exists 'truncate/replace
    (lambda (out) (write-bytes archive out)))
  (when production?
    (define settings (load-linux-production-signing))
    (define signature
      (ed25519-sign
       (read-ed25519-private-key
        (string->path (linux-signing-private-key settings)))
       archive))
    (call-with-output-file (string-append (path->string output) ".sig")
      #:exists 'truncate/replace
      (lambda (out)
        (displayln (bytes->base64-string signature) out))))
  (when gpg-settings
    (gpg-detach-sign! output gpg-settings))
  ;; Native system installer formats ride along with the signed tar.gz:
  ;; deb/rpm integrate with the distribution package manager, AppImage
  ;; carries its own GTK4 dependency closure and becomes the signed in-place
  ;; update payload when enabled, and Flatpak wraps the same verified tar.gz
  ;; in the GNOME runtime bundle.
  ;; `fmt`, not `format`: the builtin stays reachable inside the branches.
  (for ([fmt (in-list (project-linux-formats project))])
    (define artifact
      (case fmt
        [("deb") (create-deb! project package)]
        [("rpm") (create-rpm! project package)]
        [("appimage") (create-appimage! project package)]
        [("flatpak") (create-flatpak-bundle! project output)]
        [else #f]))
    (when (and gpg-settings artifact (path? artifact))
      (gpg-detach-sign! artifact gpg-settings)))
  output)

(define (create-installer! project package #:production? [production? #f])
  (case (system-type 'os)
    [(windows) (create-windows-installer! project package production?)]
    [(macosx) (create-macos-installer! project package production?)]
    [(unix) (create-linux-installer! project package production?)]
    [else (error 'create-installer! "installers target Windows, macOS, and Linux")]))

(module+ test-support
  (provide write-wix-source!
           upgrade-code-for
           ensure-wix-extensions!
           text->rtf
           dmg-style-applescript
           raster-pixel-size
           raster-dpi-size
           stage-dmg-background!
           create-macos-installer!
           convert-detached-dmg!
           convert-released-dmg!
           whole-image-device
           disk-image-device-listed?))

(module+ test-support
  (provide gpg-detach-sign!))
