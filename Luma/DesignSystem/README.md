# Luma Design System

A lightweight, token-based design system for SwiftUI. The goal is visual consistency across all screens with no magic numbers in view code.

---

## Toolbar and modal controls

The system owns toolbar chrome and native presentation chrome. Do not draw a
second glass, capsule or material surface inside a `ToolbarItem`.

| Action | API |
|---|---|
| Confirm / Done / Save | `Button("Done", role: .lumaConfirm)` (native `.confirm` on iOS 26+, `nil` on iOS 18) |
| Cancel an edit | `Button("Cancel", role: .cancel)` |
| Close a sheet without saving | `LumaToolbarCloseButton` (native `.close` on iOS 26+) |
| Delete | `Button(role: .destructive)` |
| Back | the `NavigationStack` back button; custom only when an unsaved-changes guard requires it |

- Content CTAs outside toolbars use `.lumaGlassAction(prominent: true)` (`.glassProminent`
  on iOS 26+, `.borderedProminent` on iOS 18).
- A toolbar button's label is just its label — no `.background`, `.glassEffect`,
  `.lumaGlassButton` or custom `ButtonStyle` inside the toolbar.
- `CircleToolbarLabel` is a label-only check / X used by edit sheets. The
  system toolbar supplies its glass and hit target.
- Use `.keyboardShortcut(.defaultAction)` only for the non-destructive primary
  action of an alert.

CI enforces the no-custom-chrome rule with `ci_scripts/check_source_policy.py`.

---

## Colors

Defined in two places:

| Source | What lives there |
|--------|-----------------|
| `Assets.xcassets` | `LumaAccent`, `LumaAccentSecondary`, `LumaAccentBackground`, `LumaAccentForeground`, `LumaAccentText`, surfaces and structure tokens — Xcode auto-generates `Color.lumaAccent` etc. with light/dark variants |
| `LumaColors.swift` | Token accessors plus `lumaCoverShadow`, `lumaCoverBorder` — pure Swift constants |

See `LumaColors.md` for the full palette table, WCAG contrast notes, and usage rules.

**Critical rules:**
- `lumaAccent` is for **primary interactive elements only** (play button, scrubber, active toggles, tappable artist name). Never on body copy or captions.
- All text and backgrounds use SwiftUI semantic colors (`Color.primary`, `.secondary`, `Color(.systemBackground)`, etc.).
- Never add custom colors without updating `LumaColors.md`.

---

## Spacing

Use `LumaSpacing` constants everywhere. Never write a literal `CGFloat` for spacing.

```swift
enum LumaSpacing {
    static let xs:    CGFloat = 4
    static let s:     CGFloat = 8
    static let m:     CGFloat = 12
    static let l:     CGFloat = 16   // standard padding
    static let xl:    CGFloat = 20
    static let xxl:   CGFloat = 24
    static let xxxl:  CGFloat = 32
    static let xxxxl: CGFloat = 48
}
```

---

## Corner Radii

```swift
enum LumaCornerRadius {
    static let xs:       CGFloat = 4
    static let s:        CGFloat = 6
    static let standard: CGFloat = 8   // list thumbnails, buttons
    static let large:    CGFloat = 12  // cover art in detail views, mini-player card
    static let pill:     CGFloat = 999 // capsule buttons
}
```

---

## Typography

All font styles are `Font` extensions defined in `LumaTypography.swift`. Use them instead of `.font(.title2)` + `.fontWeight(.semibold)` pairs.

| Token | Spec | Usage |
|-------|------|-------|
| `.lumaPlayerTitle` | `.title`, rounded, bold | Track title in FullPlayerView |
| `.lumaDetailTitle` | `.title2`, rounded, semibold | Album/playlist name in detail header |
| `.lumaSectionTitle` | `.headline`, rounded, semibold | Section headers in scroll views |
| `.lumaBody` | `.body` | Body copy |
| `.lumaCellTitle` | `.callout`, medium | Primary text in list cells |
| `.lumaCellSubtitle` | `.subheadline` | Secondary text in list cells (artist name, owner) |
| `.lumaCaption` | `.caption` | Metadata (year, track count, duration) |

---

## Cover Art

### `CoverArtCard`

The standard wrapper for any cover art thumbnail. Handles async loading, 1:1 clip, and adaptive shadow (light) / border (dark).

```swift
// Standard list thumbnail
CoverArtCard(id: album.coverArt ?? album.id, size: 56)

// Large detail header (album, playlist)
CoverArtCard(id: album.coverArt ?? album.id, size: 220, cornerRadius: LumaCornerRadius.large)

// Mini-player
CoverArtCard(id: track.coverArt ?? track.id, size: 44)
```

**Do not** use `CoverArtView` directly in views and manually apply `.clipShape` + `.shadow`. Always prefer `CoverArtCard`.

**Exception**: flexible-width contexts (2-column grids) where the size is determined by geometry. Use `CoverArtView` + `.lumaCoverStyle(cornerRadius:)` + `GeometryReader` in that case.

### `.lumaCoverStyle(cornerRadius:)`

