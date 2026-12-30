# Project configuration

**English** · [简体中文](configuration.zh-CN.md)

A Rivet application is configured by the `rivet.rktd` file at the project root.

New projects created with `raco rivet new` include explicit release identity and deployment-target metadata. Projects created with Rivet 0.1 remain valid: missing optional fields receive backwards-compatible defaults.

Example:

```racket
#hasheq(
  (name . "hello")
  (display-name . "hello")
  (publisher . "Example Company")
  (version . "0.1.0")
  (build . 1)
  (identifier . "dev.rivet.hello")
  (release-channel . stable)
  (url-schemes . ("hello"))
  (file-associations . (#hasheq((extension . ".hello")
                                (description . "Hello Document"))))
  (resources . ("assets" "locales/en.json"))
  (device-rpcs . (current-score refresh-score))
  (windows-icon . "branding/app.ico")
  (macos-icon . "branding/app.icns")
  (dmg-background . "branding/dmg-background.png")
  (windows-license . "branding/license-page.rtf")
  (windows-installer-bitmaps . (hasheq 'banner "branding/wizard-banner.bmp"
                                       'dialog "branding/wizard-dialog.bmp"))
  (macos-min-version . "14.0")
  (windows-min-version . "10.0.19041.0")
  (backend . "app/backend.rkt")
  (module . "backend")
  (entry . "start")
  (protocol . 1))
```

## Required settings

- `name` — installer-safe ASCII project slug: first character must be a letter or digit; following characters may be letters, digits, `.`, `_` or `-`. Use `display-name` for spaces or localized user-facing names. Separators, `..` path traversal, and control characters are rejected before packaging.
- `backend` — relative path to the Racket backend module.
- `module` — backend module name used by the embedded runtime.
- `entry` — exported backend entry function.
- `protocol` — Rivet project protocol version. Current Rivet supports protocol `1`.

## Release metadata

- `display-name` — user-visible application name. Defaults to `name` for legacy projects.
- `publisher` — human-readable publisher used by Windows installer metadata and Apps & Features. Defaults to `display-name` for legacy projects; do not use the reverse-DNS `identifier` here. Both `publisher` and `display-name` accept Unicode but reject CR/LF, tabs and other control or line-separator characters, preventing malformed installer and Linux desktop metadata.
- `version` — application release version. Defaults to `0.1.0` for legacy projects.
- `build` — positive signed 64-bit integer build number. Defaults to `1` for legacy projects.
- `identifier` — application/bundle identifier. Legacy projects derive `dev.rivet.<name>`.

These values feed packaging metadata and generated native constants instead of
being duplicated in platform templates. Swift and Kotlin expose them on
`RivetGeneratedConfig`; C++ exposes `kDisplayName`, `kVersion`, `kBuild`,
`kIdentifier`, and `kReleaseChannel` beside the generated module/entry names.
The generated macOS host uses `displayName` for its `WindowGroup` title.

The build also stages this identity for backend code. Require `rivet/app-info`
(or the aggregate `rivet` module) instead of hardcoding a second version:

```racket
(require rivet/app-info)

(define current-version (app-version))
(define update-channel (app-release-channel))
```

`current-app-info` returns all six fields as an `app-info` value. The
convenience procedures `app-name`, `app-display-name`, `app-version`,
`app-build`, `app-identifier`, and `app-release-channel` read the same staged
metadata. Missing or malformed metadata fails explicitly; Rivet does not guess
release identity from the executable name.

## Distribution and activation metadata

- `release-channel` — `stable`, `beta`, or `dev`; defaults to `stable`. The value is signed into update manifests and must match the client's selected channel.
- `url-schemes` — a list of RFC 3986 scheme names. Packaging registers these with the native OS; the native host receives activations.
- `file-associations` — a list of hashes with an `extension` beginning with `.` and an optional `description`. Packaging emits native document/installer metadata.

These settings describe native registration only. They do not add messages to RVT1 or create a shared UI abstraction.

## Companion-device API

- `device-rpcs` — an explicit list of backend RPC symbols exposed through the
  generated companion API. It defaults to the empty list, so upgrading
  an existing project does not expose backend methods to another device.

