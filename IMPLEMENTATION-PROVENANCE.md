# Implementation Provenance

For each component that replaced third-party code or is close to a published
technique, this document records how it was written. Updated on 2026-12-08.

The repository license is MPL-2.0 (see `LICENSE` and `COPYRIGHT`). Upstream
contributors' notices are kept unchanged. This document is an engineering
record, not legal advice. Items marked **review** need counsel before a
commercial release.

## 1. Lyric timing and motion: replaces the AGPL-3.0 AMLL port

- **Replaced:** `Luma/Utilities/AMLL/*`, a Swift adaptation of
  amll-dev/applemusic-like-lyrics (AGPL-3.0-only), plus its conformance tests.
- **New code:** `Luma/Utilities/Lyrics/Motion/*`, with tests in `LumaTests/LyricMotionTests.swift`.
- **Process:** two-party clean room.
  1. A *specification author* (the main agent, which had read the AMLL port) wrote
     `docs/clean-room/LYRIC_MOTION_SPEC.md`. The specification contains only
     observable behaviour, public mathematics (smoothstep, easing, springs,
     Unicode block ranges) and new Luma parameter values. It contains no AMLL
     identifiers, structure or constants.
  2. A separate *implementer* agent built the types from that document only. It
     was explicitly forbidden from opening `Luma/Utilities/AMLL/`,
     `LumaTests/AMLLPortTests.swift`, `LumaTests/Fixtures/amll-reference.json`,
     `applemusic-like-lyrics/`, `docs/fixes/*amll*` or the AMLL project online,
     and from grepping for "AMLL".
- **Behaviour change versus AMLL:** intended. The thresholds were chosen
  independently: for example, a 5 s gap threshold, different dot choreography,
  a different emphasis envelope and different spring constants.
- **Residual risk:** the specification author had seen the AMLL port. The spec
  is written at the level of user-visible behaviour, and every parameter was
  chosen anew. **Review** if strict clean-room standards are required.

## 2. Luma Flow background: replaces the Apache-2.0 Lyricify port

- **Replaced:** `LyricifyBackgroundMesh/GPU/.metal/RendererPreparation`,
  `AppleMusicLyricsBackground` and `LyricifyBassAnalyzer`. Apache-2.0 would have
  been allowed; the port was replaced for independence and power.
- **New code:** `Luma/Views/Main/Player/LumaFlowBackground.metal`,
  `LumaFlowRenderer.swift`, `LumaFlowBackground.swift`, and
  `Luma/Services/Playback/BassPulseAnalyzer.swift`.
- **Sources:**
  - Public description of Apple Music's look: several drifting and rotating
    copies of the cover, a distortion and a Gaussian blur (aadishv.dev,
    "Reverse engineering Apple Music's background gradient").
  - Lyricify Backgrounds (Apache-2.0), read on 2026-12-08: the three-layer
    layout (scales 1.4 / 0.7 / 0.7), rotation periods (120 / 70 / 90 s), the
    10-second back-and-forth of the distortion, the saturation–clamp–scrim
    colour treatment and warping after the blur. These are used with credit.
  - Apple's `MPSImageGaussianBlur`.
  - The RBJ Audio EQ Cookbook (public formulas) for the biquad.
- **Luma's own:** the Metal and Swift code, the pinch-field distortion (no mesh
  data was copied), all grade values other than those above (fitted to a device
  screenshot), and the vertical shading.
- No Apple Music code or shader and no AMLL code was used.
- **Not used:** repositories found under AGPL-3.0 or without a licence.

## 3. Navidrome/Jellyfin ID codec

- **Replaced:** a self-described "exact Swift port" of Navidrome `model/id`
  (GPL-3.0) and Jellyfin `dto.EncodeID` (GPL-2.0).
- **New code:** `Luma/Services/Jellyfin/NavidromeJellyfinIDCodec.swift`.
- The new code is written from the wire-format facts only: 22 base-62 digits ↔
  a 128-bit integer ↔ 32 hex digits, and a reserved namespace where the top
  12 bytes are zero.
