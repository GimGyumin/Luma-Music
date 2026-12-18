# Dependency Licenses

Pins come from
`Luma.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`.
Licenses were read from the actual checkouts in
`build/EvalDerivedData/SourcePackages/checkouts`. Linkage was checked against
the target `packageProductDependencies` and the release binary's symbols.
Updated on 2026-12-08.

## Linked into Luma.app

| Project | Source | Version / revision | License | Purpose | Notice duty | Distribution compatibility | Notes / risk |
|---|---|---|---|---|---|---|---|
| AudioStreaming (modified) | github.com/dimitris-c/AudioStreaming | 1.4.5 / e28a74b7 | MIT | Streaming decode, PCM mixing | Include copyright + license | All channels | Luma patches in `Packages/AudioStreaming/LUMA_PATCHES.md`. Upstream file headers carry Xcode boilerplate "All rights reserved"; the MIT LICENSE governs. |
| SwiftSonic | github.com/MathieuDubart/swiftsonic | local copy, CHANGELOG 0.9.0 (2026-07-17); imported in this repository by commit 982857c3a (2026-10-01); upstream git revision cannot be established (no VCS metadata in the copy) | MIT | Subsonic/OpenSubsonic client | Include notice | All | Upstream revision unknown. |
| libogg (binary) | github.com/sbooth/ogg-binary-xcframework | 0.1.2 / c0e822e1 | BSD-3-Clause (Xiph.Org) | Ogg container | Notice in binary distributions | All | Third-party-built binary; rebuild from source if supply-chain policy requires it. |
| libvorbis 1.3.7 (binary) | github.com/sbooth/vorbis-binary-xcframework | 0.1.2 / 842020ea | BSD-3-Clause (Xiph.Org) | Vorbis decode | Notice | All | Same as libogg. |
| firebase-ios-sdk (Core, Crashlytics, Performance, Installations, Sessions, RemoteConfigInterop, ABTesting) | github.com/firebase/firebase-ios-sdk | 13.2.0 / efad2b78 | Apache-2.0 | Crash and performance diagnostics | Include license + NOTICE | All | Data-collection disclosure is required in App Store privacy labels (see `docs/DIAGNOSTICS_PRIVACY.md`). |
| GoogleUtilities | github.com/google/GoogleUtilities | 8.1.5 / 5459ee56 | Apache-2.0 | Firebase support | Notice | All | Bundles IsAppEncrypted (MIT). |
| IsAppEncrypted | inside GoogleUtilities | — | MIT (© 2017 Landon J. Fuller) | Firebase support | Notice | All | |
| libunwind `dwarf.h` | inside firebase Crashlytics | — | MIT (© 2003-2005 HP) | Crash symbolication | Notice | All | |
| GoogleDataTransport | github.com/google/GoogleDataTransport | 10.1.1 / ba3358d3 | Apache-2.0 | Firebase upload | Notice | All | |
| Promises (FBLPromises) | github.com/google/promises | 2.4.1 / f4a19a3c | Apache-2.0 | Firebase support | Notice | All | |
| nanopb | github.com/firebase/nanopb | 2.30910.1 / 3851d94a | Zlib | Firebase protobuf | Attribution appreciated; no notice strictly required | All | |

## Resolved but not linked (no distribution obligation today)

| Project | License | Why present |
|---|---|---|
| GoogleAppMeasurement 13.2.0 | Proprietary binary; wrapper repo Apache-2.0 | Firebase package graph; 0 symbols in the release binary |
| google-ads-on-device-conversion 3.8.0 | Proprietary binary | Same |
| abseil-cpp-binary, grpc-binary, leveldb, app-check, gtm-session-fetcher, interop-ios-for-google-sdks | Apache-2.0 / BSD-3-Clause | Same |

If any of these become linked (for example by adding Analytics), re-audit.
The proprietary binaries carry Google's terms of service.

## Bundled data

| Data | License | Notes |
|---|---|---|
| CMU Pronouncing Dictionary (`Luma/Resources/Pronunciation/cmudict.txt`) | BSD-2-Clause-style (CMU) | `cmudict.dict` from github.com/cmusphinx/cmudict at 0f8072f8 (2024-12-17), byte-identical (git blob 2c041174). |

## Removed in this overhaul

AMLL (AGPL-3.0) is being removed; see IMPLEMENTATION-PROVENANCE §1. The
Lyricify Backgrounds port (Apache-2.0) has been replaced.
