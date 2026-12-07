<p align="center"><sub>LUMA MUSIC &nbsp; / &nbsp; 1.0 RC3 · PUBLIC PRE-RELEASE</sub></p>

<p align="center"><img src="./Luma/Assets.xcassets/AppIcon.appiconset/luma-icon-1024.png" alt="Luma Music" width="112" /></p>

<h1 align="center">Your music, beautifully.</h1>

<p align="center">Your server. Your collection. An extraordinary way to listen.</p>
<p align="center">A native, open-source music player for iPhone and iPad.</p>

<p align="center">
  <a href="https://github.com/GimGyumin/Luma-Music/releases"><img src="https://img.shields.io/github/v/release/GimGyumin/Luma-Music?style=flat-square&color=007AFF&label=release&include_prereleases" alt="Latest release" /></a>
  <a href="https://github.com/GimGyumin/Luma-Music/blob/main/LICENSE"><img src="https://img.shields.io/github/license/GimGyumin/Luma-Music?style=flat-square&color=3B7A57" alt="License" /></a>
  <a href="#requirements"><img src="https://img.shields.io/badge/platform-iOS%20%2F%20iPadOS%2018.6%2B-5B5BD6?style=flat-square" alt="Platform" /></a>
  <a href="docs/support/README.md"><img src="https://img.shields.io/badge/docs-Apple--style%20support-8E8E93?style=flat-square" alt="Support docs" /></a>
</p>

<p align="center">
  <a href="https://github.com/GimGyumin/Luma-Music/releases/tag/v1.0.0-rc3"><strong>Get Luma Music</strong></a>
  &nbsp; · &nbsp;
  <a href="#install-in-altstore-or-sidestore">Install with AltStore or SideStore</a>
  &nbsp; · &nbsp;
  <a href="docs/support/README.md">Support &amp; help</a>
  &nbsp; · &nbsp;
  <a href="#discover-luma">Explore</a>
  &nbsp; · &nbsp;
  <a href="#whats-next">What's next</a>
</p>

---

<p align="center">
  <a href="https://cdn.jsdelivr.net/gh/GimGyumin/Luma-Music@main/assets/demo-mission.mp4"><img src="./assets/demo-preview.gif" alt="Luma Music demo: browsing your library, word-timed lyrics with translation, and landscape lyrics on iPad" width="88%" /></a>
</p>
<p align="center"><sub><a href="https://cdn.jsdelivr.net/gh/GimGyumin/Luma-Music@main/assets/demo-mission.mp4">▶ Watch the full 44-second demo</a> &nbsp;·&nbsp; library, word-timed lyrics, and landscape lyrics in motion</sub></p>

<p align="center"><img src="./Luma-Music-README-Hero.png" alt="Luma Music player" width="100%" /></p>

<p align="center"><sub>iOS &amp; iPadOS 18.6 or later &nbsp; · &nbsp; Navidrome &nbsp; · &nbsp; OpenSubsonic &nbsp; · &nbsp; Supported Jellyfin libraries</sub></p>

---

## Install in AltStore or SideStore

<p align="center">
  <a href="https://altdirect.app/?url=https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json&amp;r=sidestore"><img src="https://img.shields.io/badge/Add_to-SideStore-5B5BD6?style=for-the-badge" alt="Add Luma Music to SideStore" height="34" /></a>
  &nbsp;&nbsp;
  <a href="https://altdirect.app/?url=https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json&amp;r=altstore"><img src="https://img.shields.io/badge/Add_to-AltStore-007AFF?style=for-the-badge" alt="Add Luma Music to AltStore Classic" height="34" /></a>
</p>
<p align="center"><sub>Tap a badge on iPhone or iPad and SideStore or AltStore Classic opens with this source added &nbsp;·&nbsp; <a href="https://altdirect.app/?url=https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json">another sideloader</a> &nbsp;·&nbsp; <a href="https://therealfoxster.github.io/altsource-viewer/view/app/?source=https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json&amp;id=com.kyumin.Music.Luma">preview the source</a></sub></p>

Add the Luma Music source once and every release candidate shows up as an update, instead of a fresh IPA to download and sign each time.

```text
https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json
```

**1.** Open your sideloading app → **Sources** → **+** → paste the address above.
**2.** Open **Luma Music** → **Get**.
**3.** Sign in to your own music server and listen.

**Current public build:** 1.0 RC3 (261116). RC4 is in development.