The view modifier that `CoverArtCard` applies internally. It clips the view and adds:
- A drop shadow in light mode
- A 1pt white-8% border in dark mode (shadows are invisible against dark backgrounds)

---

## Components

### Settings forms

`SettingsSubpageStyle` uses native inset-grouped forms on iOS: semantic grouped
backgrounds, inline navigation titles, green switches, and blue links/checkmarks.
Use `SettingsSectionHeader`, `SettingsSectionFooter`, `SettingsNavigationRow`, and
`SettingsChoiceList` to keep descriptions outside the rounded cards. Rows use
`LumaSettingsLayout` and Dynamic Type fonts; do not give them fixed heights.

### Album navigation

`AlbumNavigationLink(album:namespace:) { namespace in … }` opens album detail.
Album links use the standard NavigationStack push and pop on iOS. macOS uses
the normal detail route.

### Seamless album artwork

`ArtworkEdgeAnalyzer` samples a 64×64 sRGB raster on an artwork preparation task.
`ArtworkEdgeAnalysis` stores only image facts, its algorithm version, and a pixel
fingerprint. The persisted `ArtworkPalette` includes those facts while remaining
compatible with older cache records. `AlbumCoverPreloadService` performs this work
during library preparation, including a disk-only pass for already cached artwork.
Ordinary image loads and album-page tasks never start edge analysis.
`ArtworkImageCache` scopes results/preferences to the account and invalidates facts
on cover replacement.

Compact album pages use `SeamlessArtworkHero` only for a confident opaque uniform
border (or the album's explicit Full-Width preference). It fits the entire image
into a full-width square; no fade or crop removes artwork near the bottom.
The existing dominant-color palette and manual override still determine the page
background. `AlbumAtmosphere` chooses contrast from that canvas, independently of
the layout decision. Edge-analysis version 2 backfills the earlier preparation policy.
Other covers keep `AlbumCoverCardHero`'s inset card. The root navigation stack and
mini player remain responsible for transitions and playback chrome.

### `SongRow`

Standard track cell for album and playlist detail screens.

```swift
// Album context — shows track number
SongRow(song: song, index: index + 1)

// Playlist / search context — shows thumbnail
SongRow(song: song, index: index + 1, showCoverArt: true)

// With download badge
SongRow(song: song, index: index + 1, isDownloaded: true)

// Currently playing (accent title)
SongRow(song: song, index: index + 1, isCurrentTrack: true)
```

### `AlbumRow`

Flat list cell — 56pt thumbnail, name, artist, year.

```swift
AlbumRow(
    albumId: album.id,
    name: album.name,
    artist: album.artist,
    year: album.year,
    coverArtId: album.coverArt
)
```

Use in flat lists (search results, etc.). For grids, use `CoverArtView + lumaCoverStyle` directly.

### `ArtistRow`

List cell with a 44pt round portrait, name and album count. Falls back to the person symbol, because many Subsonic servers supply no artist artwork.

`AlbumRow` and `ArtistRow` share `LibraryRowLayout` (artwork, text lines, full-width hit area). Use it for a new flat library row instead of repeating the stack.

```swift
ArtistRow(artist: artist)
```

### `PlayButton`

The primary "Play" action button — accent-blue capsule, adaptive `lumaAccentText` label, `play.fill` icon.

```swift
PlayButton(action: {
    Task { try? await playerService.play(tracks: songs, startIndex: 0) }
}, isDisabled: songs.isEmpty)
```

Pairs with an icon-only download/cancel button in the same `HStack`.

### `EmptyStateView`

Used for error states, empty libraries, and empty search. Replace all `ContentUnavailableView` usages with this.

```swift
// Error state with retry
EmptyStateView(
    systemImage: "exclamationmark.triangle",
    title: "Unable to Load Album",
    subtitle: error.localizedDescription,
    action: .init(label: "Retry") { Task { await vm.load() } }
)

// Empty state, no action
EmptyStateView(
    systemImage: "music.mic",
    title: "No Artists",
    subtitle: "Your library appears to be empty."
)
```

---

## Adding a new component

1. Create `DesignSystem/Components/MyComponent.swift` with the MPL-2.0 header.
2. Use only design system tokens (no magic numbers, no hardcoded colors).
3. Add a `#Preview` block.
4. Document it in this file under **Components**.

## Adding a new color

1. Add the color set to `Assets.xcassets` with both Any and Dark Appearance variants.
2. Add a row to the palette table in `LumaColors.md` with WCAG notes and permitted uses.
3. Do **not** add a manual `Color` extension — Xcode generates `Color.<assetName>` automatically.

### Album artwork presentation (1008)

Prepared `ArtworkEdgeAnalysis` v3 selects Uniform, Faded or Standard. Uniform
uses `SeamlessArtworkHero` with exact edge color and no fade. Texture/gradients
use `FadedArtworkHero`: full-width square, noninteractive lower gradient and a
single layout-sized title over a separate dark content canvas. Complex edges
keep `AlbumCoverCardHero` inset presentation. Both full-width components request
the 1200 px hero tier; no pixel analysis occurs in view rendering or scrolling.
See [the implementation and validation report](../../docs/fixes/2026-10-21-album-artwork-presentation-v3.md).
