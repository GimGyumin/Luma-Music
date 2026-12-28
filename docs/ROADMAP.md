<h1 align="center">Roadmap</h1>
<p align="center"><strong>Good things take time.</strong></p>
<p align="center">The next steps for Luma Music.</p>
<p align="center"><a href="../README.md">Luma Music</a> &nbsp; · &nbsp; <a href="README.md">Guides</a> &nbsp; · &nbsp; <a href="https://github.com/GimGyumin/Luma-Music/discussions">Share feedback</a></p>

---

## Now. Making it feel right.

The app and this GitHub repository are still being refined. We're focusing on playback stability, smooth interactions, consistent design, and clearer documentation.

## November 2026. RC3: player, lyrics, and iPad improvements.

RC3 addresses the previously reported iPad interface issues and substantially updates the player, lyric backgrounds, adaptive lyric scrolling, and English-to-Korean pronunciation fallback. **RC3 is publicly available.** iPad users on earlier previews are encouraged to update. See the [RC3 release notes](releases/v1.0.0-rc3.md) or [download RC3](https://github.com/GimGyumin/Luma-Music/releases/tag/v1.0.0-rc3).

## December 2026. RC4: Apple Watch and lock screen covers.

RC4 (build 261227) loads lock screen covers sooner, adds the **Apple Watch app** to the source, replaces the AGPL-3.0 lyric port with code written from scratch, and keeps request URLs out of the public log. The sideload IPA leaves the watch app out, because sideloading tools cannot sign it; it builds with Xcode. **RC4 is publicly available.** See the [RC4 release notes](releases/v1.0.0-rc4.md) or [download RC4](https://github.com/GimGyumin/Luma-Music/releases/tag/v1.0.0-rc4).

## Next. Final testing before 1.0.

RC4 is the release candidate we intend to be the last before 1.0. Priorities include release-build verification, real-device testing, data retention, and any remaining regressions. If that testing turns something up, one more build may go out first — the date follows readiness, not the other way round.

## January 2027. Luma Music 1.0.

We no longer expect to meet our original **end-of-2026** launch target. The first stable release of **Luma Music 1.0 for iPhone and iPad** is now **targeted for January 2027**, subject to final testing and readiness. The initial stable release is planned for GitHub and sideloading, not TestFlight or the App Store. We appreciate your patience as we prioritize stability and the iPad experience.

## Early 2027. Apple Watch.

The **Apple Watch app** is in the source as of RC4. It browses the library, controls the iPhone and can play on its own, but so far it has been checked only in the watch simulator and briefly on a real watch. It reaches listeners **together with, or slightly after, the 1.0 release** — the watch app depends on the phone app, so the two are built and tested as one release, and a sideloaded IPA cannot carry it.

## Next. Easier to understand.

| Planned improvement | What to expect |
| --- | --- |
| **Feature documentation** | Clear guides explaining how supported features work and what data they need. |
| **Server setup walkthrough** | Beginner-friendly Navidrome configuration and connection instructions. |
| **Simpler onboarding** | More approachable IPA installation and troubleshooting documentation. |

A basic [installation guide](GETTING_STARTED.md) and [feature overview](FEATURES.md) are available now. More detailed tutorials are planned.

## Later in 2027. Distribution and platform expansion.

TestFlight is planned for later in 2027. App Store availability is targeted for late 2027, subject to licensing compliance, testing, and platform review. No date is confirmed.

## 2027. On the Mac.

We're targeting 2027 for a dedicated **Luma Music app for Mac (macOS)**, built as a separate project rather than a macOS target in the existing one.

## As early as 2027, before 2028 at the latest. On Android.

**Android support is planned.** Luma Music is an iPhone, iPad, and Apple Watch app today, and an Android version is planned to arrive **as early as 2027, and before 2028 at the latest**. No Android build is available yet. Dates may change as the project develops.

## If the project keeps growing.

Luma Music is built by one person, with no company behind it. What comes after 1.0 depends on how many people actually use it and cheer it on — and GitHub stars are how that support shows up. If the project keeps growing, more advanced features become possible:

| Possible feature | What it would add |
| --- | --- |
| **TestFlight distribution** | Easier beta builds, already planned for later in 2027. |
| **iCloud sync and playback history** | Your library state and listening history across your own devices. |
| **Apple Music integration** | Working alongside an Apple Music library, where the terms allow it. |

These are directions that extra support would pay for, not dates on a schedule. If you'd like to see them, [starring Luma Music ⭐](https://github.com/GimGyumin/Luma-Music) is the simplest way to help.

---

[Releases](https://github.com/GimGyumin/Luma-Music/releases) &nbsp; · &nbsp; [Documentation](README.md) &nbsp; · &nbsp; [Back to Luma Music](../README.md)

If you're looking forward to what's next, consider [starring Luma Music ⭐](https://github.com/GimGyumin/Luma-Music). A star costs nothing and helps a one-person project reach the people who would enjoy it.

<sub>Plans and priorities can change as the project develops.</sub>
