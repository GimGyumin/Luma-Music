# Contributing to Luma Music

**Good music deserves thoughtful software.**

Luma Music is an independent, open-source player. We're refining the project and now targeting a stable iPhone/iPad 1.0 release in **early 2027**, subject to testing. Follow-up release candidates will continue, with the next RC focusing on small fixes and iPad UI corrections.

Looking for a way to help? Start with the [documentation](docs/README.md), review the [roadmap](docs/ROADMAP.md), join [Discussions](https://github.com/GimGyumin/Luma-Music/discussions), or [report a problem](https://github.com/GimGyumin/Luma-Music/issues/new/choose).

If you enjoy the project, consider [giving it a ⭐ star](https://github.com/GimGyumin/Luma-Music). Every little bit helps.

---

## Development Rules

### B2 — No SwiftSonic bypass, ever

All Subsonic API calls MUST go through `SwiftSonic`. No `URLSession` calls to server
endpoints directly from Luma code.

If a SwiftSonic API is missing or awkward:
1. Note it in `APP_FEEDBACK.md` (never committed — see `.gitignore`)
2. Work around it using existing SwiftSonic methods, even if inelegant
3. Keep building — SwiftSonic 0.6.x will address the friction points

**Single exception**: a critical security bug in SwiftSonic → hotfix SwiftSonic
immediately (e.g. a 0.4.1-style patch), do not bypass.

**Alarm signal**: if you are writing more than 10 lines of networking code in Luma
that do not go through SwiftSonic, stop and discuss.

### B3 — v1 simplifications (documented)

Three deliberate simplifications for v1. Each is marked with
`// TODO(v1.x): <planned evolution>` in the code so they are easy to find later.

| Feature | v1 | v1.x |
|---|---|---|
| Audio cache during stream | Full background download alongside stream | `AVAssetResourceLoaderDelegate` chunk interception |
| Permanent downloads | Foreground `URLSession` (user keeps app open) | Background `URLSession` with resume after app kill |
| Server queue sync | Best-effort `savePlayQueue`/`getPlayQueue`, silently ignored on failure | Robust bidirectional sync with multi-device merge |

### SwiftData + Actor pattern

`ModelContext` and its `@Model` objects must remain within their owning isolation
boundary. UI-facing contexts stay on MainActor. Service operations may create a
short-lived local context on their actor, provided that all fetch/mutation/save work
is synchronous, with no suspension or context/model escaping the operation.
`CacheService` uses this pattern so file publication and metadata updates cannot be
interleaved by another cache operation:

```swift
// Inside an actor-isolated synchronous operation:
let context = ModelContext(modelContainer)
// fetch, insert, delete, save here; do not await or return @Model objects
try context.save()
```

Share `ModelContainer`, not contexts. Return `Sendable` values or DTOs across actors.
A long-lived background context requires its own model executor (`@ModelActor`);
do not store an ordinary context on an actor and assume thread confinement follows.

Tests must pass `inMemory: true` to `ModelContainer.luma(inMemory:)` — Swift
Testing parallelises tests, so each test must own its own in-memory store.

### Architecture invariants

1. Files under `Services/` never `import SwiftUI`, `UIKit`, or `AppKit`.
2. `PlayerService` is the **single source of truth** for playback state.
   No duplicated playback state in any view model.
3. `MediaResolver` is the **single entry point** for playable URLs.
   `PlayerService` always asks `MediaResolver` — never SwiftSonic directly.
4. All dependencies injected via `init`. No singletons except `AppContainer`.
5. `NowPlayingService` is active from v1 (lockscreen / Control Center / AirPods).
6. Nothing reads `ProcessInfo` / `UIAccessibility` to decide how expensive it may be —
   CPU/GPU-heavy work is throttled through `PerformanceBudget` /
   `PerformanceGovernor` (`LumaPerformance` is the non-isolated façade, including
   for the audio render thread). See `docs/ARCHITECTURE.md` → *Battery, thermal and
   performance budget*, and prefer degrading to a cached/cheap value over dropping a
   feature (and never add a `TEMP` kill switch).

### nonisolated on static properties in system type extensions

When `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` is active (our project build
setting), every `static let` or `static var` inside an `extension` on **any**
type — including system types like `Logger`, `DateFormatter`, or `JSONDecoder` —
is implicitly `@MainActor`. Reading those properties from a non-MainActor context
(an `actor`, a detached task, a `nonisolated` function) produces a Swift 6
concurrency warning today and will be a compiler error in strict mode.

**Rule**: any `static let/var` in an extension on a system type that is accessed
outside the main actor must be annotated `nonisolated`:

```swift
// ✗ implicitly @MainActor under SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor
extension Logger {
    static let keychain = Logger(subsystem: "...", category: "...")
}

// ✓ safe across all isolation boundaries
extension Logger {
    nonisolated static let keychain = Logger(subsystem: "...", category: "...")
}
```

This is safe whenever the type is `Sendable` and holds no mutable state.
`Logger` (OSLog), `DateFormatter` created once, immutable `JSONDecoder`, and
similar value-type constants all qualify. When in doubt, add `nonisolated` —
the compiler will tell you if it cannot be applied.

### Design system

All UI code must use the design system. Never write magic-number spacing, hardcoded colors, or one-off font modifiers in view files.

| Resource | Rule |
|----------|------|
| Spacing | Use `LumaSpacing.*` (`l` = 16, `xxl` = 24, etc.) — never a raw `CGFloat` literal |
| Corner radii | Use `LumaCornerRadius.*` — never `RoundedRectangle(cornerRadius: 8)` with a bare number |
| Typography | Use `Font` extensions from `LumaTypography.swift` (`.lumaCellTitle`, `.lumaCaption`, etc.) |
| Cover art | Use `CoverArtCard` — never `CoverArtView + .clipShape + .shadow` inline |
| Colors | Semantic SwiftUI colors for text/background; `lumaAccent` only on primary interactive elements |
| Empty/error states | Use `EmptyStateView` — never `ContentUnavailableView` |

See `Luma/DesignSystem/README.md` for the full component catalogue, token reference, and rules for adding new components or colors.

### Keychain policy

Credentials (passwords, `customHeaders`) are **never** in:
- `UserDefaults`
- Log statements (even at debug level)
- Error messages shown to users

Keychain only. `ServerCredentials` carries an `// IMPORTANT: Never persist outside of Keychain` comment to reinforce this.

### Commit style

Conventional commits: `feat`, `fix`, `refactor`, `test`, `docs`, `chore`.
One atomic commit per subtask. Propose a plan and wait for validation before
implementing each numbered Étape.

---

## Quality gates

Before pushing to `origin/main`, the build must be **warning-free** (excluding
the known acceptable warnings listed below).

Run the following commands and inspect the filtered output — it must be empty:

```sh
# iOS (required)
xcodebuild -scheme Luma \
  -destination 'generic/platform=iOS Simulator' \
  clean build 2>&1 \
  | grep -E "warning:|error:" \
  | grep -v "/SourcePackages/" \
  | grep -v "appintentsmetadataprocessor"

# macOS (required) — the target ships alongside iOS, so it is gated on every PR.
# CODE_SIGNING_ALLOWED=NO keeps the gate runnable on machines without the
# Developer ID certificate; signing is not part of the quality gate.
xcodebuild -scheme Luma \
  -destination 'generic/platform=macOS' \
  CODE_SIGNING_ALLOWED=NO \
  clean build 2>&1 \
  | grep -E "warning:|error:" \
  | grep -v "/SourcePackages/" \
  | grep -v "appintentsmetadataprocessor" \
  | grep -v "AppIcon.appiconset"

# Test target (required) — the app-only gate let the test target rot unseen.
# A macOS destination needs no simulator runtime, and runs the suite instead of
# only compiling it (same shape as CI and the release workflow).
xcodebuild test -project Luma.xcodeproj -scheme LumaTests \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
```

Any new warning must be fixed or explicitly added to the "Known acceptable
warnings" section with full justification before merging.

---

## Continuous integration

`.github/workflows/ci.yml` runs on every push to `main` and on every pull request:

| Job | What it enforces |
|-----|------------------|
| **iOS build (warning gate)** | Clean iOS Simulator build; fails on any warning or error that is not a documented exception. |
| **macOS build (warning gate)** | Clean unsigned macOS build; same gate, so the second target can no longer rot silently. |
| **Unit tests** | `LumaTests` on a macOS destination — simulator-runtime independent, matching the release workflow. |

The gates apply the same filters as the commands above plus the patterns listed
under "Known acceptable warnings". Adding a filter without an entry there is a
silent regression: the entry is what makes the exception reviewable and dated.

Run the same gates locally before pushing:

```sh
xcodebuild test -project Luma.xcodeproj -scheme LumaTests \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
```

---

## Known acceptable warnings

These warnings appear during normal builds and are **intentionally not fixed**.
Each entry records source, cause, action taken, and when to revisit.

---

### Resolved: MediaSessionRepresentable conformance isolation

The 2026-10-08 RC audit removed this exception. The representation's immutable
`id` is explicitly `nonisolated` to satisfy `Identifiable`; mutable metadata stays
on MainActor. `ConformanceIsolation` diagnostics must no longer be filtered from
the warning gate.

---


```
warning: Metadata extraction skipped. No AppIntents.framework dependency found.
```

| Field    | Details |
|----------|---------|
| **Source** | Xcode build system — `appintentsmetadataprocessor` runs on every project |
| **Cause** | The processor is injected by Xcode regardless of whether the project uses AppIntents. It emits this warning when `AppIntents.framework` is absent from the dependency graph. |
| **Action** | Suppressed by the `-v "appintentsmetadataprocessor"` filter in the quality-gate commands above. Luma now ships App Intents (`Luma/Siri`), so the app target no longer emits this line; the filter is kept as a safety net for targets without the dependency. |
| **Revisit** | When every target in the project links AppIntents — then the filter (and this entry) can be deleted. |

---

### App icon PNG size mismatch

```
warning: AppIcon.appiconset/luma-wow-loop-1024 N.png is 1024x1024 but should be <size>.
```

| Field    | Details |
|----------|---------|
| **Source** | `Assets.xcassets/AppIcon.appiconset` — 10 PNG slots for macOS sizes 16×16 through 512×512 |
| **Cause** | All macOS app icon slots are currently filled with the 1024×1024 master PNG. Xcode compiles them but emits a size-mismatch warning for each slot that expects a smaller size. iOS is unaffected (uses a single 1024×1024 slot). |
| **Action** | Pre-existing warning — no code fix possible. Proper resolution requires exporting correctly-sized PNG variants (16, 32, 64, 128, 256, 512 pt, 1× and 2×) from the original icon source and replacing the placeholder assets. |
| **Revisit** | Before App Store submission for the macOS target — regenerate the full icon set from the final design source. |

---

## Licensing

By contributing code to this repository, you agree that your contributions will be licensed under the Mozilla Public License 2.0, the same license that covers the project.

All new Swift files must include the MPL-2.0 header at the top of the file:

```swift
// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.
```

Dependencies added to the project must use MPL-2.0-compatible licenses (MIT, Apache 2.0, BSD, LGPL, or MPL itself). Non-compatible licenses (proprietary, CC-BY-NC) must be discussed and approved before inclusion.


---

## Documentation

The support center and user guide are part of the product, not an afterthought. When a change alters a menu name, a settings path, a default, or a user-visible limitation, update the affected documents in the same change.

- **Support articles**: `docs/support/{ko,en}/<slug>.md` — front matter carries the document ID, category, type, keywords, app version, OS, and the date it was checked.
- **User guide**: `docs/support/{ko,en}/guide/` — read-in-order chapters.
- **In-app guides**: `docs/guides/{ko,en}/<guide-id>.md` — 15 fixed IDs loaded by `LumaURLs.guideRaw`. Do not rename or move these files; the app fetches them by path.
- **Standards**: `docs/internal/SUPPORT_CONTENT_STYLE_GUIDE.md`, `SUPPORT_ARTICLE_TEMPLATE.md`, `SUPPORT_LOCALIZATION_GLOSSARY.md`.
- **Process and checks**: `docs/internal/SUPPORT_CONTENT_VALIDATION.md`.

Build and verify the site before committing documentation changes:

```sh
python3 scripts/build_support_site.py   # regenerates HTML, search index, manifest, hubs
python3 scripts/check_support_site.py   # links, language parity, headings, landmarks, redirects
```

Korean and English documents must describe the same conditions and limits. A new article needs both languages, the same `id`, and a line in `SUPPORT_CONTENT_INVENTORY.md`. Only claim what the code and a build actually do: no invented menu names, settings, numbers, or screenshots.
