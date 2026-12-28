<h1 align="center">Getting started</h1>
<p align="center"><strong>Your music, a few steps away.</strong></p>
<p align="center"><a href="README.md">All guides</a> &nbsp; · &nbsp; <a href="../README.md">Luma Music</a> &nbsp; · &nbsp; <a href="support/README.md">Support center</a></p>

---

## Before you begin.

You need an **iPhone with iOS 18.6+** or an **iPad with iPadOS 18.6+**, access to **your own compatible music server**, and a way to sign and sideload an IPA (for example, SideStore or AltStore).

**iPad note:** the iPad UI issues reported against earlier previews were addressed in RC3, and RC4 is the latest build for iPad users. If you are still on RC1, RC2, or RC3, update first.

**iPad 안내:** 이전 프리뷰에서 보고된 iPad UI 문제는 RC3에서 수정되었습니다. iPad 사용자는 최신 빌드인 RC4로 업데이트해 주세요.

Luma is a client app for Navidrome, OpenSubsonic-compatible servers, and supported Jellyfin libraries. It does **not** provide or host a music catalog.

## 1. Choose a release.

Go to **[GitHub Releases](https://github.com/GimGyumin/Luma-Music/releases)** and read the notes for the build you select.

[RC4](https://github.com/GimGyumin/Luma-Music/releases/tag/v1.0.0-rc4) is the latest published preview; [RC3](https://github.com/GimGyumin/Luma-Music/releases/tag/v1.0.0-rc3), [RC2](https://github.com/GimGyumin/Luma-Music/releases/tag/v1.0.0-rc2), and [RC1](https://github.com/GimGyumin/Luma-Music/releases/tag/v1.0.0-rc1) are earlier releases. None is stable 1.0. RC4 includes the iPad UI fixes introduced in RC3 and the changes in its release notes.

## 2. Install the IPA.

Use a compatible signing/sideloading method, then follow that tool's installation instructions for your device and signing account.

There is **no App Store or TestFlight distribution** at present, and the macOS app is not available yet.

## 3. Connect your music server.

Open Luma and follow the server connection flow. Enter the address and credentials for your **own** supported server.

Prefer HTTPS. If connection fails, check the address, network access, account details, and whether the server supports the appropriate API.

## 4. Enjoy your collection.

Browse albums and playlists, adjust playback settings, and use supported offline downloads.

Some features depend on source data: lyrics require a compatible provider, word-timed animation requires timing, pronunciation needs a pronunciation layer, and immersive artwork is not available for every cover.

---

## Don't have a server yet?

A detailed, Luma-specific **Navidrome setup walkthrough is planned**. For now, use your chosen server project's official documentation to set it up and confirm it is reachable before connecting Luma.

[Feature overview](FEATURES.md) &nbsp; · &nbsp; [Support center](support/README.md) &nbsp; · &nbsp; [Troubleshooting](support/en/troubleshooting.md) &nbsp; · &nbsp; [Roadmap](ROADMAP.md)