Every name must identify a declared RPC and fit the bounded RivetDevice route
syntax. Selected argument/result types must be companion-compatible; `Any` is
rejected. Generation produces Swift request types, typed
`RivetDeviceClient` methods, and `RivetDeviceRouter.registerGeneratedBackend`,
plus a Kotlin `RivetDeviceAPI` wrapper over the authenticated Android
`RivetClient`. The Kotlin wrapper contains only the allowlisted methods; the
desktop gateway remains the authoritative scope check even if application
code bypasses generated clients.
The exported names are included in `rivet-schema.json`: removing one is a
breaking change, while adding one is compatible. See
[typed device communication](device-communication.md).

## Generated native state keys

- `cpp-state-keys` — optional boolean, default `#f`. Set to `#t` to emit
  typed `rivet_app::state_key_<name>()` factories in the Windows and Linux
  generated headers. These reuse the schema's existing encoders and decoders.
- `swift-state-keys` — optional boolean, default `#f`. Set to `#t` to emit
  `RivetStates` typed keys when the Swift target imports the current RivetUI
  module. See [Swift state management](swift-state-store.md).

Add the chosen entries to the existing `rivet.rktd` hash and run
`raco rivet generate`. Commit the resulting generated clients;
`raco rivet generate --check` verifies freshness. Both options require a
Rivet runtime containing the corresponding state API. Neither changes the
wire protocol or automatically subscribes to backend events.

## macOS bundle localizations

Apps whose in-app strings already follow the user language declare

```
(macos-localizations "zh-Hans" "en")
```

in `rivet.rktd` (BCP 47 identifiers). Without a declaration the bundle
builds byte-identical to before, and AppKit renders every system-provided
string — About / Hide / Quit, standard alerts, SwiftUI navigation
tooltips — in the development region's language. With the declaration,
`CFBundleLocalizations` lands in Info.plist and packaging stages marker
`Contents/Resources/<lang>.lproj/InfoPlist.strings` files before signing
(no re-sign needed), so `CFBundleCopyBundleLocalizations` resolves the
user's language and the system chrome localizes to match the in-app
strings. Only declare languages the application itself already ships.

## Application resources and icons

- `resources` — a list of project-relative files or directories copied into the application resource root while preserving their relative paths. Generated/control roots (`.git`, `.rivet`, `build`, and `dist`) and symbolic links are rejected so a release cannot accidentally capture repository metadata, stale output, or files outside the project.
- `windows-icon` — an optional project-relative `.ico` file compiled into newly generated Windows hosts. A build without the key warns: the exe then ships without an embedded icon.
- `macos-icon` — an optional project-relative `.icns` file copied into the app bundle and declared through `CFBundleIconFile`. A package without the key warns: the bundle then ships without a Dock/Finder icon.
- `linux-icon` — an optional project-relative `.png` file installed as the desktop icon (`/usr/share/pixmaps`, referenced by the generated `.desktop` entry) and used as the AppImage top-level icon. AppImage packaging fails closed without it; deb and rpm warn and install without a desktop icon when the key is omitted.
- `linux-desktop-id` — an optional reverse-DNS basename for the installed `.desktop`
  file, for example `org.example.MyApp`. It defaults to the project name for
  compatibility with earlier installers. On Wayland this basename is the portal
  identity, so set it when the app uses GNOME `GlobalShortcuts` or another
  identity-sensitive portal. The value must match
  `^[A-Za-z][A-Za-z0-9_-]*(\.[A-Za-z][A-Za-z0-9_-]*)+$`.
- `linux-binary-name` — an optional installed executable name, for example
  `fulcrum`. It defaults to `RivetHost` so existing projects build unchanged,
  and must match `^[A-Za-z0-9][A-Za-z0-9._-]*$`. The value flows through build,
  package, verify, the launch smoke and the generated `.desktop` entry.
- `windows-exe-name` — an optional Windows host executable name, for example
  `Iris`. It defaults to `RivetHost` so existing projects build unchanged,
  and must match `^[A-Za-z0-9][A-Za-z0-9._-]*$`. The value names the built
  `<name>.exe`, the signed package executable, the WiX installer's shortcut
  and protocol targets, and what `raco rivet verify` checks. The scaffold
  project file (`windows/RivetHost.vcxproj`) and the C++ namespace stay
  framework-owned; only the output is renamed.