- It uses Swift `UInt128`. Interoperability formats are functional facts.
- Existing interop test vectors are retained.

## 4. Crossfade planner thresholds

- **Replaced:** constants that a comment attributed to am-hook (AGPL-3.0), and
  the Rockbox 0.5 s minimum.
- **New values:** −10 dB tail, −16 dB hot start, and a 0.6 s minimum (two beats
  at 200 BPM).
- The quiet-tail idea also appears in Apple patent US8553504B2. **Review** for
  patent clearance before commercial release.
- Remaining Rockbox mentions (ReplayGain formula, gapless trim metadata) are
  descriptions of public formats and formulas, not copied code.

## 5. AutoMix (Luma original, MPL-2.0)

- **Code:** `AutoMixAnalysis*`, `AutoMixRhythm`, `AutoMixPlanner`, and
  `PCMOverlap` (AudioStreaming fork, bass handover).
- **Basis:**
  - published methods: spectral-flux onsets, autocorrelation tempo,
    Viterbi-style beat path, and Krumhansl–Kessler key profiles (published
    research data);
  - the ITU-R BS.1770 interpolator coefficients (standard);
  - equal-power gain law.
- The research documents list AutoMix-Local (no license), AutoMixSuite (GPL-3.0)
  and am-hook (AGPL-3.0) as *reviewed for ideas only*. No code was ported.

## 5a. OpenSubsonic transcoding client (2026-12-09)

`SwiftSonicClient+Transcoding.swift` and `CDLosslessPolicy` are written from the
public OpenSubsonic specification (getTranscodeDecision, getTranscodeStream,
ClientInfo, Limitation, transcodeDecision). No server or client code was read
or copied.

## 6. Trademarks and content

- The Dolby double-D shape and the Apple Lossless mark were removed in favour of
  SF Symbols plus the format name in text. Format names are used descriptively.
- The copyrighted lyric test fixture was replaced by a synthetic TTML
  (`LumaTests/Fixtures/SyntheticDuetSnippet.ttml`).

## 7. Connection-test errors: replaces six GPL-3.0-headed files (2026-12-13)

- **Replaced:** six files whose headers said GPL-3.0-or-later, inherited from
  upstream Cassette files with the same header, although the upstream repository
  license is MPL-2.0:
  - `Luma/Models/Domain/ConnectionTestError.swift`
  - `Luma/Models/Domain/ConnectionErrorPresentation.swift`
  - `Luma/Views/Onboarding/ConnectionErrorView.swift`
  - `Luma/DesignSystem/Platform/PlatformPasteboard.swift`
  - `Luma/DesignSystem/Components/CopyableCodeLabel.swift`
  - `LumaTests/ConnectionTestErrorMappingTests.swift`
- **New code:** the same paths, with the Luma MPL-2.0 header.
- **Process:** two-party clean room, as in §1.
  1. A *specification author* (the main agent, which had read the old files)
     wrote `docs/clean-room/CONNECTION_ERROR_SPEC.md`. It describes observable
     behaviour and the interface that other Luma files already call: case
     names and associated values, catalog keys and strings, diagnostic codes,
     and what the tests must cover. It contains no source code.
  2. A separate *implementer* agent wrote the files from that document. It was
     forbidden from opening the six files, the git history and the upstream
     Cassette checkout. To fit the code to the project it opened
     `ServerService`, the SwiftSonic package sources, design-system tokens and
     the tests that use the shared `StubHTTPTransport`.
- **Disclosed exposure:** one search by the implementer printed one line of the
  old `ConnectionTestError.swift` (`bundle: AppUILanguage.localizationBundle,`),
  a call that the specification already requires.
- **Lines still identical to Cassette:** about 77 across the six files. They are
  interface declarations required by the rest of the app, catalog strings, and
  common SwiftUI modifiers.
- **Residual risk:** the specification author had seen the old code, and the
  interface and strings are kept on purpose. **Review** if strict clean-room
  standards are required.
