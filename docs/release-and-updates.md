# Release and updates

**English** · [简体中文](release-and-updates.zh-CN.md)

Rivet keeps distribution services outside RVT1. The application protocol and embedded Racket lifecycle do not know how an installer, update channel, or signing key works. Applications opt into `rivet/distribution`, while `raco rivet release` composes the existing build, package, platform signing, verification, installer, compliance, and update-manifest stages.

## Release command

Production releases require the platform signing configuration plus these update variables. Windows needs the Authenticode settings and macOS the Developer ID/notary settings; Linux needs `RIVET_LINUX_SIGN_PRIVATE_KEY` and `RIVET_LINUX_SIGN_KEY_ID` (see [production signing](production-signing.md)).

```text
RIVET_UPDATE_BASE_URL=https://downloads.example.com/my-app
RIVET_UPDATE_PRIVATE_KEY=/secure/path/update-ed25519-private.der
RIVET_UPDATE_KEY_ID=release-2026
RIVET_PREVIOUS_VERSION=1.4.2                 # optional rollback metadata
RIVET_MINIMUM_UPDATABLE_VERSION=1.0.0        # optional; defaults to 0.0.0
RIVET_UPDATE_ROLLOUT=100                     # optional; 0..100
```

Run `raco rivet release`. The result is a signed MSI on Windows, a signed/notarized DMG on macOS, or an Ed25519-signed self-contained `.tar.gz` on Linux, plus a versioned portable zip, channel manifest, CycloneDX SBOM, and `THIRD_PARTY_NOTICES.txt`. The signed channel always includes the portable zip; Windows also includes the exact MSI, and Linux includes the exact AppImage when that format is enabled. One feed therefore serves each supported install shape without deriving sibling URLs or trusting unsigned sidecars. DMG, deb, rpm, and tar.gz remain direct-download or package-manager artifacts. `release --development` exercises the same flow without production platform signing, but the update manifest still requires its independent Ed25519 key.

On Linux the release additionally builds native system installers: a `.deb` (dpkg-deb, unprivileged, installs under `/opt/<name>` with a desktop entry), an `.rpm` (rpmbuild BUILDROOT, distro-independent), an `.AppImage` (bundled GTK4 dependency closure, so the same file runs on older distributions), and an optional `.flatpak` bundle. Select the set with the `linux-formats` project setting. The signed tar.gz and portable zip are always retained as release assets. When AppImage is enabled, the signed manifest carries both the portable ZIP and AppImage entries, each with its exact URL, size, SHA-256, and installer kind; release also writes a human-facing `.AppImage.sha256` sidecar, but clients trust the signed feed. Package-manager installs upgrade through the package manager; AppImage installs use Rivet's verified atomic replacement.