- `linux-formats` — an optional subset of `("deb" "rpm" "appimage" "flatpak")` selecting which native Linux installer formats `raco rivet release` builds. The default builds deb, rpm, and AppImage; the signed tar.gz update payload is always produced regardless. Enabling `"flatpak"` additionally requires `flatpak-finish-args`.
- `flatpak-finish-args` — the Flatpak sandbox surface, required when `linux-formats` contains `"flatpak"`: a list of permissions such as `("--socket=x11" "--device=dri" "--share=ipc")`. Rivet deliberately supplies no defaults because the sandbox is a product security decision; an explicitly empty list is allowed for an application that needs no permissions.
- `flatpak-manifest` — an optional project-relative `.yml`/`.yaml` manifest that replaces the generated one verbatim. It runs in a staging directory containing the release tar.gz under its normal name and must use the project identifier as its `app-id`; use it only for a payload shape the generated module cannot express. Without it, Rivet generates the manifest from the project identity and its pinned runtime/module closure.
- `share-paths` — an optional list of absolute or project-relative paths that live on shared or mapped storage. `raco rivet doctor` reports each path's redirector state under `network-shares` and warns (`unreachable-network-share`) when a mapped drive is not `OK`, without touching the share. Products should also gate share-backed work on `rivet/share-watch`; see [diagnostics](diagnostics.md#windows-network-shares).
- `macos-resource-files` — a list of unique project-relative files copied verbatim into the macOS bundle's `Contents/Resources` root before signing. The motivating consumer is `InternetAccessPolicy.plist`: Little Snitch-class firewalls read it from the Resources root and surface its per-host purpose and deny consequences to the user. Names collide fail closed against rivet-managed bundle files (the packaged icon).
- `dmg-background` — an optional project-relative `.png` used as the DMG window background. Declaring it switches `raco rivet release` to the branded drag-to-install layout: the volume carries an `/Applications` symlink and the DMG window gets a fixed 660x400 geometry with both icons placed. Render the PNG at 1320x800 (2x of the window) so it stays sharp on Retina displays; the aspect ratio must match the window, and the packager downsamples the staged copy to 660x400 because Finder draws the backdrop at native pixel size without scaling it (anything else crops the layout). Keep the bottom ~28pt of the artwork clear (the window bounds include the title bar) and leave the icon-label spans free. Without the key the DMG stays a plain single-folder image.
- `windows-license` — an optional project-relative `.rtf` file shown on the MSI wizard's license page. Without the key, the release pipeline renders the repository `LICENSE` text (or `LICENSE.txt`/`COPYING`) into an RTF automatically; a project with neither ships a neutral notice pointing at the license that installs with the application.
- `windows-installer-bitmaps` — an optional hash with `banner` and `dialog` values naming project-relative `.bmp` files for the MSI wizard (493x58 and 493x312 respectively). Unset values keep the wizard's built-in artwork.

Packaged resources live under `app/` inside the platform resource root. Racket code should use `resource-path` from `rivet/resources` (also re-exported by `rivet`) instead of guessing an executable-relative path. The filename `rivet-app-info.rktd` at this root is reserved for Rivet's generated application identity:

```racket
(require rivet/resources)

(define defaults
  (call-with-input-file (resource-path "config" "defaults.rktd") read))
```

SwiftPM `resources` declarations in the macOS host package are incompatible
with packaging: `Bundle.module` looks for its bundle at the `.app` root next
to `Contents/`, which is unsealed content that `codesign` rejects, and the
generated bundle is not itself a codesignable bundle. `raco rivet package`
therefore fails closed when the Swift package declares resources. Migrate by
declaring the same data in `resources` above and reading it in native code
from `Contents/Resources/app`:

```swift
let root = Bundle.main.resourceURL   // Contents/Resources (packaged)
let dataURL = root!.appendingPathComponent("app/locales/en.json")
```

