# Contributing to Luma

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

### UX writing

Every user-visible string has an English and a Korean entry in the string catalog. English uses Sign In/Sign Out and Title Case for controls; Korean uses the approved glossary, 합니다체 for explanations and 하십시오체 for instructions. Alerts name the action, not Yes/No.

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

## Diagnostics invariants

1. Telemetry is observational. No playback, cache, lyrics, search, or network
   decision may read a diagnostics result.
2. Trace names come only from `DiagnosticsTraceName`; attributes/values come from
   the closed `DiagnosticsAttribute`/`DiagnosticsValue` enums. Never build a name
   or attribute from a song, artist, album, account, server, URL, or free-form string.
3. Firebase collection is opt-in and off by default. Tests use the local sink.
   A missing `GoogleService-Info.plist` must never break a build or launch.
4. Never send credentials, query strings, request URLs, server hosts, lyrics,
   listening history, or `Error.localizedDescription`.
5. Do not call the diagnostics API from an audio render callback or a per-frame
   animation loop. Use an actor/MainActor event boundary instead.

See `docs/FIREBASE_DIAGNOSTICS.md`, `docs/PERFORMANCE_TRACES.md`, and
`docs/DIAGNOSTICS_PRIVACY.md`.

## Quality gates

Before pushing, the build must be **warning-free** (excluding the known
acceptable warnings listed below). This repository is **iOS/iPadOS only**; the
macOS target lives in the separate Luma-Mac project.

Run the following commands and inspect the filtered output — it must be empty:

```sh
# iOS Simulator build (required)
xcodebuild -scheme Luma \
  -destination 'generic/platform=iOS Simulator' \
  clean build 2>&1 \
  | grep -E "warning:|error:" \
  | grep -v "/SourcePackages/" \
  | grep -v "appintentsmetadataprocessor"

# Unit tests (required) — needs Xcode 27+ and an iOS Simulator runtime.
# CI picks the newest installed iPhone automatically; locally choose any
# installed iPhone (no model is required).
SIMULATOR_UDID="$(xcrun simctl list devices available | awk -F '[()]' '/iPhone/ {print $2; exit}')"
xcodebuild test -project Luma.xcodeproj -scheme LumaTests \
  -destination "platform=iOS Simulator,id=${SIMULATOR_UDID}" \
  CODE_SIGNING_ALLOWED=NO
```

CI also builds Release and creates an **unsigned archive for verification**.
Signing and device installation are separate manual release steps.

**Toolchain:** Xcode 27+ with the iOS 27 SDK is required. The project uses 42
`#available(iOS 27.0, *)` paths. The default GitHub Actions runner is the
generally available `xcode-27` image (arm64). `LUMA_CI_RUNNER` remains available
for a self-hosted/other runner; `LUMA_XCODE_VERSION` optionally pins an exact
Xcode version; empty selects the newest installed 27.x. Do not lower the project
APIs. The simulator is selected dynamically from the runner's available iPhones.


Any new warning must be fixed or explicitly added to the "Known acceptable
warnings" section with full justification before merging.

---

## Continuous integration

`.github/workflows/ci.yml` runs on every push to `main`/`recovery/**` and on
every pull request:

| Job | What it enforces |
|-----|------------------|
| **iOS Simulator build (warning gate)** | Clean Debug build; fails on any warning or error that is not a documented exception. |
| **iOS Simulator unit tests** | `LumaTests` on an available iPhone simulator. |
| **Authenticated listening journey** | `LumaUITests` against the loopback fixture server. |
| **Release build / archive / IPA** | Release device build, unsigned `.xcarchive`, and an unsigned verification-only IPA. Nothing is published. |

All iOS jobs default to the `xcode-27` runner. Unit and UI jobs use
`.github/actions/select-ios-simulator` to pick the newest available iPhone; do
not hardcode a simulator model.

The gates apply the same filters as the commands above plus the patterns listed
under "Known acceptable warnings". Adding a filter without an entry there is a
silent regression: the entry is what makes the exception reviewable and dated.

Run the same gates locally before pushing:

```sh
SIMULATOR_UDID="$(xcrun simctl list devices available | awk -F '[()]' '/iPhone/ {print $2; exit}')"
xcodebuild test -project Luma.xcodeproj -scheme LumaTests \
  -destination "platform=iOS Simulator,id=${SIMULATOR_UDID}" \
  CODE_SIGNING_ALLOWED=NO
```

See [`docs/RELEASE.md`](docs/RELEASE.md) for the release policy, Xcode 27
runner constraint, manual signing steps and RC2 preservation.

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

The former macOS AppIcon size-mismatch exception is retired with the macOS
target. Reintroduce it only in the Luma-Mac project when that project's icon
set is audited.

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
