# License Audit — 2026-12-08

**Scope:**

- Source in `Luma/`, `LumaWidgets/`, `LumaTests/`, `LumaUITests/` and `Packages/`.
- All Swift packages in `Package.resolved`, including the indirect ones.
- Binaries shipped in the app.
- Bundled resources.
- External data services.

**Method:** read the license files in each checkout, check which targets link
which products, check symbols in the built binary, search comments for
provenance claims, and review the history of the research documents.

This is an engineering audit, **not legal advice**. Items marked
**Counsel** need a lawyer before a commercial or App Store release.

Details: [DEPENDENCY-LICENSES.md](DEPENDENCY-LICENSES.md) ·
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) ·
[IMPLEMENTATION-PROVENANCE.md](IMPLEMENTATION-PROVENANCE.md).

## 1. Repository license and contributors

- **Repository license:** MPL-2.0. The upstream project is Cassette/Luma by Mathieu
  Dubart; the Luma modifications are © 2026 Kyumin.
- **Contributor rights:** nothing was relicensed. MPL-2.0 is file-level copyleft:
  - Distributing a binary requires offering the source of MPL-covered files. A
    public GitHub repository satisfies this.
  - MPL-2.0 is compatible with App Store, TestFlight, IPA and sideloading
    distribution.
  - New proprietary files may be combined with MPL files.
- **Implication for distribution:** fully proprietary distribution would need
  either every copyright holder's consent or replacement of their MPL files.
  That is outside the scope of this audit; **Counsel**.
- **Inventory:** [MPL-COVERED-FILES.md](MPL-COVERED-FILES.md) lists the files that
  carry Mathieu Dubart's copyright (612 Swift files on 2026-12-13). Files rewritten
  line by line on the `refactor/rewrite-cassette-derived-code` branch remain on
  that list: an edit of an MPL file is a modified version, not a new work.

## 2. Findings and resolutions