Prefer a manual install? Download the IPA from [Releases](https://github.com/GimGyumin/Luma-Music/releases/tag/v1.0.0-rc3) and open it in your sideloading app. SideStore and AltStore need to re-sign free-Apple-ID builds on their own schedule; updating through the source keeps that in one place.

> Luma is a **client**, not a music server or a streaming catalog. You need your own compatible server — there is no music inside the app.

---

## What Luma adds

<h2 align="center">It grew out of Cassette. Three places it goes its own way.</h2>
<p align="center">The parts of the player you notice in the first minute.</p>

| | | |
| :--- | :--- | :--- |
| **Lyrics at the speed of the words.**<br>TTML word-timed highlighting with adaptive scrolling, optional translation, and RC3's English-to-Korean pronunciation fallback built on CMUdict. Line-synced lyrics are the starting point, not the whole story. | **Artwork that moves with the music.**<br>The Lyricify background renders your cover and audio-reactive motion on the GPU with Metal, behind the player and its lyrics. | **Playback that holds together.**<br>AirPlay 2, gapless queues, and Crossfade share one native playback engine, and Crossfade steps aside automatically on Bluetooth and AirPlay routes. |

Word timings, translation, pronunciation, and immersive artwork depend on the lyric and cover data that your server or configured source provides. Audio quality depends on the source and output route. Luma Music is developed from the Cassette project and credits it openly; the work above is Luma's own.

---

## Every detail. In harmony.

| | |
| :--- | :--- |
| **Every word matters.**<br>Word-by-word TTML lyrics, optional translation and pronunciation, and music-reactive lyric backgrounds. | **Hear it all.**<br>Lossless and Hi-Res playback where supported, gapless transitions, Crossfade, Dolby Atmos versions, and ReplayGain volume leveling. |
| **Make it yours.**<br>Artwork-focused browsing, library search, queue controls, offline downloads, streaming cache, pins, and playlist recommendations. | **Naturally at home.**<br>Siri, Shortcuts, Spotlight, widgets, Lock Screen controls, VoiceOver, Dynamic Type, and Reduce Motion. |

RC3 adds English-to-Korean pronunciation fallback for supported words. Lyrics depend on compatible timing data and available sources. Audio quality depends on the source and output route.

Battery use depends on brightness, device, network, media format, and audio output. No independently verified battery-life advantage over other players is claimed.

---

## Discover Luma

<h2 align="center">Feel every note.</h2>
<p align="center">Immersive artwork. Beautifully timed lyrics. A player designed around your music.</p>

<p align="center">
  <img src="./assets/screenshots/now-playing.jpg" alt="Immersive Now Playing" width="23%" />
  <img src="./assets/screenshots/lyrics-translation.jpg" alt="Synchronized lyrics and translation" width="23%" />
  <img src="./assets/screenshots/lyrics-pronunciation.jpg" alt="Lyrics with pronunciation" width="23%" />
  <img src="./rc3-lyrics-pronunciation.jpg" alt="RC3 English-to-Korean pronunciation" width="23%" />
</p>

<h2 align="center">A collection that feels like yours.</h2>
<p align="center">From the albums you love to the music on your Lock Screen.</p>

<p align="center">
  <img src="./assets/screenshots/album-page-hopeless-romantic.jpg" alt="Artwork-focused album page" width="38%" />
  <img src="./assets/screenshots/lock-screen-childhood.jpg" alt="Music on the Lock Screen" width="38%" />
</p>

Immersive artwork is available for compatible covers and supported devices.

---

## Support and help

<h2 align="center">An answer for every screen.</h2>
<p align="center">Apple-style support articles, and the same help inside the app.</p>

**[Support center →](docs/support/README.md)** &nbsp;·&nbsp; [English](docs/support/en/README.md) &nbsp;·&nbsp; [한국어](docs/support/README.md) &nbsp;·&nbsp; [User guide](docs/support/en/guide/README.md)

| | | |
| :--- | :--- | :--- |
| [**Getting started**](docs/support/en/set-up-luma-music.md)<br>Install, connect a server, play. | [**Audio quality & Dolby Atmos**](docs/support/en/audio-quality.md)<br>Lossless, Hi-Res, spatial audio. | [**Playback & transitions**](docs/support/en/play-music.md)<br>Gapless, Crossfade, volume leveling. |
| [**Lyrics & translation**](docs/support/en/lyrics.md)<br>Word timing, translation, pronunciation. | [**Downloads & cache**](docs/support/en/downloads.md)<br>Offline music and storage. | [**Siri, widgets, Spotlight**](docs/support/en/siri-and-shortcuts.md)<br>System integration. |
| [**Library & artwork**](docs/support/en/use-your-library.md)<br>Search, playlists, sharing. | [**Troubleshooting**](docs/support/en/report-a-problem.md)<br>Checks by symptom. | [**Privacy & data**](docs/support/en/privacy.md)<br>What stays, what leaves. |

In the app, **Settings → Help & Support** offers 15 short guides — server connection, lossless audio, volume leveling, gapless, Crossfade, offline downloads, streaming cache, lyrics sync, Replay, Pin, privacy, immersive artwork, recommendations, widgets, and Siri — loaded from this repository and kept readable offline.

한국어 사용자를 위한 문서는 [지원 센터](docs/support/README.md)에서 시작합니다. 앱 안에서는 **설정 → 도움말 및 지원**에서 같은 내용을 짧게 볼 수 있습니다.

---

## Requirements

| | |
| :--- | :--- |
| **Device** | iPhone or iPad with iOS / iPadOS **18.6 or later** |
| **Server** | [Navidrome](https://www.navidrome.org), an OpenSubsonic-compatible server, or a supported [Jellyfin](https://jellyfin.org) library |
| **Install** | An IPA sideloading tool such as SideStore or AltStore Classic |
| **Account** | Your own server account — Luma hosts no music |

Luma stores server credentials in the system Keychain and has no built-in advertising SDK.

---

## What's next

<h2 align="center">The beginning of something beautiful.</h2>
<p align="center">Luma Music 1.0 is targeted for January 2027.</p>

| Milestone | Target |
| :--- | :--- |
| **RC4** — Next release candidate | In development |
| **Luma Music 1.0** — First stable iOS/iPadOS release | January 2027 |
| **TestFlight** | Later in 2027 |
| **App Store** | Target: late 2027 |
| **Dedicated macOS app** | 2027 |
| **Dedicated watchOS app** | 2027 |

The January release will be distributed through GitHub via sideloading, not through TestFlight or the App Store. TestFlight is planned for later in 2027, and App Store availability is targeted for late 2027; there is no confirmed date yet. All targets remain subject to testing, licensing compliance, and platform review where applicable.

**Your interest could bring them closer.** Star the repository, share Luma Music, and tell us what you'd love to see next. Your support could help bring TestFlight and App Store availability forward.

**Star to support it, watch to hear about it first.** A star helps more people find Luma — **Watch → Custom → Releases** is what actually delivers the news. Turn it on to receive GitHub release notifications when new builds are published. TestFlight availability will be announced separately.

<p align="center">
  <a href="https://github.com/GimGyumin/Luma-Music"><strong>Star Luma Music</strong></a>
  &nbsp; · &nbsp;
  <a href="https://github.com/GimGyumin/Luma-Music/subscription"><strong>Watch for releases</strong></a>
  &nbsp; · &nbsp;
  <a href="https://github.com/GimGyumin/Luma-Music/discussions">Join the discussion</a>
  &nbsp; · &nbsp;
  <a href="docs/ROADMAP.md">Roadmap</a>
</p>

---

## Your library stays yours.

Your server. Your collection. Luma uses the system Keychain for server credentials and has **no built-in advertising SDK**. **Optional Firebase Crashlytics and Performance diagnostics are off by default**. If you enable **Share Diagnostics**, limited crash and performance information may be sent to Firebase. Custom reports exclude song titles, lyrics, account details, server addresses, and credentials. Disabling sharing stops new custom traces immediately, but Firebase collection changes may require an app restart to fully take effect.

Optional integrations can send data when used: LRCLIB fallback may send track metadata; optional OpenAI translation sends lyric text to its provider; metadata searches may use MusicBrainz, Wikidata, Wikipedia, or Cover Art Archive. Apple translation depends on supported system capabilities. To disable LRCLIB fallback, select **Settings → Display & Lyrics → Lyrics & Translation → Lyrics Source → Server only**.

Unencrypted HTTP connections require explicit confirmation. Prefer HTTPS when possible.

[Privacy & support](docs/SUPPORT.md) &nbsp;·&nbsp; [Privacy and data article](docs/support/en/privacy.md)

## A little better with every release.

We're still polishing Luma Music, its documentation, and this repository. If you like what we're building, **[give the project a ⭐ star](https://github.com/GimGyumin/Luma-Music)**. It helps others discover it.

[Documentation](docs/README.md) &nbsp;·&nbsp; [Support center](docs/support/README.md) &nbsp;·&nbsp; [Roadmap](docs/ROADMAP.md) &nbsp;·&nbsp; [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) &nbsp;·&nbsp; [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose) &nbsp;·&nbsp; [Contribute](CONTRIBUTING.md)

---

## 📜 Credits & Licensing

Luma Music is an **AI-assisted, open-source music player developed from the Cassette project**. It is an independent third-party client and is not affiliated with Apple.

### Acknowledgements

- **Cassette** — Mozilla Public License 2.0 (MPL-2.0).
- **Apple Music Like Lyrics (AMLL)** — GNU Affero General Public License v3.0 only (AGPL-3.0-only).

The repository's root license is **Mozilla Public License 2.0 (MPL-2.0)**. The repository also contains components governed by different licenses; the root license **does not relicense AMLL-derived code**.

Distribution of combined application binaries requires compliance with all applicable license terms. Because the application links AMLL-derived code, distributing the combined work must also satisfy applicable AGPL-3.0 requirements, including corresponding-source obligations.

For copyright attribution and third-party licensing details, see:

- [LICENSE](LICENSE)
- [NOTICE](NOTICE)
- [COPYRIGHT](COPYRIGHT)
- [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)

> **Licensing note:** The exact obligations for a distributed binary depend on the components and their manner of combination. Review the applicable licenses before redistribution.

---

<p align="center"><strong>Luma Music</strong><br><em>Your music, beautifully.</em></p>