During `raco rivet dev`, the root is `.rivet/stage/app`. Windows and Linux packages keep it beside the executable as `app/`; macOS packages keep it at `Contents/Resources/app`. Native UI code can use those same platform-native locations. Set `RIVET_RESOURCE_ROOT` or parameterize `current-resource-root` only for tests and specialized hosts.

Product resources must be declared explicitly; Rivet does not infer a resource
contract from directory names. For example, a product that shares translations
and an emoji catalog across its native hosts should configure:

```racket
(resources . ("shared/i18n" "shared/emoji.json"))
```

The preserved paths are then `.rivet/stage/app/shared/i18n/...` during a build,
`app/shared/i18n/...` in Windows and Linux packages, and
`Contents/Resources/app/shared/i18n/...` in a macOS application. Native host
code should resolve that platform resource root and append the same
`shared/...` relative path. Do not copy product files into `stage/res`: `res`
is Rivet's embedded-backend area and contains `core.zo`, while `app` is the
verified application-resource contract. This explicit declaration keeps build,
package, and `raco rivet verify` behavior identical on all three platforms.

Projects created before this feature remain valid because all three settings are optional. To embed a Windows icon in an older generated host, add Rivet's conditional `RIVET_WINDOWS_ICON_RC` `ResourceCompile` item from the current host template or regenerate the host project while preserving application UI sources.

## Agent CLI

A product that agents and scripts should be able to drive declares an agent
CLI: a standalone program named `<name>-cli` that ships inside every package
next to the desktop app. It is a full Racket program with its own runtime,
so it runs headless, without the desktop app running, and without loading
the native host or WebView. The desktop app and the CLI share nothing but
the product's data directory and the operation code they both call.

- `cli` — a project-relative path to the CLI entry module (for example
  `"app/cli.rkt"`). The module runs from `(module+ main ...)` with
  `racket/cmdline`; `racket exe` turns it into the launcher. Optional:
  projects without the key package exactly as before.

One declaration covers `raco rivet package`, `raco rivet release`, every
installer format, and verification:

| Platform | Where the program lands |
| --- | --- |
| Windows | `<install dir>\<name>-cli\<name>-cli.exe` (runtime DLLs beside it); the MSI harvests the directory and appends `<install dir>\<name>-cli` to the machine PATH, removed again at uninstall |
| macOS | `<name>.app/Contents/MacOS/<name>-cli` (runtime under `Contents/lib`), signed and notarized with the app |
| Linux | `/opt/<name>/<name>-cli/bin/<name>-cli`, plus a `/usr/bin/<name>-cli` wrapper in the deb and rpm; Flatpak links it as `/app/bin/<name>-cli`; `Foo.AppImage --cli ...` runs it |

The CLI must answer `--help` with exit code 0; `raco rivet package` and
`release` run the packaged program once and fail the package if it does
not, so an installer never ships a CLI that cannot start. Size cost: the CLI
carries its own Racket runtime (about 20 MB on Windows, where the host
embeds its runtime as static data and cannot share one).

`raco rivet inspect --json` reports the declared entry, the shipped program
name, and the `--help` contract under the `cli` key, so an agent can
discover the CLI on an installed machine. The CLI and its runtime are
ordinary files inside the package, so they count toward every
`raco rivet measure size` artifact budget, and their only third-party
surface — the staged Racket runtime — is the Racket component the
generated SBOM and notices already list.

The CLI entry must not rely on `define-runtime-path` files: only the
launcher and its runtime are shipped, not the project's source tree. Read
shared data through the product's data-directory resolver (see below) or
ship it in `resources`.

## Window state

A generated host restores the window geometry the user left behind —
position, size, and the maximized flag — and saves it again on close, so a
desktop product reopens where it was. This is native-host behavior: it
runs before the backend boots and keeps no state in the Racket side.

| Platform | What persists | Where |
| --- | --- | --- |
| Windows | position, size, maximized (normal rectangle) | `<Roaming AppData>\<identifier>\window-state.json` |
| macOS | position, size | AppKit window autosave in user defaults |
| Linux | size, maximized | `$XDG_STATE_HOME/<identifier>/window-state.json` |

