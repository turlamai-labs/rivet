#lang racket/base

(require racket/file
         racket/path
         racket/runtime-path
         "codegen.rkt"
         "doctor.rkt"
         "project.rkt")

(provide create-project!)

(define-runtime-path rivet-root "..")

(define (safe-project-name? s)
  (regexp-match? #px"^[A-Za-z][A-Za-z0-9_-]*$" s))

(define (write-text path text)
  (make-parent-directory* path)
  (call-with-output-file path #:exists 'error (lambda (out) (display text out))))

(define backend-template
  #<<RKT
#lang racket/base

(require rivet/backend)

(provide start greeting)

(define (greeting name)
  (format "Hello, ~a!" name))

(define-event notification : String)
(define-state counter : Int64 0)

(define-rpc (greet [name String] : String)
  (greeting name))

(define-rpc (notify [message String] : Void)
  (notification message)
  (void))

(define (start in-fd out-fd)
  (serve-fds in-fd out-fd))
RKT
  )

(define acceptance-template
  #<<ACCEPTANCE
#hasheq(
 (version . 1)
 (requirements
  . (#hasheq((kind . contract) (platforms . (windows macos linux)))
     #hasheq((kind . unit) (platforms . (windows macos linux)))
     #hasheq((kind . native-build) (platforms . (windows macos linux)))))
 (suites
  . (#hasheq((id . schema-contract)
             (kind . contract)
             (platforms . (windows macos linux))
             (command . ("raco" "rivet" "schema" "check" "rivet-schema.json" "--json"))
             (timeout-seconds . 120)
             (evidence . ()))
     #hasheq((id . starter-smoke)
             (kind . unit)
             (platforms . (windows macos linux))
             (command . ("raco" "test" "tests/"))
             (timeout-seconds . 120)
             (evidence . ()))
     #hasheq((id . native-build)
             (kind . native-build)
             (platforms . (windows macos linux))
             (command . ("raco" "rivet" "build"))
             (timeout-seconds . 1800)
             (evidence . ())))))
ACCEPTANCE
  )

(define (starter-readme name)
  (format
   (string-append
    "# ~a\n\n"
    "A first-party native desktop app powered by Racket and Rivet.\n\n"
    "## Start here\n\n"
    "```bash\n"
    "raco rivet inspect --json\n"
    "raco rivet schema --json\n"
    "raco rivet doctor\n"
    "raco rivet dev\n"
    "```\n\n"
    "`doctor` checks the local Racket/native toolchain and prints actionable fixes when something required is missing. `dev` rebuilds the Racket backend, regenerates the typed native client, builds the current platform host, and launches the app.\n\n"
    "Once the app runs, `raco rivet acceptance --json` is the done-check: the schema contract, your unit suite and a full native rebuild, so it takes a few minutes. Run it after a change and before shipping; it is the first step of \"Ship a build\" below.\n\n"
    "## Edit the app\n\n"
    "- Shared Racket logic: `app/backend.rkt`\n"
    "- Agent CLI shipped beside the app as `<name>-cli`: `app/cli.rkt` (declared by `cli` in rivet.rktd)\n"
    "- Windows UI: `windows/MainWindow.xaml` and `windows/MainWindow.xaml.cpp`\n"
    "- macOS UI: `macos-host/Sources/RivetHost/ContentView.swift` and `RivetHostApp.swift`\n"
    "- iOS UI: `ios-host/Sources/RivetHost/ContentView.swift` and `RivetHostApp.swift` (build with `raco rivet build --ios`; see docs/mobile-hosts.md)\n"
    "- Linux UI: `linux/src/main.cpp` (GTK4)\n"
    "- Packaged application resources and icons: configure `resources`, `windows-icon`, `macos-icon`, and `linux-icon` in `rivet.rktd`; AppImage release fails closed without `linux-icon`\n"
    "- Continuous integration: `.github/workflows/native.yml` builds and runs acceptance on Windows, macOS, and Linux; keep its Rivet pin in sync with your installed release\n"
    "- Release: `.github/workflows/release.yml` builds every platform on a `v*` tag, signs the update feed with the `UPDATE_ED25519_PRIVATE_KEY_B64` secret and publishes a draft release; set that secret (and the macOS signing secrets) before tagging\n"
    "- Version: `VERSION` and the `version` field in `rivet.rktd` change together; `raco rivet check-release-version` fails CI when they drift\n"
    "- App identity/deployment targets: `rivet.rktd`\n"
    "- Versioned public API baseline: `rivet-schema.json`\n"
    "- Executable completion evidence: `rivet-acceptance.rktd`; its `starter-smoke`\n"
    "  suite runs `tests/smoke.rkt`, so replace that scenario with real product behavior\n\n"
    "## Design and verify the native interaction\n\n"
    "Use the running native app as the interactive prototype; a separate mockup is optional. Before coding a user-facing flow, write its behavior into the product's existing design/spec: initial state, action, visible result, saved effect, error/recovery, per-platform presentation, and evidence. Follow `AGENTS.md` for save/cancel/focus/keyboard and accessibility rules. Review the packaged window, capture a screenshot when supported, and exercise the workflow through native UI automation. A green build alone is not a UX pass.\n\n"
    "## When Racket does not already have the capability\n\n"
    "Run `raco rivet inspect --json` and read `capability-sourcing`. Prefer a built-in or maintained Racket package; keep platform-owned features in the native host; use a small safe FFI wrapper for a stable C ABI; use an argv-based subprocess for coarse-grained tools; reserve a sidecar for persistent or crash-isolated runtimes. The generated `AGENTS.md` contains the safety and packaging checks.\n\n"
    "## Ship a build\n\n"
    "```bash\n"
    "raco rivet acceptance --json\n"
    "raco rivet build\n"
    "raco rivet package\n"
    "raco rivet verify\n"
    "```\n\n"
    "Full tutorial: https://github.com/turlamai-labs/rivet/blob/main/docs/getting-started.md\n"
    "中文教程: https://github.com/turlamai-labs/rivet/blob/main/docs/getting-started.zh-CN.md\n"
    "Native-host CI: https://github.com/turlamai-labs/rivet/blob/main/docs/ci.md\n"
    "Rivet website: https://rivet.jrtx.site\n")
   name))

;; The scaffolded agent CLI. Rivet ships it beside the app as <name>-cli
;; (the `cli` key in rivet.rktd); keep answers as JSON on stdout.
(define starter-cli-module
  #<<RKT
#lang racket/base

;; Agent CLI for this app. It ships beside the desktop app as <name>-cli and
;; runs without the app: call the same operations app/backend.rkt exposes
;; to the native host instead of duplicating logic here. Every answer is
;; JSON on stdout; errors go to stderr with a non-zero exit code, and
;; `--help` must exit 0 because packaging runs it as a check.

(require json
         racket/cmdline
         racket/match)

(define operations
  (list (hasheq 'name "help" 'summary "Print this operation list")))

(define (emit value)
  (write-json value)
  (newline))

(define (print-help)
  (emit (hasheq 'name "rivet-app" 'operations operations)))

;; `--help` is answered as JSON, like every other operation.
(define (main argv)
  (if (member (and (vector? argv) (> (vector-length argv) 0) (vector-ref argv 0))
              '("--help" "-h"))
      (print-help)
      (command-line
       #:argv argv
       #:args (operation . _)
       (match operation
         ["help" (print-help)]
         [_ (eprintf "unknown operation: ~a\n" operation)
            (exit 2)]))))

(module+ main
  (main (current-command-line-arguments)))
RKT
)

(define starter-agents
  #<<AGENTS
# Rivet agent contract

Human-first. Agent-native. Local by design.

## Start every task here

```bash
raco rivet inspect --json
raco rivet doctor --json
```

`inspect` is the machine-readable project map. It identifies the shared Racket
backend, each native UI edit point, platform maturity, generated directories,
and safe lifecycle commands. `doctor` reports the exact local toolchain and
returns a failing exit status when the current host is not usable.

Before editing an existing repository, inspect `git status`, fetch its tracked
remote, and update with fast-forward-only semantics. If the worktree is dirty,
the branch has diverged, or the remote is unavailable, stop and report that
state; never hide it with stash, reset, or generated-file cleanup.

## Architecture boundary

- Keep shared application and domain logic in `app/backend.rkt`.
- Keep Windows UI native in WinUI 3 / C++/WinRT under `windows/`.
- Keep macOS UI native in SwiftUI/AppKit under `macos-host/`.
- Keep iOS UI native in SwiftUI under `ios-host/`; it embeds the portable-bytecode runtime and must never link the updater stack.
- Keep Linux UI native in GTK4 under `linux/`.
- Do not introduce a cross-platform UI DSL or bypass RVT1 with an ad-hoc IPC.
- iOS/iPadOS/watchOS and Android are foundation targets until their
  generated app, embedding, packaging, signing, and device workflows exist.

## Native interaction workflow

Treat the running first-party native application as the interactive prototype.
A separate mockup or design tool is optional, not a precondition for coding.
Before changing a user-facing flow, read the product's canonical design
specification if one exists. If none exists, place the first scenario in the
product README or create one canonical spec, not a competing document. Record
a scenario with these fields:

`scenario -> initial state -> user action -> visible result -> persisted effect
-> failure/recovery -> per-platform presentation -> acceptance evidence`.

Define the primary action and navigation, selection versus activation, draft
lifetime, explicit-save versus auto-save behavior, cancellation, Escape order,
focus restoration, undo, keyboard/IME behavior, and empty/loading/error/offline
states before writing the host views. Users must be able to tell whether an
edit was saved, is pending, or failed; never silently discard a draft.

Implement the same user-visible semantics with each OS's own controls and
conventions, not pixel-identical layouts. Give native elements stable accessible
names and identifiers, keyboard reachability, readable scaling, and clear
focus/error feedback. Review real packaged windows with screenshots where
supported and exercise the primary workflow using native UI automation.
Verify the visible result AND persisted effect across restart, plus cancel
and failure/recovery paths. A green build, RPC-only test, or screenshot alone
is not UX acceptance; if a native leg or visual review is missing, say so
rather than reporting it as passed.

Rivet's interaction contract and platform driver guidance:
https://github.com/turlamai-labs/rivet/blob/main/docs/agent-native.md#author-the-product-interaction-contract
https://github.com/turlamai-labs/rivet/blob/main/docs/native-ui-testing.md

## Capability sourcing

When a feature is not already present, do not reject Racket or add another
runtime by reflex. Read `capability-sourcing` from `inspect --json`, then choose
the narrowest boundary that fits:

1. Prefer a Racket built-in or maintained package. Discover candidates with
   `raco docs <term>`, `raco pkg show`, and
   `raco pkg catalog-show --all --only-names`; inspect a candidate with
   `raco pkg catalog-show --modules <package>`.
2. Put UI, lifecycle, accessibility, notification, device, and other
   platform-owned behavior in the first-party native host.
3. Use FFI for a stable C ABI that needs frequent, low-latency in-process
   calls. Hide `ffi/unsafe` behind a small safe module with explicit ownership,
   callback, thread, ABI, and native-library packaging rules.
4. Use `subprocess` or `system*` for a mature executable doing coarse-grained
   work. Pass an executable and argv directly; never construct a shell command.
   Add a version probe, timeout, bounded/concurrently drained output, exit-code
   handling, cancellation, packaging, and license checks.
5. Use a sidecar only for a persistent runtime, streaming workload, unstable
   ABI, or required crash isolation. Own authentication, protocol versioning,
   resource limits, restart/shutdown, packaging, and offline behavior.
6. Implement the capability only when it is small or security-critical and
   owning it is cheaper than owning the dependency boundary.

For every choice, verify Racket 9.0 CS support, license/redistribution terms,
all target OS/architectures, upstream maintenance, reproducible installation,
failure behavior, packaged dependency closure, and a clean-machine smoke test.

## Ownership

Source you may edit:

- `app/`
- `windows/`
- `macos-host/`
- `ios-host/`
- `linux/`
- `rivet.rktd`
- `rivet-schema.json` when an API compatibility break is intentional
- `rivet-acceptance.rktd` when product acceptance requirements change
- declared application resources

Generated output you should not hand-edit:

- `windows/GeneratedBackend.hpp`
- `macos-host/Sources/RivetHost/GeneratedBackend.swift`
- `linux/GeneratedBackend.hpp`
- `.rivet/`
- `build/`
- `dist/`
- `windows/Generated Files/`
- `windows/obj/`
- `windows/RivetHost/`
- `macos-host/.build/`
- `ios-host/runtime/`
- `ios-host/res/`

`raco rivet build` regenerates the typed clients. Use `raco rivet clean` to
remove transient build output while keeping the generated client sources that
make the native API reviewable.

## Verification loop

This project includes a source-controlled `rivet-schema.json` API baseline.
Refresh it only after deliberately changing the public backend schema:

```bash
raco rivet schema --output rivet-schema.json
```

Before accepting later API changes, run the compatibility gate. Adding a new
RPC, Event, State, Record, or Enum type is compatible; removing one or changing
a type, argument order, result, Record field/order, or an existing Enum's
cases/order is breaking:

```bash
raco rivet schema check rivet-schema.json --json
```

`rivet-acceptance.rktd` is the source-controlled completion contract. Add a
suite for every behavior a change claims, keep native UI drivers native to the
platform, and never weaken requirements or expected evidence merely to make a
change green. Run the current platform's required suites with:

```bash
raco rivet acceptance --json
```

Do not call work complete when a required suite was skipped, was not run on its
declared platform, timed out, or exercised only a development substitute for
the packaged artifact named by the product contract.

```bash
raco rivet build
raco rivet dev
raco rivet package
raco rivet verify
```

Pull-request CI must run `raco rivet build` for the Windows, macOS, and Linux
hosts on the same runner image classes used for release. A release job must not
be the first place native source is compiled. Follow Rivet's native-host CI
guide: https://github.com/turlamai-labs/rivet/blob/main/docs/ci.md

After changing RPC, Event, State, Record, or Enum declarations, run the
compatibility gate and rebuild before editing code that consumes generated native APIs.
Update the baseline only when a breaking change is intentional and governed by
the application's release policy. Preserve the first `rivet: error:` line and
nearby compiler output when diagnosing a failure.
AGENTS
  )

;; A generated project must compile on every supported native host before its
;; first release. The pin is the installed Rivet release; a source checkout
;; falls back to `main` with an explicit warning in the file.
(define (starter-ci-workflow)
  (define release (installed-rivet-release-version))
  (define pin (if release (string-append "v" release) "main"))
  (format
   #<<YAML
# Generated by Rivet ~a. Keep every Rivet pin below in sync when you upgrade.
# A generated project owns this file: edit jobs, not the pinned contract.
name: native-hosts

on:
  pull_request:
  push:
    branches: [main]

permissions:
  contents: read

concurrency:
  group: ci-${{ github.workflow }}-${{ github.event_name }}-${{ github.event.pull_request.number || github.ref }}
  cancel-in-progress: true

jobs:
  windows:
    runs-on: windows-latest
    steps:
      - uses: actions/checkout@v7
      - uses: Bogdanp/setup-racket@v1.15
        with:
          architecture: x64
          distribution: full
          variant: CS
          version: '~a'
      - run: raco pkg install --auto --no-docs 'https://github.com/turlamai-labs/rivet.git#~a'
      - run: raco rivet doctor
      - run: raco rivet schema check rivet-schema.json
      - run: raco rivet check-release-version
      - run: raco test tests/update-test.rkt
      - run: raco rivet acceptance --json > acceptance-report.json
        shell: bash
      - uses: actions/upload-artifact@v7
        if: always()
        with:
          name: acceptance-report-windows
          path: acceptance-report.json

  macos:
    strategy:
      fail-fast: false
      matrix:
        runner: [macos-latest, macos-15]
    runs-on: ${{ matrix.runner }}
    steps:
      - uses: actions/checkout@v7
      - uses: Bogdanp/setup-racket@v1.15
        with:
          architecture: x64
          distribution: full
          variant: CS
          version: '~a'
      - run: raco pkg install --auto --no-docs 'https://github.com/turlamai-labs/rivet.git#~a'
      - run: raco rivet doctor
      - run: raco rivet schema check rivet-schema.json
      - run: raco rivet check-release-version
      - run: raco test tests/update-test.rkt
      - run: raco rivet acceptance --json > acceptance-report.json
        shell: bash
      - uses: actions/upload-artifact@v7
        if: always()
        with:
          name: acceptance-report-macos-${{ matrix.runner }}
          path: acceptance-report.json

  linux:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7
      - name: Set up embeddable Racket CS
        uses: turlamai-labs/rivet/.github/actions/setup-embed-racket@~a
      - name: Install GTK4 development files
        run: |
          sudo apt-get update
          sudo apt-get install --yes libgtk-4-dev
      - name: Install the matching Rivet package
        run: raco pkg install --auto --no-docs 'https://github.com/turlamai-labs/rivet.git#~a'
      - run: raco rivet doctor
      - run: raco rivet schema check rivet-schema.json
      - run: raco rivet check-release-version
      - run: raco test tests/update-test.rkt
      - run: raco rivet acceptance --json > acceptance-report.json
        shell: bash
      - uses: actions/upload-artifact@v7
        if: always()
        with:
          name: acceptance-report-linux
          path: acceptance-report.json
YAML
   pin (version) pin (version) pin pin pin))

(define starter-smoke-test
  #<<SMOKE
#lang racket/base

;; A generated project starts with one real test so `raco rivet acceptance`
;; proves behavior instead of only compiling. Replace this scenario with the
;; product's smallest critical flow.
(require rackunit
         "../app/backend.rkt")

(check-equal? (greeting "Rivet") "Hello, Rivet!")
SMOKE
  )

(define starter-update-config
  #<<UPDATE-CONFIG
;; Generated update feed configuration. Fill in all three values before the
;; module can check for updates. The public key is the raw 32-byte Ed25519 key,
;; base64-encoded, matching the key used to sign the release feed.
;; Optional: add (install-kind . msi) or (install-kind . appimage) when the
;; detected portable shape is wrong for your installer.
#hasheq((feed-url . "")
        (public-key-base64 . "")
        (key-id . "")
        (channel . stable))
UPDATE-CONFIG
  )

(define starter-update-module
  #<<UPDATE-MODULE
#lang racket/base

;; Generated update check/download surface. Installation, restart, health and
;; consent remain in the native host; see README.md and Rivet's release guide.

(require json
         racket/file
         racket/path
         racket/string
         rivet/app-info
         rivet/distribution
         rivet/resources
         rivet/system)

(provide update-configured?
         check-for-updates!
         download-update!
         cancel-update!
         update-state
         current-update-data-directory)

(define current-update-data-directory (make-parameter #f))

(define (read-config)
  (call-with-input-file (resource-path "shared" "update.rktd") read))

(define (config-ref config key default)
  (hash-ref config key default))

(define (decoded-public-key config)
  (define encoded (config-ref config 'public-key-base64 ""))
  (and (string? encoded)
       (with-handlers ([exn:fail? (lambda (_) #f)])
         (base64-string->bytes encoded))))

(define (update-configured?)
  (with-handlers ([exn:fail? (lambda (_) #f)])
    (define config (read-config))
    (define key (decoded-public-key config))
    (define feed (config-ref config 'feed-url ""))
    (define key-id (config-ref config 'key-id ""))
    (and (string? feed) (not (string=? (string-trim feed) ""))
         (string? key-id) (not (string=? (string-trim key-id) ""))
         (bytes? key) (= 32 (bytes-length key)))))

(define updater (box #f))

(define (current-updater)
  (cond
    [(unbox updater) (unbox updater)]
    [else
     (unless (update-configured?)
       (error 'update
              "update feed is not configured; fill in shared/update.rktd"))
     (define config (read-config))
     (define data-directory
       (or (current-update-data-directory)
           (build-path (find-system-path 'pref-dir)
                       (app-identifier)
                       "updates")))
     (make-directory* data-directory)
     (define settings
       (make-settings-store (build-path data-directory "settings.json")))
     (define adapter
       (updater-settings-adapter
        (lambda (key) (settings-ref settings key #f))
        (lambda (key value) (settings-set! settings key value))))
     (define configured-kind (config-ref config 'install-kind #f))
     (define created
       (make-updater
        #:application-id (app-identifier)
        #:current-version (app-version)
        #:channel (string->symbol
                   (format "~a" (config-ref config 'channel 'stable)))
        #:install-kind
        (if configured-kind
            (string->symbol (format "~a" configured-kind))
            (current-install-kind))
        #:public-key (decoded-public-key config)
        #:key-id (config-ref config 'key-id "")
        #:manifest-url (config-ref config 'feed-url "")
        #:data-directory data-directory
        #:rollout-bucket (resolve-rollout-bucket! adapter)))
     (set-box! updater created)
     created]))

(define (check-for-updates!)
  (updater-check! (current-updater)))

(define (download-update!)
  (updater-download! (current-updater)))

(define (cancel-update!)
  (when (unbox updater)
    (updater-cancel! (unbox updater))))

(define (update-state)
  (if (unbox updater)
      (updater-state (unbox updater))
      (hasheq 'phase "idle"
              'percent 0
              'message #f
              'downloadedPath #f
              'availableVersion #f
              'currentVersion "")))
UPDATE-MODULE
  )

(define starter-update-test
  #<<UPDATE-TEST
#lang racket/base

;; Generated trust-root test for the signed update feed. A manifest signed
;; by the paired key verifies under the pinned key id; a tampered payload, a
;; foreign key id and a foreign signing key are all rejected. It runs in CI
;; (`raco test tests/update-test.rkt`) and through `raco rivet acceptance`.
;; The test generates its own throwaway key pair, so it never needs the
;; release private key.

(require json
         net/base64
         rackunit
         racket/port
         racket/runtime-path
         racket/string
         rivet/distribution
         (submod rivet/distribution/crypto keygen))

(define private-key (generate-ed25519-private-key))
(define public-key
  (bytes->ed25519-public-key (ed25519-private-key->spki private-key)))

(define artifact
  (update-artifact 'windows 'x64 "https://updates.example/app.zip"
                   (make-string 64 #\a) 4 'zip '() #f))

(define manifest
  (update-manifest "UPDATEDUMMY" "0.2.0" 2 'stable
                   "2026-01-01T00:00:00Z" "0.1.0" "0.1.0"
                   #t 100 (list artifact)))

(define (signed-bytes key key-id)
  (define out (open-output-bytes))
  (write-signed-manifest manifest key key-id out)
  (get-output-bytes out))

(define signed (signed-bytes private-key "test-key"))

(check-equal?
 (update-manifest-version
  (verify-signed-manifest (open-input-bytes signed) public-key #:key-id "test-key"))
 "0.2.0")

;; The wrapper key id must be the id the client pinned.
(check-exn #rx"key"
           (lambda ()
             (verify-signed-manifest (open-input-bytes signed)
                                     public-key
                                     #:key-id "other-key")))

;; Any payload change invalidates the signature, even when the JSON stays
;; well-formed.
(define wrapper (read-json (open-input-bytes signed)))
(define tampered
  (hash-set wrapper 'payload
            (bytes->base64-string
             (bytes-append (base64-string->bytes (hash-ref wrapper 'payload))
                           #" "))))
(check-exn exn:fail?
           (lambda ()
             (verify-signed-manifest (open-input-bytes (jsexpr->bytes tampered))
                                     public-key
                                     #:key-id "test-key")))

;; A manifest signed by a key the application does not trust is refused.
(check-exn #rx"verification failed"
           (lambda ()
             (verify-signed-manifest
              (open-input-bytes (signed-bytes (generate-ed25519-private-key) "test-key"))
              public-key
              #:key-id "test-key")))

;; Once a real key is pinned, it must be the raw 32-byte form the updater
;; embeds. An empty placeholder is the pre-key state and fails closed at
;; runtime through `update-configured?`.
(define-runtime-path config-path "../shared/update.rktd")
(define pinned
  (hash-ref (call-with-input-file config-path read) 'public-key-base64))
(when (non-empty-string? pinned)
  (check-equal? (bytes-length (base64-string->bytes pinned)) 32
                "shared/update.rktd public-key-base64 must be the raw 32-byte key"))
UPDATE-TEST
  )

(define (starter-key-script name)
  (format
   #<<KEYS
#!/usr/bin/env bash
# Generate the Ed25519 update-signing key pair and pin the public half in
# shared/update.rktd. The private key stays on this machine and never enters
# the repository: back it up offline, and copy the printed "GitHub secret"
# line into the repository secret UPDATE_ED25519_PRIVATE_KEY_B64.
#
# Usage: scripts/update-keys.sh [private-key-path] [key-id]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KEY_PATH="${1:-$HOME/.~a/update-signing-key.pem}"
KEY_ID="${2:-~a-$(date +%Y-%m)}"

exec raco rivet update-keys --key "$KEY_PATH" --key-id "$KEY_ID" \
  --pin-config "$ROOT/shared/update.rktd"
KEYS
   name name))

(define (starter-manifest-script name)
  (format
   #<<MANIFEST
#!/usr/bin/env bash
# Build and sign update-manifest.json for a release. Signing, hashing and
# schema validation live in `raco rivet sign-manifest`; this wrapper fixes
# the four feed artifacts and refuses a signing key that does not pair with
# the public key pinned in shared/update.rktd.
#
#   scripts/make-update-manifest.sh <tag> <dist-dir> <private-key-der>
#
#   <tag>               release tag, e.g. v0.1.0 (must match VERSION)
#   <dist-dir>          directory holding the release artifacts
#   <private-key-der>   PKCS#8 DER file decoded from UPDATE_ED25519_PRIVATE_KEY_B64
#
# The DMG, MSI, deb, rpm and AppImage outputs are human installers; only the
# portable archives below are update-feed payloads.
set -euo pipefail

TAG="${1:?usage: make-update-manifest.sh <tag> <dist-dir> <private-key-der>}"
DIST="${2:?usage: make-update-manifest.sh <tag> <dist-dir> <private-key-der>}"
KEY="${3:?usage: make-update-manifest.sh <tag> <dist-dir> <private-key-der>}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="$ROOT/shared/update.rktd"
DIST="$(cd "$DIST" && pwd)"
cd "$ROOT"

VERSION="${TAG#v}"
[[ "$VERSION" == "$(tr -d '[:space:]' < VERSION)" ]] || {
  echo "error: tag $TAG does not match VERSION" >&2
  exit 1
}
[[ -f "$KEY" ]] || { echo "error: missing signing key $KEY" >&2; exit 1; }

APP_ID="$(sed -nE 's/.*\(identifier \. "([^"]+)"\).*/\1/p' rivet.rktd | head -n1)"
BUILD="$(sed -nE 's/.*\(build \. ([0-9]+)\).*/\1/p' rivet.rktd | head -n1)"
PUBLIC_B64="$(sed -nE 's/.*\(public-key-base64 \. "([^"]*)"\).*/\1/p' "$CONFIG" | head -n1)"
KEY_ID="$(sed -nE 's/.*\(key-id \. "([^"]*)"\).*/\1/p' "$CONFIG" | head -n1)"
[[ -n "$APP_ID" && -n "$BUILD" ]] || {
  echo "error: could not read identifier/build from rivet.rktd" >&2
  exit 1
}
[[ "$PUBLIC_B64" =~~ ^[A-Za-z0-9+/]{43}=$ && -n "$KEY_ID" ]] || {
  echo "error: shared/update.rktd has no pinned public key; run scripts/update-keys.sh first" >&2
  exit 1
}

# Trust-root guard: the SPKI DER of an Ed25519 key is a fixed 12-byte header
# plus the raw 32-byte key. `raco rivet sign-manifest --public-key` verifies
# the written feed against this file and deletes it when the keys do not
# pair, so a release can never ship a feed installed clients reject.
STAGE="${TMPDIR:-/tmp}"
PUB_DER="$(mktemp "$STAGE/~a-pub-XXXXXX.der")"
trap 'rm -f "$PUB_DER"' EXIT
{
  printf '\x30\x2a\x30\x05\x06\x03\x2b\x65\x70\x03\x21\x00'
  printf '%s' "$PUBLIC_B64" | base64 --decode
} > "$PUB_DER"

raco rivet check-release-version "$TAG"

ARGS=()
for artifact in macos:arm64:zip:macos-arm64.zip \
                macos:x64:zip:macos-x64.zip \
                windows:x64:zip:windows-x64.zip \
                linux:x64:targz:linux-x64.tar.gz; do
  IFS=: read -r platform arch installer file <<< "$artifact"
  path="$DIST/~a-$VERSION-$file"
  [[ -s "$path" ]] || { echo "error: missing feed artifact $path" >&2; exit 1; }
  ARGS+=(--artifact "$platform:$arch:$installer:$path")
done

raco rivet sign-manifest \
  --application-id "$APP_ID" \
  --version "$VERSION" \
  --build "$BUILD" \
  --channel stable \
  --base-url "${RELEASE_ASSET_BASE_URL:-https://github.com/${GITHUB_REPOSITORY:?set GITHUB_REPOSITORY or RELEASE_ASSET_BASE_URL}/releases/download/$TAG}" \
  --key-id "$KEY_ID" \
  --private-key "$KEY" \
  --public-key "$PUB_DER" \
  --output "$DIST/update-manifest.json" \
  --rollback-allowed \
  "${ARGS[@]}"

echo "manifest: $DIST/update-manifest.json (key-id $KEY_ID)"
MANIFEST
   name name))

(define (starter-release-workflow name pin racket-version)
  (format
   #<<RELEASE
# Generated by Rivet. Keep the Rivet pin identical to .github/workflows/native.yml.
#
# Builds every declared platform on a `v*` tag, signs update-manifest.json
# with the repository secret UPDATE_ED25519_PRIVATE_KEY_B64 and publishes a
# draft GitHub release. Promote the draft to Latest only after clean-install,
# upgrade and recovery checks on each platform.
#
# Repository secrets this workflow consumes:
#   UPDATE_ED25519_PRIVATE_KEY_B64   update-feed signing key
#                                    (scripts/update-keys.sh prints the value)
#   DEVELOPER_ID_P12_B64, DEVELOPER_ID_P12_PASSWORD,
#   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8_B64
#                                    macOS Developer ID signing and notarization.
#                                    A tag release without them fails instead of
#                                    shipping an ad-hoc signed build.
name: Release

on:
  push:
    tags: ['v*']
  workflow_dispatch:

permissions:
  contents: write

concurrency:
  group: release-${{ github.ref }}
  cancel-in-progress: false

env:
  RIVET_PIN: ~a

jobs:
  preflight:
    name: Verify version and update signing key
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: Bogdanp/setup-racket@v1.15
        with:
          architecture: x64
          distribution: full
          variant: CS
          version: '~a'
      - run: raco pkg install --auto --no-docs 'https://github.com/turlamai-labs/rivet.git#~a'
      - name: Version preflight (VERSION == rivet.rktd == tag)
        run: raco rivet check-release-version "${{ github.ref_name }}"
      - name: Update trust-root test
        run: raco test tests/update-test.rkt
      - name: Prove the signing key pairs with the pinned public key
        env:
          UPDATE_ED25519_PRIVATE_KEY_B64: ${{ secrets.UPDATE_ED25519_PRIVATE_KEY_B64 }}
        run: |
          set -euo pipefail
          if [[ -z "${UPDATE_ED25519_PRIVATE_KEY_B64:-}" ]]; then
            echo "::error::UPDATE_ED25519_PRIVATE_KEY_B64 is required; refusing to release without a signed update feed"
            exit 1
          fi
          KEY="$RUNNER_TEMP/update-signing-key.der"
          STUBS="$RUNNER_TEMP/stubs"
          mkdir -p "$STUBS"
          printf '%s' "$UPDATE_ED25519_PRIVATE_KEY_B64" | base64 --decode > "$KEY"
          VERSION="${GITHUB_REF_NAME#v}"
          for artifact in macos-arm64.zip macos-x64.zip windows-x64.zip linux-x64.tar.gz; do
            printf '~a signing preflight stub\n' > "$STUBS/~a-$VERSION-$artifact"
          done
          # make-update-manifest.sh refuses a key that does not pair with the
          # public key pinned in shared/update.rktd.
          bash scripts/make-update-manifest.sh "$GITHUB_REF_NAME" "$STUBS" "$KEY"
          rm -f "$KEY"

  macos:
    needs: [preflight]
    name: macOS (${{ matrix.arch }})
    runs-on: ${{ matrix.runner }}
    strategy:
      fail-fast: false
      matrix:
        include:
          - { arch: arm64, runner: macos-latest, racket-arch: arm64 }
          - { arch: x64, runner: macos-15, racket-arch: x64 }
    env:
      MACOS_SIGNING_CONFIGURED: ${{ secrets.DEVELOPER_ID_P12_B64 != '' && secrets.ASC_KEY_P8_B64 != '' }}
      IS_TAG_RELEASE: ${{ startsWith(github.ref, 'refs/tags/v') }}
    steps:
      - uses: actions/checkout@v7
      - uses: Bogdanp/setup-racket@v1.15
        with:
          architecture: ${{ matrix.racket-arch }}
          distribution: full
          variant: CS
          version: '~a'
      - run: raco pkg install --auto --no-docs 'https://github.com/turlamai-labs/rivet.git#~a'
      - name: Version preflight
        run: raco rivet check-release-version "${{ github.ref_name }}"
      - name: Provision Developer ID certificate
        if: env.MACOS_SIGNING_CONFIGURED == 'true'
        env:
          DEVELOPER_ID_P12_B64: ${{ secrets.DEVELOPER_ID_P12_B64 }}
          DEVELOPER_ID_P12_PASSWORD: ${{ secrets.DEVELOPER_ID_P12_PASSWORD }}
        run: |
          set -euo pipefail
          P12="$RUNNER_TEMP/developer-id.p12"
          KEYCHAIN="$RUNNER_TEMP/build.keychain-db"
          KEYCHAIN_PASSWORD="$(openssl rand -hex 24)"
          printf '%s' "$DEVELOPER_ID_P12_B64" | base64 --decode > "$P12"
          security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
          security set-keychain-settings -lut 21600 "$KEYCHAIN"
          security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
          security import "$P12" -k "$KEYCHAIN" -P "$DEVELOPER_ID_P12_PASSWORD" -T /usr/bin/codesign
          security set-key-partition-list -S apple-tool:,apple: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" > /dev/null
          security list-keychains -s "$KEYCHAIN" $(security list-keychains | tr -d '"')
          rm -f "$P12"
          IDENTITY_NAME="$(security find-identity -v -p codesigning "$KEYCHAIN" | grep 'Developer ID Application' | head -1 | sed -E 's/^[^"]*"(.*)"$/\1/')"
          test -n "$IDENTITY_NAME"
          {
            echo "RIVET_MACOS_SIGN_IDENTITY=$IDENTITY_NAME"
            echo "RIVET_MACOS_NOTARY_PROFILE=ASC_NOTARY"
          } >> "$GITHUB_ENV"
      - name: Store notarytool keychain profile
        if: env.MACOS_SIGNING_CONFIGURED == 'true'
        env:
          ASC_KEY_ID: ${{ secrets.ASC_KEY_ID }}
          ASC_ISSUER_ID: ${{ secrets.ASC_ISSUER_ID }}
          ASC_KEY_P8_B64: ${{ secrets.ASC_KEY_P8_B64 }}
        run: |
          set -euo pipefail
          P8="$RUNNER_TEMP/asc-api-key.p8"
          printf '%s' "$ASC_KEY_P8_B64" | base64 --decode > "$P8"
          xcrun notarytool store-credentials ASC_NOTARY \
            --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --key "$P8"
          rm -f "$P8"
      # DMG + portable zip. With the credentials above `raco rivet release`
      # Developer ID-signs, notarizes, staples and re-verifies inside rivet.
      - name: Release (Developer ID signed, notarized)
        if: env.MACOS_SIGNING_CONFIGURED == 'true'
        run: raco rivet release --without-updates
      - name: Release (development signing, dispatch only)
        if: env.MACOS_SIGNING_CONFIGURED != 'true' && env.IS_TAG_RELEASE != 'true'
        run: raco rivet release --without-updates --development
      - name: Tag releases require signing credentials
        if: env.MACOS_SIGNING_CONFIGURED != 'true' && env.IS_TAG_RELEASE == 'true'
        run: |
          echo "::error::Tag releases must be production-signed: set DEVELOPER_ID_P12_B64, DEVELOPER_ID_P12_PASSWORD, ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8_B64 on this repository before tagging."
          exit 1
      - name: Checksums
        run: |
          set -euo pipefail
          cd dist
          for f in ~a-*; do
            [[ -f "$f" && "$f" != *.sha256 ]] || continue
            shasum -a 256 "$f" > "$f.sha256"
          done
      - uses: actions/upload-artifact@v7
        with:
          name: macos-${{ matrix.arch }}
          path: dist/~a-*

  windows:
    needs: [preflight]
    name: Windows (x64)
    runs-on: windows-latest
    steps:
      - uses: actions/checkout@v7
      - uses: Bogdanp/setup-racket@v1.15
        with:
          architecture: x64
          distribution: full
          variant: CS
          version: '~a'
      - run: raco pkg install --auto --no-docs 'https://github.com/turlamai-labs/rivet.git#~a'
        shell: bash
      - name: Install WiX (MSI toolchain)
        run: dotnet tool install --global wix --version 5.0.2
        shell: bash
      - name: Version preflight
        run: raco rivet check-release-version "${{ github.ref_name }}"
        shell: bash
      # MSI + portable zip. Windows binaries are not Authenticode-signed;
      # SmartScreen may warn on first launch.
      - name: Release (MSI + portable zip)
        run: raco rivet release --without-updates --development
        shell: bash
      - name: Checksums
        run: |
          set -euo pipefail
          cd dist
          for f in ~a-*; do
            [[ -f "$f" && "$f" != *.sha256 ]] || continue
            sha256sum "$f" > "$f.sha256"
          done
        shell: bash
      - uses: actions/upload-artifact@v7
        with:
          name: windows
          path: dist/~a-*

  linux:
    needs: [preflight]
    name: Linux (x64)
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7
      - name: Set up embeddable Racket CS
        uses: turlamai-labs/rivet/.github/actions/setup-embed-racket@~a
      - name: Install GTK4, WebKitGTK and packaging tooling
        run: |
          sudo apt-get update
          sudo apt-get install --yes \
            libgtk-4-dev libadwaita-1-dev libjson-glib-dev libsecret-1-dev \
            libglib2.0-dev libwebkitgtk-6.0-dev \
            cmake ninja-build pkg-config file \
            rpm desktop-file-utils
      - run: raco pkg install --auto --no-docs 'https://github.com/turlamai-labs/rivet.git#~a'
      - name: Version preflight
        run: raco rivet check-release-version "${{ github.ref_name }}"
      # tar.gz (update payload) + deb + rpm + AppImage + portable zip.
      - name: Release (tar.gz + deb + rpm + AppImage + portable zip)
        env:
          APPIMAGE_EXTRACT_AND_RUN: '1'
        run: raco rivet release --without-updates --development
      - name: Checksums
        run: |
          set -euo pipefail
          cd dist
          for f in ~a-*; do
            [[ -f "$f" && "$f" != *.sha256 ]] || continue
            sha256sum "$f" > "$f.sha256"
          done
      - uses: actions/upload-artifact@v7
        with:
          name: linux
          path: dist/~a-*

  publish:
    needs: [macos, windows, linux]
    name: Publish draft release
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: Bogdanp/setup-racket@v1.15
        with:
          architecture: x64
          distribution: full
          variant: CS
          version: '~a'
      - run: raco pkg install --auto --no-docs 'https://github.com/turlamai-labs/rivet.git#~a'
      - uses: actions/download-artifact@v7
        with:
          path: artifacts
          merge-multiple: true
      - name: Sign the update feed and publish
        env:
          GH_TOKEN: ${{ github.token }}
          UPDATE_ED25519_PRIVATE_KEY_B64: ${{ secrets.UPDATE_ED25519_PRIVATE_KEY_B64 }}
        run: |
          set -euo pipefail
          VERSION="${GITHUB_REF_NAME#v}"
          mkdir -p dist
          mv artifacts/~a-* dist/
          if [[ -f shared/update.rktd ]]; then
            # The updater trusts only Ed25519-signed manifests; never publish
            # a release whose feed clients cannot verify.
            if [[ -z "${UPDATE_ED25519_PRIVATE_KEY_B64:-}" ]]; then
              echo "::error::UPDATE_ED25519_PRIVATE_KEY_B64 is required; refusing to publish without a signed update manifest"
              exit 1
            fi
            KEY="$RUNNER_TEMP/update-signing-key.der"
            printf '%s' "$UPDATE_ED25519_PRIVATE_KEY_B64" | base64 --decode > "$KEY"
            bash scripts/make-update-manifest.sh "$GITHUB_REF_NAME" dist "$KEY"
            rm -f "$KEY"
            test -s dist/update-manifest.json
          fi
          (cd dist && cat *.sha256 | LC_ALL=C sort -k2 > SHA256SUMS && sha256sum -c SHA256SUMS)
          gh release create "$GITHUB_REF_NAME" \
            --draft \
            --title "~a $VERSION" \
            --generate-notes \
            dist/*
RELEASE
   pin racket-version pin name name
   racket-version pin name name
   racket-version pin name name
   pin pin name name
   racket-version pin name name))

(define starter-readme-install
  (string-append
   #<<INSTALL

## Install

- **Release assets**: No release assets have been published yet. `release.yml` builds every platform on a `v*` tag and publishes a draft GitHub release; promote it to Latest only after clean-install, upgrade and recovery checks on each declared platform.
- **Verify downloads**: every published asset has a `.sha256` sidecar and is listed in `SHA256SUMS` (`sha256sum -c SHA256SUMS`).
- **From source**: `raco pkg install --auto rivet`, then `raco rivet build` and `raco rivet package` in this repository.
INSTALL
   ))
(define starter-agents-release
  #<<AGENTS-RELEASE

## Release and updates

- `.github/workflows/release.yml` builds every platform on a `v*` tag, signs the update feed with the repository secret `UPDATE_ED25519_PRIVATE_KEY_B64` and publishes a draft release. Never publish without the signing secret; a tag release without the macOS signing secrets fails instead of shipping an ad-hoc build.
- Bump the version in `rivet.rktd` and `VERSION` together, then run `raco rivet check-release-version` (CI runs it on every push).
- The update trust root is `shared/update.rktd`: `feed-url`, `public-key-base64` and `key-id`. `scripts/update-keys.sh` generates the key pair and pins the public half; `scripts/make-update-manifest.sh` refuses a signing key that does not pair with it. The private key never enters the repository.
- `tests/update-test.rkt` proves manifest verification and rejection paths; keep it green in CI.
AGENTS-RELEASE
  )

(define starter-updates-readme
  (string-append
   "\n## Online updates (generated)\n\n"
   "`app/update.rkt` checks and downloads a signed update into the shared\n"
   "`shared/update.rktd` feed before any native installation. Run\n"
   "`scripts/update-keys.sh` to generate the signing key pair and pin the public\n"
   "key; fill in `feed-url` with the `https` URL that will serve\n"
   "`update-manifest.json`. Until then the module fails closed with a clear\n"
   "message.\n\n"
   "The generated module stops at a verified download. Installation, restart,\n"
   "consent and rollback stay in each native host: use MsiHandoff on Windows,\n"
   "AppImageHandoff on Linux, and RivetUpdate on macOS. See\n"
   "https://github.com/turlamai-labs/rivet/blob/main/docs/release-and-updates.md.\n"))

(define (write-executable-script path text)
  (write-text path text)
  (unless (eq? (system-type 'os) 'windows)
    (file-or-directory-permissions path #o755)))

(define (create-project! name [parent (current-directory)]
                        #:with-updates? [with-updates? #t])
  (unless (safe-project-name? name)
    (raise-arguments-error 'rivet-new
                           "invalid project name; use letters, digits, '-' or '_'"
                           "name"
                           name))
  (define root (build-path parent name))
  (when (or (directory-exists? root) (file-exists? root))
    (raise-arguments-error 'rivet-new "destination already exists" "path" root))

  (make-directory* root)
  (define pin
    (let ([release (installed-rivet-release-version)])
      (if release (string-append "v" release) "main")))
  (write-text (build-path root "README.md")
              (string-append (starter-readme name)
                             (if with-updates? starter-updates-readme "")
                             starter-readme-install))
  (write-text (build-path root "AGENTS.md")
              (string-append starter-agents starter-agents-release))
  (write-text
   (build-path root "rivet.rktd")
   (format
    "#hasheq((name . ~s) (display-name . ~s) (publisher . ~s) (version . ~s) (build . ~s) (identifier . ~s) (release-channel . stable) (url-schemes . ()) (file-associations . ()) (resources . ~s) (device-rpcs . ()) (macos-min-version . ~s) (windows-min-version . ~s) (cli . \"app/cli.rkt\") (backend . \"app/backend.rkt\") (module . \"backend\") (entry . \"start\") (protocol . 1))\n"
    name
    name
    name
    default-project-version
    default-project-build
    (default-project-identifier name)
    (if with-updates? '("shared") '())
    default-macos-min-version
    default-windows-min-version))
  (write-text (build-path root "rivet-acceptance.rktd") acceptance-template)
  (write-text (build-path root "VERSION")
              (string-append default-project-version "\n"))
  (write-text (build-path root ".github" "workflows" "native.yml")
              (starter-ci-workflow))
  (write-text (build-path root ".github" "workflows" "release.yml")
              (starter-release-workflow name pin (version)))
  (write-executable-script (build-path root "scripts" "update-keys.sh")
                           (starter-key-script name))
  (write-executable-script (build-path root "scripts" "make-update-manifest.sh")
                           (starter-manifest-script name))
  (write-text (build-path root "app" "backend.rkt") backend-template)
  (write-text (build-path root "app" "cli.rkt") starter-cli-module)
  (write-text (build-path root "tests" "smoke.rkt")
              starter-smoke-test)
  (write-text (build-path root "tests" "update-test.rkt") starter-update-test)
  (when with-updates?
    (write-text (build-path root "app" "update.rkt") starter-update-module)
    (write-text (build-path root "shared" "update.rktd")
                starter-update-config))
  (write-text
   (build-path root ".gitignore")
   (string-append
    ".rivet/\n"
    "build/\n"
    "dist/\n"
    "windows/Generated Files/\n"
    "windows/obj/\n"
    "windows/RivetHost/\n"
    "macos-host/.build/\n"
    "ios-host/runtime/\n"
    "ios-host/res/\n"
    "ios-host/DerivedData/\n"
    ".DS_Store\n"))

  (define windows-template (build-path (simplify-path rivet-root #t) "platform" "windows" "host"))
  (unless (directory-exists? windows-template)
    (error 'rivet-new "Windows host template is missing: ~a" windows-template))
  (copy-directory/files windows-template (build-path root "windows"))

  (define macos-template (build-path (simplify-path rivet-root #t) "platform" "macos" "host"))
  (unless (directory-exists? macos-template)
    (error 'rivet-new "macOS host template is missing: ~a" macos-template))
  ;; Keep the app host directory distinct from Rivet's own platform/macos
  ;; package. SwiftPM uses the final path element as local package identity.
  (copy-directory/files macos-template (build-path root "macos-host"))

  (define linux-template (build-path (simplify-path rivet-root #t) "platform" "linux" "host"))
  (unless (directory-exists? linux-template)
    (error 'rivet-new "Linux host template is missing: ~a" linux-template))
  (copy-directory/files linux-template (build-path root "linux"))

  ;; The standalone iOS host builds through `raco rivet build --ios` once
  ;; the pb toolchain environment is exported; a fresh project carries the
  ;; Xcode project so the desktop-first workflow is unchanged.
  (define ios-template (build-path (simplify-path rivet-root #t) "platform" "ios" "host"))
  (unless (directory-exists? ios-template)
    (error 'rivet-new "iOS host template is missing: ~a" ios-template))
  (copy-directory/files ios-template (build-path root "ios-host"))
  ;; A fresh project starts with a usable compatibility gate. Builds never
  ;; rewrite this source-controlled baseline; applications update it only when
  ;; an API change is deliberate.
  (write-schema-snapshot! (load-project root) (build-path root "rivet-schema.json"))
  root)
