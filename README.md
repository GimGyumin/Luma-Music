<p align="center"><img src="./Luma/Assets.xcassets/AppIcon.appiconset/luma-icon-1024.png" alt="Luma Music app icon" width="112" /></p>

<h1 align="center">Luma Music</h1>

<p align="center"><strong>Your music, beautifully.</strong></p>

<p align="center">A native, open-source music player for iPhone and iPad.<br>Connect your own server and enjoy your library with timed lyrics, living artwork, and gapless playback.</p>

<p align="center">
  <a href="https://github.com/GimGyumin/Luma-Music/releases/tag/v1.0.0-rc4"><strong>Download</strong></a>
  &nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="https://gimgyumin.github.io/Luma-Music/en/">Website</a>
  &nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="https://gimgyumin.github.io/Luma-Music/en/support/">Support</a>
  &nbsp;&nbsp;·&nbsp;&nbsp;
  <a href="https://gimgyumin.github.io/Luma-Music/ko/">한국어</a>
</p>

<p align="center">
  <a href="https://gimgyumin.github.io/Luma-Music/"><img src="https://img.shields.io/badge/NEW-Official_Website_Open-007AFF?style=for-the-badge" alt="The official website is now open" height="30" /></a>
</p>

<p align="center"><strong>The official Luma Music website is now open.</strong><br><a href="https://gimgyumin.github.io/Luma-Music/">gimgyumin.github.io/Luma-Music</a><br>Explore the app, download the latest build, and read support articles in English and Korean.<br>공식 홈페이지가 오픈했습니다. 앱 소개, 다운로드, 지원 문서를 한곳에서 볼 수 있습니다.</p>

<p align="center"><img src="./assets/screenshots/three-devices.png" alt="Luma Music on Apple Watch, iPad, and iPhone" width="100%" /></p>

<p align="center"><sub>Luma Music on Apple Watch, iPad, and iPhone. The Apple Watch app is in the source and is not part of the sideload IPA.</sub></p>

<p align="center"><img src="./Luma-Music-README-Hero.png" alt="Luma Music on iPhone" width="100%" /></p>

<p align="center"><sub>1.0 RC4 (261227) · Public pre-release · iOS and iPadOS 18.6 or later</sub></p>

<p align="center"><a href="https://gimgyumin.github.io/Luma-Music/images/film-30s.mp4"><img src="./assets/film-preview.webp" alt="Preview of the 30-second Luma Music film: search, Smart Shuffle, and word-by-word lyrics" width="100%" /></a></p>

<p align="center"><a href="https://gimgyumin.github.io/Luma-Music/images/film-30s.mp4"><strong>Watch the 30-second film with sound</strong></a>
&nbsp;&nbsp;·&nbsp;&nbsp;
<a href="https://gimgyumin.github.io/Luma-Music/en/#film">See all films</a><br><sub>Shot on an unreleased development build. Music: Funkeriffic, Kevin MacLeod (CC0)</sub></p>

---

## Highlights

**Lyrics, word by word.**
Word-timed TTML lyrics with smooth scrolling, optional translation, and English-to-Korean pronunciation.

**Artwork that moves with the music.**
Your album cover fills the player with colour and motion, rendered on the GPU with Metal.

**Playback that flows.**
Gapless queues, Crossfade, AirPlay 2, lossless and Hi-Res where supported, Dolby Atmos versions, and ReplayGain volume levelling.

**At home on your device.**
Offline downloads, Siri, Shortcuts, Spotlight, widgets, Lock Screen controls, VoiceOver, Dynamic Type, and Reduce Motion.

**On your wrist.**
An Apple Watch companion app is in the source. It is built with Xcode and is not part of the sideload IPA, because sideloading tools cannot sign a watch app.

<p align="center">
  <img src="./assets/screenshots/now-playing.jpg" alt="Now Playing screen showing Wanna Be Startin' Somethin' by Michael Jackson with the lossless badge" width="23%" />
  <img src="./assets/screenshots/lyrics-translation.jpg" alt="Lyrics screen showing an English lyric line with its Korean translation" width="23%" />
  <img src="./assets/screenshots/lyrics-pronunciation.jpg" alt="Lyrics screen showing Korean lyrics with romanized pronunciation" width="23%" />
  <img src="./assets/screenshots/album-page-hopeless-romantic.jpg" alt="Album page for Hopeless Romantic by BIG Naughty with a large cover and track list" width="23%" />
