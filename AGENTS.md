# Rivet

Agent entry: `{skills_root}/tlai-product/SKILL.md` locates the rule for the
current task. The process to follow here is
[`docs/agent-workflow.md`](docs/agent-workflow.md); this file only says where
things are and what must not break.

## Positioning

Rivet keeps shared application logic in Racket and drives each platform's
first-party UI stack: WinUI 3/C++/WinRT on Windows, SwiftUI/AppKit on Apple
platforms, GTK4 on Linux, Kotlin/Jetpack Compose on Android. It ships the RVT1
wire contract and the distribution primitives that Rivet and Glaze products
build on. It is MIT infrastructure: no product entitlements, prices or
payment SDKs.

## Source map

- `rivet/` — public backend, protocol, resources, system and distribution APIs
- `rivet-cli/` — scaffold, diagnostics, code generation, build, package, verify
- `rivet/tests/` — Racket behavior and CLI regression tests
- `runtime/` — portable C++ RVT1 runtime used by Windows and Linux
- `platform/windows/` — WinUI 3 host · `platform/macos/` — Swift runtime and
  SwiftUI host · `platform/linux/` — GTK4 host · `platform/android/` — Kotlin
  protocol and coroutine runtime foundation
- `.github/workflows/` — platform gates and the desktop-architecture matrix

## Required validation

Run the narrowest set that covers the change; every platform job must be
green before merging native or packaging changes.

```sh
raco test rivet/tests/                                   # Racket and CLI
platform/android/gradlew -p platform/android test        # Android
cmake -S runtime -B build/native -DRIVET_BUILD_TESTS=ON  # portable native
cmake --build build/native --config Release
ctest --test-dir build/native -C Release --output-on-failure
```

## Invariants

- No cross-platform UI DSL; the product specifies shared behavior and each
  host uses native mechanisms (`docs/agent-native.md`).
- RVT1 is the only transport (`docs/protocol.md`); `rivet/tests/protocol-golden.txt`
  exercises it across Racket, C++, Swift and Kotlin.
- `rivet-acceptance.rktd` is the product-owned definition of done. Never
  remove a requirement, weaken a suite, substitute a development build for
  packaged behavior, or refresh expected evidence to turn a change green; a
  skipped or timed-out required suite means incomplete.
- Distribution and system services never enter the embedding lifecycle.
- `.rivet/`, `build/` and `dist/` are generated; clean with `raco rivet clean`.
- Mobile support is described by its actual maturity, not by its plan.

## Family contracts

- Dependency graph, ownership, change routing and release order: Keel
  [`docs/family-architecture.md`](https://github.com/turlamai/keel/blob/main/docs/family-architecture.md).
- Family packages (`keel`, `waybill`) are consumed only as published catalog
  packages, never vendored or copied; each declares a `#:version` floor equal
  to the lowest version this suite covers, raised in the same CHANGELOG entry
  that raises the tested version. The weekly `family-compat.yml` run updates
  family packages to latest; adapt here or fix upstream and keep `main` green
  before other work.
- Commercial entitlements belong to Permit and Commerce, composed by the
  product (`product -> rivet`, `product -> permit`). Rivet depends on neither;
  the normative boundary is
  [`permit/docs/framework-integration.md`](https://github.com/turlamai/permit/blob/main/docs/framework-integration.md).

## Current decisions

- Active milestones and the next implementation handoff:
  `docs/desktop-closeout-mobile-plan.md`. Superseded decisions stay in issues.
- Architecture `docs/architecture.md` · releasing `docs/releasing.md` ·
  troubleshooting `docs/troubleshooting.md` · full index `docs/README.md`.
- Public docs are English by default; `*.zh-CN.md` pages are the counterparts.