On Linux the compositor owns the window position under Wayland, so the
GTK host restores the size and the maximized flag and never guesses a
position. The Windows and Linux files share one closed schema
(`x`, `y`, `width`, `height`, `maximized`); a corrupt or unknown document
restores nothing. An existing project adds the same behavior by copying
the restore and save calls from the current host templates
(`restore_window_state` / `save_window_state` after the window is created
and on close).

## File drops

A generated host accepts files the user drops onto its window and records
them in a bounded native inbox — the same shape as the command-line
activation inbox. The scaffold never dispatches a backend call on its own:
accepting a drop records the item, and product logic decides what to do
with it.

| Platform | Surface | Record |
| --- | --- | --- |
| Windows | root grid `AllowDrop`, copy operation, `StorageItems` | `MainWindow::TakeDroppedFiles()` |
| macOS | `.dropDestination(for: URL.self)` on the window content | `AppModel.droppedFiles` |
| Linux | window-wide `GtkDropTarget` (`GDK_TYPE_FILE_LIST`, copy) | the `drop_inbox` member |

Each record is a UTF-8 file path. An empty or oversize path is rejected
whole — never truncated mid-character — and a full inbox drops the oldest
item, not the newest drop. The recipe for a product: after the backend is
ready, drain the inbox, validate each path — the user can drop anything,
so treat every item as untrusted input until checked — and forward the
accepted ones to the product's own typed Racket RPC. Dropping a file must
not implicitly open it: the scaffold only records the receipt and names
it in the status line.

## Custom fonts

A product's brand fonts ship through the existing `resources` declaration —
add the project's `fonts/` directory to the list — and every generated host
registers them at startup, process-scoped: nothing is installed for other
applications, and a missing or empty directory registers zero fonts. The
scan registers exactly the three desktop-embedded extensions, `.ttf`,
`.otf`, and `.ttc`, in filename order, so the families are available
deterministically on every platform.

How text resolves the families is per platform:

| Platform | Registration | Using the family |
| --- | --- | --- |
| Windows | `AddFontResourceExW` with `FR_PRIVATE` (GDI stack) | XAML text references the file: `FontFamily("ms-appx:///app/fonts/<file>#<Family Name>")` — WinUI 3 resolves `ms-appx` against the executable's directory for unpackaged apps (its own generated `App.xaml.g.h` hard-codes this provider), and DirectWrite does not enumerate private fonts |
| macOS | `CTFontManagerRegisterFontsForURL` with `.process` (CoreText) | `Font.custom("<Family Name>")` / AppKit family name — the process sees them like system fonts |
| Linux | fontconfig per-config app fonts (`FcConfigAppFontAddFile`; resolved with `dlopen`, no build-time header dependency) | GTK widgets and CSS `font-family: "<Family Name>"` through Pango |

Windows needs the distinction: the GDI registration covers menus, native
popups, and GDI/Win2D drawing, while XAML `FontFamily("Name")` resolves
through DirectWrite's system collection, which does not enumerate private
fonts — hence the file-reference form above.

## Application data directories

Resources are read-only and ship with the application. Mutable user data —
documents, preferences, caches, databases — is written at runtime by the
product, and Rivet deliberately provides no API for it: the location follows
each platform's convention and stays under the product's control.

- **Windows**: `%APPDATA%\<publisher>\<name>` (roaming; use `%LOCALAPPDATA%`
  for large caches).
- **macOS**: `~/Library/Application Support/<identifier>` (plus `~/Library/Caches/<identifier>`
  for purgeable caches).
- **Linux**: `$XDG_DATA_HOME/<identifier>` when `XDG_DATA_HOME` is set,
  otherwise `~/.local/share/<identifier>`; caches under
  `$XDG_CACHE_HOME` or `~/.cache`.

Never write into the user's home root, the install directory, or
`dist/`/`build/` (Rivet-owned generated roots). The application identifier
from `rivet.rktd` is the conventional directory name.

Products should keep one small, testable resolver for that directory and
honor an environment-variable override (for example `<PREFIX>_DATA_DIR`),
so acceptance suites can inject disposable roots instead of touching a
developer's real profile — see [product acceptance evidence](product-acceptance.md)
and the native-UI launch orchestration, both of which rely on that hook.
Write files atomically (write to a temporary file in the same directory,
then rename), and load defensively: a truncated or corrupt file is a reason
to fall back to defaults (and surface a diagnostic), not to crash on
startup.