</p>

<p align="center"><sub>Lyric timing, translation, and artwork effects depend on the data your server provides and on your device.</sub></p>

---

## What you need

| | |
| :--- | :--- |
| **Device** | iPhone or iPad with iOS or iPadOS 18.6 or later |
| **Server** | [Navidrome](https://www.navidrome.org), an OpenSubsonic-compatible server, or a supported [Jellyfin](https://jellyfin.org) library |
| **Install** | A sideloading app such as SideStore or AltStore Classic |

Luma Music is a player, not a streaming service. It doesn't include any music.

---

## Install

1. In SideStore or AltStore, go to **Sources**, tap **+**, and add this source:

   ```text
   https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json
   ```

2. Open **Luma Music** and tap **Get**.
3. Open the app and sign in to your music server.

New builds then arrive as updates. You can also download the IPA from [Releases](https://github.com/GimGyumin/Luma-Music/releases) and open it in your sideloading app.

<p align="center">
  <a href="https://altdirect.app/?url=https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json&amp;r=sidestore"><img src="https://img.shields.io/badge/Add_to-SideStore-5B5BD6?style=for-the-badge" alt="Add to SideStore" height="30" /></a>
  &nbsp;
  <a href="https://altdirect.app/?url=https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json&amp;r=altstore"><img src="https://img.shields.io/badge/Add_to-AltStore-007AFF?style=for-the-badge" alt="Add to AltStore Classic" height="30" /></a>
</p>

---

## Get help

- [Luma Music Support](https://gimgyumin.github.io/Luma-Music/en/support/): setup, playback, lyrics, downloads, and troubleshooting.
- In the app: **Profile → Settings → Help & Support**.
- [Report a problem](https://github.com/GimGyumin/Luma-Music/issues/new/choose) or [join the discussion](https://github.com/GimGyumin/Luma-Music/discussions).

한국어 지원 문서는 [Luma Music 지원](https://gimgyumin.github.io/Luma-Music/ko/support/)에서 볼 수 있습니다.

---

## Privacy

Luma Music has no account of its own and no advertising SDK. Server credentials stay in the Keychain on your device. Optional crash and performance diagnostics stay off until you turn on **Share Diagnostics**. Optional features such as online lyrics, translation, and metadata lookups contact their services only when you use them. [Learn more about privacy](docs/support/en/privacy.md).

---

## What's next

**RC4 (build 261227) is out.** It loads lock screen covers sooner, adds the Apple Watch app to the source and replaces the last AGPL-licensed lyric code. See its [release notes](docs/releases/v1.0.0-rc4.md). RC4 is the release candidate we intend to be the last before Luma Music 1.0 for iPhone and iPad, which is targeted for January 2027 and distributed through GitHub. TestFlight is planned for later in 2027, the App Store is a goal for late 2027, a Mac app is planned for 2027, and Android support is planned as early as 2027 and before 2028 at the latest. Dates may change. See the [Roadmap](docs/ROADMAP.md).

If the project keeps growing, more advanced features become possible — TestFlight distribution, iCloud sync and playback history, Apple Music integration. Starring the repository is the simplest way to help that happen.

To hear about new builds, choose **Watch → Custom → Releases** on this repository.

---

## For developers

[Contributing](CONTRIBUTING.md) · [Architecture](docs/ARCHITECTURE.md) · [Documentation](docs/README.md) · [Release notes](docs/releases/v1.0.0-rc4.md)

---

## License

Luma Music is developed from the [Cassette](https://github.com/MathieuDubart/cassette) project by Mathieu Dubart.

- The repository is licensed under the **Mozilla Public License 2.0** (MPL-2.0).
- The AGPL-3.0 port of **Apple Music Like Lyrics (AMLL)** that earlier builds contained is gone. The lyric motion is new code written from a behaviour specification; [IMPLEMENTATION-PROVENANCE.md](IMPLEMENTATION-PROVENANCE.md) records how. Builds before RC4 still carry the AGPL-3.0-only code and its obligations.
- Files that were rewritten from Cassette keep their MPL-2.0 header and are listed in [MPL-COVERED-FILES.md](MPL-COVERED-FILES.md).

See [LICENSE](LICENSE), [NOTICE](NOTICE), [COPYRIGHT](COPYRIGHT), and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

<p align="center"><sub>Luma Music is an independent open-source project. It is not affiliated with or endorsed by Apple.</sub></p>