A Flatpak bundle wraps the same verified tar.gz in the GNOME Platform 50 runtime. Rivet owns the runtime choice and the lz4/ncurses module pins (the payload's only `NEEDED` entries outside the runtime); the product declares its sandbox in `flatpak-finish-args` and may replace the manifest with `flatpak-manifest`. The bundle is built unprivileged with `--disable-rofiles-fuse`, carries the same versioned artifact name, and gets a `.sha256` sidecar. `flatpak-builder` strips the closure with `eu-strip`; hosts that install packages with `--no-install-recommends` need the `elfutils` package as well. Flatpak installs update through Flatpak remotes, so the bundle is deliberately not part of the signed self-update feed.

The native Debian and Fedora Wayland installer gates now create disposable
`XDG_DATA_HOME` and `XDG_CONFIG_HOME` sentinels before first install, and
assert they remain intact after first installation, rejected corrupt updates,
successful upgrades, downgrade/rollback handling and full removal. These are
framework-native package-manager checks, not proof of any consumer's data
migration or actual profile schema. AppImage packaging requires a `linux-icon` PNG in rivet.rktd — the format mandates a top-level icon and Rivet fails closed rather than shipping a placeholder.

Applications that deliberately ship without an online update channel can run `raco rivet release --without-updates`. The command still builds, packages, platform-signs, verifies, and emits the installer, SBOM, and third-party notices; it skips only the channel manifest and does not read any `RIVET_UPDATE_*` credentials. Combine it with `--development` to exercise the unsigned release flow before publisher credentials exist. Omitting `--without-updates` keeps the fail-closed behavior above: all three update settings are required, and a partial configuration is an error.

## Shared update toolchain

Products that publish their own release legs (a CLI next to the app, a legacy feed alias, or a hand-built artifact matrix) use three Rivet commands instead of maintaining their own update scripts:

- `raco rivet update-keys --key-id <id>` generates the Ed25519 keypair at `~/.<project>/update-signing-key.pem` (or `--key`), prints the DER base64 secret, the full SPKI hex, and the raw 32-byte hex for the verifier module, and refuses to overwrite without `--force`. `--json` emits the same fields for automation. Key ids are a trust-root decision, so the command never invents one.
- `raco rivet check-release-version [tag]` requires the `rivet.rktd` version to match `VERSION` (or `--version-file`) and the tag, accepts `v<version>-rc.N` only with `--allow-rc`, and checks that each `--carrier <file>` contains the version. This replaces the per-repo preview scripts, including the extra backend fallback carrier.
- `raco rivet sign-manifest` builds the signed channel manifest from explicitly named artifacts. It accepts DER or PEM private keys, a trailing `:<component>` discriminator (`app`, `cli`, `tool`), and `--alias <file>` for a byte-identical transition feed name. Products keep only their artifact naming and policy.

A product wrapper can therefore be a few lines: derive the version/build, call `check-release-version`, pass the artifact list to `sign-manifest`, and publish. Rivet never guesses a product's artifact matrix; that remains product knowledge.

Windows MSI CI now launches the executable from its real `Program Files`
installation after the first MSI install and checks native window readiness,
orderly close and process termination. A second acceptance launches the
installed v1 again and upgrades to v2 **while v1 remains running**, exercising
the real MSI/Restart Manager path. It requires completion without reboot
deferral, termination of the old executable, and the new installed payload.
Downgrade and uninstall checks remain. These gates do not simulate clicking
WiX Finish or prove every downstream product's single-instance or first-run
business behavior.

The Windows MSI native CI also performs a real closed-app `msiexec /fa`
repair after initial installed-app launch; it requires exit code 0 without
reboot deferral, intact installed payload, and unchanged disposable user data
outside the install directory. It repeats the user-data check across a
running-app upgrade and final full uninstall. These are generic framework
installer gates and do not replace each product's profile/data migration
acceptance.

Windows MSI setup defaults to the shorter WiX Minimal sequence: license
acceptance, progress, and Finish with the Launch option. The app installs to
Program Files under its stable product identity without prompting for a
directory on every normal installation. The MSI still owns only one Start Menu
shortcut and no unsolicited desktop icon; the product may set distinct
`windows-installer-bitmaps` for its own brand. This reduces routine steps
without replacing Microsoft signing, correct elevation or installed-app
upgrade/repair/uninstall tests. Advanced or managed installation can set
MSI properties explicitly via `msiexec`.

The MSI Finish-page Launch checkbox is honored on first install and
repair/reinstall; Rivet suppresses its launch action for full uninstall
(`REMOVE="ALL"`) so a removed executable is never started. This is a WiX
installer contract, distinct from CI's separate installed-program launch gate.

Branded DMG packaging checks the whole backing device with `hdiutil info`
before converting a read/write image. A removed Finder mountpoint alone is
not successful detachment. If the old image path remains briefly locked after
detach, the packager converts a same-directory private copy and deletes it
on both success and failure. Native tests still mount and inspect the resulting
DMG; a detached-device or conversion failure does not qualify an installer.

All macOS DMGs place the app bundle and a genuine `/Applications` link at
the volume root, including when a product does not configure `dmg-background`.
The plain image uses native Finder copying without AppleScript automation;
both plain and branded images copy the signed app with `ditto` to preserve
Racket.framework symlinks. Native macOS tests mount the plain image and inspect
the link and nested framework layout. This is first-install packaging evidence,
not proof of every product's first-run, data migration, or update/rollback.

WiX Toolset v4 or later is required to build the Windows MSI. macOS uses the system `hdiutil`. Rivet signs the final MSI/DMG as well as the contained application. On Linux the final tarball is signed and, because the archive is deterministic, `raco rivet verify --production` re-derives it from the package and checks the detached signature.

## Unsigned distribution constraints

Shipping in a no-paid-credentials mode is supported, with honest
constraints that product support pages must carry verbatim rather than
bury:

- **Windows (`windows=unsigned`)**: first launch shows SmartScreen's
  unknown-publisher warning for the MSI and portable exe. Support pages
  explain what the dialog is, how to choose *More info → Run anyway*, and
  why the warning exists; never instruct users to disable SmartScreen or
  Defender, and never describe the binary as verified. Upgrades stay
  non-destructive (MSI major-upgrade semantics; portable via the verified
  atomic replacement) so users do not fear the dialog on update paths.
- **macOS (`macos=adhoc`)**: ad-hoc signed bundles are labeled unsigned
  for users. Gatekeeper requires the explicit right-click open on first
  launch until real Developer ID + notarization credentials exist; the
  update feed is still Ed25519-verified, and code signatures are preserved
  through updates. Do not claim notarization anywhere in UI or docs.
- **Linux (`linux=unsigned-package+signed-update`)**: deb/rpm install
  through the package manager with its repository trust; AppImage runs
  from an executable bit. No publisher account is required, and the
  update feed's Ed25519 signature plus checksum parity gate provide the
  trust chain. Architecture mapping (`x64`/`arm64`) is part of the feed
  contract, not a download-page convention.
## Release modes (cross-product standard, issue #371)

These named modes are the reusable standard for every Rivet-based product.
A release job declares its mode per platform; it can never silently fall
back from a promised signed mode to an unsigned one, because each signed
mode fails closed when its credentials are absent.

| Platform | No-paid-credentials default | Opt-in signed mode |
| --- | --- | --- |
| macOS | `macos=adhoc` — `raco rivet package` / `release --development`, ad-hoc signed, labeled unsigned | `macos=developer-id+notarized` — `release` with `RIVET_MACOS_SIGN_IDENTITY` + `RIVET_MACOS_NOTARY_PROFILE`; Developer ID signing, hardened runtime, notarization, stapling |
| Windows | `windows=unsigned` — installable MSI + portable zip, candid SmartScreen instructions in product support pages | `windows=authenticode` — `release` with `RIVET_WINDOWS_SIGN_CERT_SHA1` (or PFX) + `RIVET_WINDOWS_TIMESTAMP_URL`; RFC 3161 timestamped |
| Linux | `linux=unsigned-package+signed-update` — deb/rpm/AppImage/tar.gz without a publisher account; the update feed is still Ed25519-signed | same as default; Linux never requires a paid publisher certificate |

Invariants that hold in every mode:

- OS executable signing and update-manifest Ed25519 verification are
  independent. Every online-update feed is Ed25519-signed and rejects
  invalid, replayed, downgraded, or hash-mismatched content regardless of
  whether the platform executables carry a paid signature.
- Production release stages fail closed on missing credentials
  (`rivet-cli/signing-options.rkt`); `raco rivet verify --production`
  re-checks trust on the final artifact; `raco rivet
  verify-release-assets` closes the manifest/asset parity gate. No path
  claims notarization or publisher trust that the artifacts do not carry.
- `release --development` exists to rehearse flows before credentials
  exist and must never gate a published production channel; product
  release workflows that promise a signed mode must run the production
  command so the credential check is the gate.

## Multi-platform release matrices

Every installer format builds natively on its platform, so a family
release is a per-platform matrix plus one aggregation step:

| Leg | Runner | Produces |
| --- | ------ | -------- |
| Windows x64 / ARM64 | `windows-latest` / `windows-11-arm` | MSI + portable zip + per-platform manifest |
| macOS arm64 | `macos-latest` | DMG + zip + manifest |
| macOS x64 | `macos-15-intel` | DMG + zip + manifest |
| Linux x64 / ARM64 | `ubuntu-latest` / `ubuntu-24.04-arm` | deb + rpm + AppImage + tar.gz + manifest |

Conventions that keep the legs composable:

- Every leg runs `raco rivet release` in the checkout of the same tag, so
  version/build/identifier are identical by construction — the family
  compose step below rejects any disagreement.
- Artifacts follow the family naming (`<product>-<version>-<os>-<arch>`
  plus extension), so the update base URL is one flat directory.
- Install the Racket CS runtime matching the runner architecture (the
  same matrix Rivet's own `architectures.yml` exercises; the checksum-
  pinned `setup-embed-racket` action covers the Linux legs).
- After every leg uploaded its `update-<channel>.json`, one aggregation
  job runs:

  ```bash
  raco rivet manifest-compose     windows/update-stable.json macos-arm64/update-stable.json     macos-x64/update-stable.json linux/update-stable.json     --output update-stable.json
  ```

  with `RIVET_UPDATE_PRIVATE_KEY` and `RIVET_UPDATE_KEY_ID` set. It verifies
  every leg's Ed25519 signature and key ID before folding the authenticated
  payloads into one signed family manifest (one artifact per
  platform/architecture, all metadata fields verified identical) — replacing
  the per-product hand-rolled merge scripts.

The portable zip beside every installer is produced by the same `release`
run; the family update feed and locked-down machines consume it directly.

## Update trust model

HTTPS protects transport, but it is not the root of update trust. A manifest contains an exact byte payload and an Ed25519 signature. The signed payload identifies the application, version, build, stable/beta/dev channel, staged rollout percentage, minimum updatable version, rollback predecessor, and every platform artifact's URL, byte size, SHA-256, installer kind, and arguments.

Manifest policy is validated as a whole before signing or accepting it. Every
release has at least one positive-size artifact; minimum and previous versions
are older than the release; and platform/architecture/installer identities are
unique. Separate portable and AppImage artifacts for the same Linux target are
valid because their installer identities differ. Versioned wrapper, manifest,
signature, and artifact objects are closed schemas; unknown fields and trailing
JSON values fail instead of being silently ignored.

The updater verifies in this order. The signed payload stays as opaque bytes
until the Ed25519 check succeeds; unauthenticated input never reaches the
manifest JSON parser.

1. Ed25519 signature and expected key ID.
2. Application identity, channel, SemVer precedence, minimum version, rollout bucket, platform, and architecture.
3. Download byte limit and signed expected size.
4. SHA-256 of the complete downloaded portable archive.
5. Platform code signature/trust of the application carried by that archive as part of release and package verification.

Only then may the native adapter install. A failed installation, restart, or health check invokes the rollback callback only when the signed manifest permits rollback. The adapter extracts the portable archive into a same-filesystem staging location, verifies the staged platform signature, atomically preserves the previous installation, and keeps that backup until the replacement passes its health check and commits. Direct MSI/MSIX/DMG/PKG/deb/rpm installs retain their own platform transaction or package-manager behavior; Rivet's portable adapter rejects them instead of silently bypassing elevation, receipts, or repository trust. AppImage replacement is supported as a portable Linux policy. Private keys never belong in the repository. Generate and store them outside the checkout, for example:

```bash
openssl genpkey -algorithm Ed25519 -outform DER -out update-private.der
openssl pkey -inform DER -in update-private.der -pubout -outform DER -out update-public.der
```

At installation time the portable adapter creates a private same-volume
snapshot of the download, copies no more than the signed size plus one
overflow-detection byte, and verifies that snapshot's exact size and SHA-256
before ZIP/tar.gz/AppImage staging consumes it. Replacing the caller's download
after an earlier download verification cannot authorize different install bytes.
The snapshot is removed on success or error; the caller's downloaded file is
preserved. Before starting a new transaction or writing its journal, the adapter
refuses existing backup/first-install markers and existing journals. Recover the
previous transaction explicitly; refusal must not roll an unrelated backup over
the current installation or erase its recovery record.

Embed only `update-public.der` (or its bytes) in the native host. Key rotation is explicit through `key_id` and is a supported, tested dual-trust window (issue #370):

1. Ship a client release whose updater carries the **next** key id and public key as an additional trusted key, still primary-trusting the current one — `make-updater` takes `#:trusted-keys` as a list of `(cons key-id public-key-bytes)`; RivetUpdate on macOS takes `additionalTrustedKeys` (`[String: String]`, key id → base64 public key).
2. Start signing release feeds with the next key. Clients in the window verify the wrapper's `key_id` against the trusted map and authenticate the payload with **that entry's own public key**; a trusted id whose signature does not verify under its paired key fails closed rather than falling back to the primary key.
3. After the fleet has rotated, ship a client that primary-trusts the new key and drops the old entry; feeds signed with the retired key are rejected outright.

Every feed is verified against the key its `key_id` selects; there is no "any trusted key works for any signature" fallback, and the wrong-key rejection tests cover the window on both the engine and macOS sides.

## Application API

Require `rivet/distribution`. `fetch-update-manifest` verifies before parsing, `select-update` applies channel/version/rollout/platform policy, and `download-update` delegates complete authenticated-artifact HTTPS transfer, response framing, integrity and publication to Waybill 0.4.3 or newer. Manifest HTTPS retrieval also delegates to Waybill, while Rivet retains exact-byte signature and key-rotation verification. Sidecar HTTPS transport also delegates to Waybill 0.4.4, while Rivet retains its HTML response rejection policy. On Linux, pass `(current-install-kind)` as `#:install-kind`. This
checks actual dpkg/rpm ownership of the executable instead of assuming that
every binary under `/opt` or `/usr` was installed by the OS; portable
applications copied to those directories remain portable. AppImage's runtime
environment still takes precedence. If package database ownership is unavailable, the detector conservatively
keeps executables under `/opt` or `/usr` package-managed rather than
attempting an unsafe replacement; other paths remain portable. Applications
with a special installation model should pass their known installer kind
explicitly. `'portable` accepts both the portable ZIP and the Linux tar.gz
feed shape, so `(current-install-kind)` keeps working for a tar.gz-only
feed. When a feed carries both shapes, pass `'targz` to force the archive:
an unpacked ZIP and an unpacked tar.gz are the same directory tree to
`current-install-kind`, so only the product knows which payload it prefers. AppImage and portable installs only select their matching payload, while deb/rpm installations return `package-manager` and do not consume the AppImage feed. `prepare-platform-installation` turns a verified portable ZIP, Linux `targz` archive, or Linux AppImage into Rivet's first-party atomic replacement; pass its result to `execute-platform-installation!`. Linux tar.gz staging requires one real payload directory, rejects escaping paths/links and unsupported tar entry types, and propagates gzip/extraction failures before the old installation moves. It reuses the same transaction lock, journal, restart/health and rollback machinery as ZIP/AppImage; products retain payload-specific validation and readiness callbacks. The application supplies restart and health callbacks because it owns its process model and readiness signal. On Windows and macOS the default staged-payload verifier requires Authenticode or a deep strict code signature; development builds may inject an explicit verifier.

Applications that need an in-app progress UI should use `make-updater` instead
of rebuilding this orchestration. `updater-check!` performs the authenticated
check and selection, `updater-download!` starts one bounded background worker,
and `updater-state` returns an immutable JSON-safe polling snapshot.
`updater-cancel!` interrupts an active transfer. The managed worker uses
monotonic no-progress and total deadlines, cleans partial files on cancellation
or timeout, and rejects concurrent check/download operations. It deliberately
stops at a verified downloaded artifact: installation consent, elevation,
restart, and health policy remain with the native host and the platform
installation APIs below. Products that only need to control staging pass
`#:destination` (candidate → path); products that must install the verified
artifact before publishing the terminal phase — the Linux AppImage in-place
swap is the case in the family — pass `#:after-download` (verified path,
candidate → published path). The hook runs after size and SHA-256
verification and before `phase "downloaded"`; raising fails the download
through the normal error phase. `updater-candidate` exposes the authenticated
candidate (artifact SHA-256, installer, rollback policy) for hosts that own
the native install handoff.

`raco rivet new --with-updates` generates a starter version of this surface:
`app/update.rkt` wraps `make-updater` with the app identity, a persistent
rollout bucket, and `shared/update.rktd`; it fails closed until the feed URL,
Ed25519 public key and key id are filled in. The generated module deliberately
stops at a verified download. Installation, restart, consent and rollback still
belong to the native host adapters below.

Persist one rollout bucket from 0 through 99 per installation and pass it to
`make-updater`; generating a fresh value for every check would make staged
rollouts unstable. The managed API accepts only Rivet's supported Windows,
macOS, and Linux x64/ARM64 targets and fails closed on an unknown architecture.
Its polling phase vocabulary is stable: `idle`, `checking`, `available`,
`up-to-date`, `downloading`, `downloaded`, `cancelled`, and `error`. A failed
or cancelled transfer keeps the authenticated candidate for an explicit retry;
a new check clears it before fetching current policy.

Pass `#:journal-path` to atomically persist every destructive phase. On the next start, reconstruct the same installation and call `recover-platform-installation!`; it accepts only the exact same signed candidate and absolute download/target/backup paths. An interruption before health restores the prior payload. An interruption during the idempotent commit repeats backup cleanup instead of rolling a healthy application back.

Portable execution and recovery share an exclusive lock derived from the
installation target identity, independent of a caller-selected backup path.
The lock serializes threads and processes before
they can touch staging, backup, marker, or journal state; a competing updater
fails explicitly. Its sibling lock file is intentionally persistent and empty:
the operating-system lock on that file carries ownership, so a crash releases
ownership without making stale-file cleanup part of recovery.

The lower-level `make-install-plan`, `execute-install-plan!`, and `recover-install-plan!` remain available for product-specific native installers. `execute-install-plan!` accepts `#:commit` for idempotent post-health cleanup. Elevation stays behind those adapters and never enters RVT1 or the embedded runtime.

- `stable` accepts release SemVer versions only.
- `beta` accepts stable versions and `beta` prereleases.
- `dev` accepts any valid SemVer version.

Build metadata does not affect version precedence.

## Update API keyword contract

The hand-written Racket side of the updater is a small, stable surface. These
are the complete keyword contracts; a keyword not listed here is rejected at
runtime, which is exactly how shipped releases have failed on user machines.
`raco rivet doctor --release` scans host source against the installed rivet's
own contracts, so drift fails in CI instead:

- `fetch-update-manifest` accepts `#:key-id` `#:trusted-keys` `#:maximum-bytes` `#:connect-timeout-seconds` `#:idle-timeout-seconds` `#:trusted-ca-file`.

  The byte limit must be a positive exact integer; timeouts must be finite and positive. The optional CA file scopes TLS trust to this request without disabling hostname verification. Only HTTPS redirects and HTTP 200 are accepted. The per-attempt total deadline is connect plus idle; at most three attempts are made for Waybill-classified transient failures (server retry delays above two seconds are not shortened). Signature and key-ID rejection are never retried. A successful HTTP response is not trusted as a manifest until Rivet verifies it.
- `select-update` accepts `#:install-kind`.
- `download-update` accepts `#:on-progress` `#:progress-every` `#:stall-timeout-seconds` `#:total-timeout-seconds` `#:connect-timeout-seconds` `#:trusted-ca-file`.

  HTTPS-only redirects and HTTP 200 are required. The connection deadline defaults to 30 seconds per hop; the optional total deadline includes connection and body transfer. The optional CA file scopes trust without disabling hostname verification. Progress callbacks run on the Waybill-owned network worker. Breaking the calling thread cleans up staging before publication. A wrong HTTP 200 body (including an HTML error) is rejected by signed size/digest checks, not its Content-Type alone.
- `fetch-sibling-asset` accepts `#:sha256` `#:maximum-bytes` `#:on-progress` `#:connect-timeout-seconds` `#:idle-timeout-seconds` `#:trusted-ca-file`.

  Only HTTPS redirects and HTTP 200 are accepted. The positive exact byte cap and finite connection/idle deadlines (total is their sum) are enforced by Waybill. HTML responses are rejected before progress; optional SHA-256 must be independently trusted, and omitting it does not authenticate the sidecar. The optional CA file scopes TLS trust; no implicit retries. Failed or interrupted transfers preserve the previous destination and remove staging.

Adding a keyword to one of these functions is a compatible addition for the
contract scanner; removing or renaming one is breaking and needs a release
note.

## Release gate

Run `raco rivet doctor --release` in release CI before building installers.
One command and one exit code cover: generated client files match a fresh
regeneration (`raco rivet generate --check` runs that single check
standalone), the committed schema baseline accepts the current backend,
hand-written host sources call the update API only with keywords the
installed rivet accepts, and every `rivet.git#...` pin in the repository is
non-empty and consistent with the installed rivet release. A failing gate
means the release would otherwise ship a stale version stamp, a schema
break, or an updater call that fails only on user machines.

## Host-side updates on macOS

The engine API above covers applications whose update flow runs in Racket. Applications whose macOS host owns the whole flow natively should not hand-roll it: the Swift package exposes `RivetUpdate` (`platform/macos`), a shared update client for installed `.app` bundles. It performs the authenticated check against the same signed wrapper the engine verifies (`RivetUpdateService.check`), a bounded delegate-driven artifact download with progress and cancellation (`downloadAndInstall`), SHA-256 and size verification against the signed manifest, `ditto` unpacking, a bundle-version confirmation, and an atomic swap-with-rollback that relaunches the application.

Applications configure four facts — feed URL, Ed25519 public key, key id, and bundle name — and keep their own UI. Configuration fails closed at construction: non-HTTPS feeds outside loopback drills, malformed bundle names, empty key ids, and public keys that are not the 32 raw Ed25519 bytes are rejected before any transfer starts. The downloader rejects a definitive `Content-Length` that disagrees with the signed size immediately instead of downloading a wrong artifact to the end, and the file on disk must match the signed size even when the response carried no length.

The downloader is delegate-driven on purpose. Byte-iterating `URLSession.AsyncBytes` can park its continuation forever when the stream's end-of-stream flag never surfaces (observed live against the GitHub CDN: all bytes delivered, the loop never wakes, the update sheet sticks at 100%). Delegate completion callbacks are definitive, and the request/resource timeout intervals bound a silent stall. Two UX rules follow for hosts driving this from SwiftUI:

- A running transfer always offers an explicit Cancel affordance; task cancellation invalidates the session, so the awaited call always resumes promptly.
- The update surface stays dismissable by gesture except during the final swap-and-relaunch step, which terminates the process anyway.

The handoff at the end of an install owns two further traps the module encodes: the spawned swap script takes ownership of the work directory (an eager `defer` cleanup would race the script's grace sleep and destroy the payload — call `RivetUpdateService.cleanupStaleWorkDirectories()` at startup to sweep directories left by crashed attempts), and a presented SwiftUI sheet silently vetoes `NSApplication.terminate`, so the module ends every sheet, terminates, and stops the run loop if the quit was deferred — a surviving old process could otherwise hold a single-instance lease and quietly kill the relaunched update.

## Host-side updates on Windows and Linux

Windows and Linux use the same authenticated client rather than reimplementing
the macOS Swift module in C++: `make-updater` is the shared trust and transfer
boundary. It verifies the Ed25519 wrapper before parsing, selects the artifact
for the current install shape, enforces deadlines and byte limits, and verifies
the signed size and SHA-256. Release manifests include both the portable ZIP
and the native MSI on Windows, and both the portable ZIP and AppImage on Linux;
pass `#:install-kind 'portable`, `'targz`, `'msi`, or `'appimage` so a host never derives
or sidecar-trusts a sibling URL.

Only the final OS handoff remains native, and Rivet ships that too:

- Windows hosts link `rivet-host.vcxproj` and include
  `platform/windows/update/update_handoff.hpp`. After the managed updater has
  produced a verified MSI, `MsiHandoff::LaunchVerifiedInstaller` creates a
  process-specific handoff, waits a bounded time for the old process to exit,
  runs `msiexec /passive /norestart`, records a failure for the next launch,
  and relaunches the application. The release callback runs after the helper
  exists so single-instance ownership is dropped before the new process starts.
  `ConsumeFailure` and `CleanupStaleAttempts` complete the startup lifecycle.
- Linux hosts that apply an AppImage update must not run the swap
  themselves: a crash between moving the old AppImage aside and moving the
  new one into place would leave no executable at the launch path, and the
  dead process could never run recovery. The linked `rivet::platform` target
  therefore exposes `AppImageHandoff::LaunchReplacement`, the process-external
  counterpart of `MsiHandoff::LaunchVerifiedInstaller`. After the managed
  updater has produced a verified AppImage, the handoff writes a generated
  first-party shell script into a process-specific attempt directory under
  `$XDG_STATE_HOME/Rivet/updates/<application-id>/`, waits a bounded time for
  the launching process to exit, and only then performs the atomic replace —
  staging copy beside the target, SHA-256 re-check, renamed swap, schema-1
  journal phases, idempotent rollback — before relaunching the replacement
  and committing once it survives the settle window. A replacement that dies
  inside the window restores the previous AppImage (unless the signed
  manifest forbids rollback) and records `failure.txt` for
  `ConsumeFailure`/`CleanupStaleAttempts` on the next launch. A helper that
  itself died between the two renames is healed by the next attempt's
  preflight, so the launch path is never left without an executable. Release
  the single-instance lease through the `release_lease` callback once the
  helper is confirmed running, then exit promptly. The journal uses the same
  field names and phases as `execute-platform-installation!`, so an
  interrupted handoff stays recoverable with
  `recover-platform-installation!` once the caller rebuilds the plan; do not
  call recovery from the relaunched process while a helper may still be
  running. `DetectLinuxInstallKind` remains the pre-download UI policy check,
  `RelaunchInstalledAppImage` the post-commit exec handoff, and deb/rpm
  installations remain owned by the system package manager.

The product supplies application id, current version, feed URL, public key,
key id, a persistent rollout bucket, and localized UI. It does not own manifest
parsing, cryptography, download watchdogs, staging, or installer scripts.

## External validation points

CI can test signing, tampering, selection, hashing, packaging structure, and native compilation without publisher identities. A real release still needs the publisher's Authenticode certificate or Apple Developer ID/notary profile, an Ed25519 update key, an HTTPS artifact origin, and a final install/upgrade/rollback exercise on supported OS versions.


## Gate: signed update manifest matches staged assets

A valid Ed25519 signature alone does **not** prove that the GitHub Release contains
the referenced bytes. In the release **publish job**, after collecting every
platform artifact and generating the signed manifest, run the offline parity
gate before `gh release upload`:

```sh
raco rivet verify-release-assets \
  --manifest dist/update-stable.json \
  --dir dist \
  --public-key /secure/updates-public.der \
  --key-id my-product-2026 \
  --base-url "https://github.com/OWNER/PRODUCT/releases/download/v1.2.3" \
  --application-id site.example.product \
  --require macos:arm64:zip \
  --require windows:x64:msi \
  --require linux:x64:targz
```

The public key must be the **same** one embedded in the installed clients.
The base URL is the immutable versioned release-tag location, not the moving
`latest/download` feed. The gate verifies the signature and key identity,
application ID (when supplied), per-artifact URL location and filename,
physical file presence, exact byte length, SHA-256 and declared required
platform/architecture/installer targets. It rejects duplicate asset names
and unsafe path segments. It neither downloads files nor mutates the release.

`--require` is **product-specific**: a three-part target checks an
untagged artifact, while `--require windows:x64:zip:cli` requires the 
explicit CLI component and cannot be satisfied by an app ZIP. Do not require 
Windows/macOS assets for
a Linux-only application, or desktop installers for a CLI-only tool. AppImage
installers use `appimage`; portable Linux archive update payloads use
`targz`. If a product uses an independent store or package-manager feed,
validate its channel through an appropriate additional gate.

**This is a pre-publish artifact consistency gate, not an installed upgrade
test.** Product-specific CI still needs N→N+1 checks for actual installed
MSI, macOS bundle and Linux AppImage/package-manager handoffs, including
data preservation, failure recovery and relaunch. A previously published,
signed `update-stable.json` cannot be fixed by text replacement; regenerate
and sign it with the authorized key.