| # | Finding | Severity | Resolution | Status |
|---|---|---|---|---|
| 1 | `Luma/Utilities/AMLL/*`: AGPL-3.0-only Swift port linked into the app. AGPL conflicts with App Store terms and closed distribution. | Blocker | Clean-room reimplementation `Luma/Utilities/Lyrics/Motion/*` (see provenance §1). AMLL sources, AGPL license text, AMLL conformance tests and fixture deleted. | Resolved in code; **Counsel** may want to review the clean-room record. |
| 2 | `NavidromeJellyfinIDCodec`: claimed "exact port" of GPL-3.0 and GPL-2.0 code. | High | Rewritten from the wire format (provenance §3). | Resolved |
| 3 | Crossfade constants attributed to am-hook (AGPL-3.0). | Medium | Replaced with Luma's own values. | Resolved |
| 4 | Lyricify Backgrounds (Apache-2.0) | Low (compatible) | The port was replaced by Luma's own shader. Layer layout, rotation periods, colour clamp and warp-after-blur order follow the project, so its licence ships in the app and it is credited. | Resolved |
| 5 | Dolby double-D logo and Apple Lossless mark drawn in the UI | Trademark | Replaced by SF Symbols plus text. | Resolved |
| 6 | Copyrighted lyrics in a test fixture | Copyright | Replaced by a synthetic fixture. | Resolved |
| 7 | BSD-3 and MIT notices for shipped binaries missing in app and docs (Xiph, IsAppEncrypted, libunwind, nanopb, Firebase). | Compliance | Full texts in `Luma/Resources/Licenses`, listed in About › Open Source and in THIRD-PARTY-NOTICES. | Resolved |
| 8 | MusicBrainz, Wikimedia and LRCLIB User-Agent without contact (violates the MusicBrainz API policy). | Terms | `Luma/<ver> ( repo URL )`; no user data sent. | Resolved |
| 9 | `music.apple.com` HTML scraping (artwork and motion artwork lookup) | Terms of use | Re-checked 2026-12-15. Scope in code: two storefront search-page fetches in `Luma/Services/AppleMusic/AppleMusicArtworkProvider.swift` (`storefrontAlbums` and the artist counterpart) that parse HTML. The catalog calls in `AppleMusicCatalogService.swift` use `api.music.apple.com`. The lookup is gated by `AppleArtworkNetworkAccess.lookupKey`, which is **off by default** (`lookupByDefault = false`) and switched by a Settings toggle that states the data sent. Behaviour unchanged. Apple's terms restrict automated access; option for counsel: limit the lookup to the official API with the user's own token. | **Open — Counsel** |
| 10 | Apple patent US8553504B2 cited for the quiet-tail crossfade idea | Patent | Documented. | **Open — Counsel** |
| 11 | Proprietary Google binaries resolved but not linked | Info | Re-audit if Analytics is added. | Monitor |
| 12 | Xiph binaries are third-party builds (sbooth) | Supply chain | Optional: build from source. | Monitor |
| 13 | cmudict and SwiftSonic upstream revisions not recorded | Provenance | cmudict recorded in DEPENDENCY-LICENSES (2026-12-15). SwiftSonic recorded as CHANGELOG 0.9.0, imported in commit 982857c3a; the upstream revision cannot be recovered from the copy. | Closed as far as the evidence allows |
| 14 | `docs/research/zero-base-2026-12-03/*` stores upstream file paths and SHA-256 hashes of GPL/AGPL projects | Info | Metadata only, no code; not shipped. | OK |
| 15 | Local `applemusic-like-lyrics/` checkout (AGPL) | Info | Git-ignored and not built or shipped; may be deleted locally. | OK |
| 16 | Six files carried a GPL-3.0-or-later header inherited from upstream Cassette files (connection-test errors, error view, clipboard helper, copyable code label and their tests), though the repository license is MPL-2.0. | High | Replaced by a two-party clean-room reimplementation (provenance §7). | Resolved in code; **Counsel** may want to review the clean-room record. |
| 17 | 279 Swift files in `Luma*/` had no license header. | Compliance | MPL-2.0 notice added that points to COPYRIGHT and NOTICE; 26 of them share 10 or more lines with Cassette and are flagged in [MPL-COVERED-FILES.md](MPL-COVERED-FILES.md). | Resolved. Origin check on 2026-12-15 against `cassette-lab/main` (435 Swift files): none of the 16 non-test files has a same-name upstream file; their non-trivial lines match upstream for 4% to 35% of lines, spread over many upstream files (largest single source: 37 lines of `EditServerView` in `OnboardingServerSignInView`, 9%). The overlap is generic SwiftUI and Swift idiom, which fits independent authorship but does not prove it. The 10 test files in the list were renamed or split since, so they no longer exist under those names. **Counsel** may still want to see the method. |

## 3. External data and services

| Service | Data license or terms | Use | Notes |
|---|---|---|---|
| OpenSubsonic/Navidrome (user's server) | User's own data | Library, credits (`contributors`) | — |
| MusicBrainz | Core data CC0; supplementary data CC BY-NC-SA | ISRC lookup, credits relationships | Use core data only (relationships are core). Rate limit 1 request/s with a User-Agent. |
| Cover Art Archive | Per-image | Recommendations artwork | — |
| ListenBrainz | CC0 listens | Scrobble and recommendations (opt-in) | — |
| LRCLIB | Community lyrics; terms permissive for API clients | Lyrics | Lyrics remain copyrighted by their owners; display only. |
| Wikipedia / Wikidata / Commons | CC BY-SA 4.0 / CC0 / per file | Descriptions, artist images | Attribution required when text is shown. |
| Apple Music API, iTunes Search | Apple Media Services terms | Catalog metadata with the user's token | — |
| Spotify Web API, OpenAI | Their developer terms; user-supplied keys | Optional features | — |
| Firebase | Google terms | Diagnostics | Privacy label |

## 4. Distribution readiness

| Channel | Blocked by code licenses? | Remaining |
|---|---|---|
| GitHub (source) | No | — |
| IPA / sideload / TestFlight | No | Open items 9 and 10 for commercial use |
| App Store | No (AGPL removed) | Items 9 and 10 (**Counsel**), privacy labels |
| Proprietary closed source | MPL files remain MPL | Contributor consent or rewrite (§1) |