## User-visible strings: shared/i18n

Projects that show user-facing strings keep one flat single source:
`shared/i18n/zh.json` and `shared/i18n/en.json`, each a flat
`string -> string` JSON object with identical key sets. Run
`raco rivet i18n` to verify that parity contract and regenerate the
embedded host tables (`windows/GeneratedI18n.hpp`,
`linux/GeneratedI18n.hpp`, and
`macos-host/Sources/RivetHost/GeneratedI18n.swift`). Hosts look a key up
through their shipped loaders (`rivet_app::i18n::tr` on Windows and
Linux, `GeneratedI18n.tr` on macOS): the active language, then the other
language, then the key itself — so a missing or untranslated key can
never silently render as another host's hardcoded copy. Stage the
`shared/i18n` directory through `resources` when other tooling reads the
raw JSON at runtime; the embedded tables are the authoritative runtime
source. `raco rivet doctor --release` fails when the parity contract
breaks or the embedded tables drift from the shared source, and the
command exits nonzero on any parity violation.

## Deployment targets

- `macos-min-version` — two- or three-component macOS deployment version, for example `14.0` or `14.1`. The backwards-compatible default is `14.0`.
- `windows-min-version` — four-component Windows platform version, for example `10.0.19041.0`. The backwards-compatible default is `10.0.19041.0`.

The project configuration is the application-level source of truth:

- `raco rivet build` passes `macos-min-version` to both the generated SwiftUI host and Rivet's Swift runtime package through `RIVET_MACOS_MIN_VERSION`.
- macOS packaging writes the same value to `LSMinimumSystemVersion` in the final app `Info.plist`.
- `raco rivet verify` reads `LSMinimumSystemVersion` back from the packaged app and rejects a mismatch.
- `raco rivet build` passes `windows-min-version` to MSBuild through `RIVET_WINDOWS_MIN_VERSION`; the generated WinUI project uses that value as `WindowsTargetPlatformMinVersion`.

Do not edit deployment targets directly in generated `Package.swift` or `RivetHost.vcxproj` files. Change `rivet.rktd` so build, package, verification, CI, and future tooling all observe the same value.

## Validation rules

`rivet.rktd` is validated when the project loads; a bad value is an error, not a
silent default. The non-obvious constraints are:

- `name`, `module`, `entry`, `display-name`, `publisher` and `version` are
  non-empty strings; `protocol` must be the integer `1`.
- `identifier` matches `^[A-Za-z0-9][A-Za-z0-9.-]*$`; use it for the
  reverse-DNS bundle/application ID, not for the human publisher.
- `build` is a positive signed 64-bit integer.
- `url-schemes` are RFC 3986 scheme names (`^[A-Za-z][A-Za-z0-9+.-]*$`).
- `file-associations` entries need an `extension` matching
  `^\.[A-Za-z0-9][A-Za-z0-9._-]*$`.
- `resources` and `macos-resource-files` are unique project-relative paths;
  `resources` rejects `.git`, `.rivet`, `build`, `dist` and symbolic links, and
  `macos-resource-files` rejects `..` segments.
- `device-rpcs` are unique symbols using `[A-Za-z0-9._-]`, at most 124 UTF-8
  bytes per name.
- `macos-localizations` is a non-empty, duplicate-free BCP 47 list such as
  `"zh-Hans"` and `"en"`.
- `windows-installer-bitmaps` accepts only the `banner` and `dialog` keys, each
  a project-relative `.bmp`.
- `linux-desktop-id` is reverse-DNS; `linux-binary-name` and
  `windows-exe-name` use `[A-Za-z0-9._-]` and cannot be empty.
- Icon and installer-art keys enforce their extensions (`.ico`, `.icns`,
  `.png`, `.rtf`, `.bmp`) and are project-relative.
- `cli` is a project-relative path; the file must exist when packaging.

## Compatibility

All release/deployment metadata above is optional when loading an older project. Rivet preserves the 0.1 behavior through centralized defaults, so upgrading the Rivet package does not require an immediate configuration migration.

New scaffolds write the values explicitly so application owners can review and intentionally change them.
