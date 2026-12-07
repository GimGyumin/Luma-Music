---
id: SU-1002
title: System requirements for Luma Music
category: getting-started
type: reference
order: 2
summary: The device, operating system, server, and network conditions Luma Music needs.
keywords: [system requirements, iOS 18.6, iPadOS, devices, server, network, storage]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [about-luma-music, install-and-update, supported-servers]
---

Luma Music runs on iPhone and iPad, and it needs a music server of your own before it can play anything. Check the conditions below, then install the app.

## Device and operating system

| Item | Requirement |
| :--- | :--- |
| Device | iPhone or iPad |
| Operating system | iOS 18.6 or later, iPadOS 18.6 or later |
| Screen | Portrait and landscape |
| Mac, Apple Watch, Apple TV | Not supported. |

Luma Music is built for iPhone and iPad. Running the iPhone app on a Mac is not supported, and there is no macOS app yet. There is no Apple Watch app either.

## Music server

Luma Music doesn't provide music, so you need one of the following:

- A server that offers the OpenSubsonic or Subsonic API, such as Navidrome
- A supported Jellyfin library — adding your Jellyfin account gives you finer control over playback quality and playback method

You also need the server address (for example, `music.example.com`) and a username and password on that server. Differences between server types are covered in [About supported music servers](supported-servers.md).

## Network

- You need a network that can reach the server. If the server is on your network, connect over Wi-Fi.
- Playback works over cellular, but it uses mobile data. For quality and download settings, see [Change audio quality](audio-quality.md) and [Download music for offline listening](downloads.md).
- A server address that starts with `https://` encrypts the connection. Luma Music also accepts `http://` addresses, but your username and password may then travel unencrypted.
- When the app looks for servers on your network, iOS may ask for local network access. If you don't allow it, you can still connect by typing the address.

## Storage

Besides the app, the device stores:

- Library information and reduced-size album covers
- Downloaded music files
- The streaming cache
- Cached lyrics and translation results

Downloads and the cache can take a lot of space. How much you need depends on the size of your library and your download quality, so check free space before you start. You can review and clear usage in **Settings → Storage**.

## Installation tool

Luma Music isn't available on the App Store or TestFlight yet. Installing the IPA file requires a sideloading tool such as SideStore or AltStore, and depending on the tool you may need an Apple ID and a computer or a second device. Follow the instructions for the tool you use.

## Requirements for individual features

| Feature | Also needs |
| :--- | :--- |
| Siri and Shortcuts | The Shortcuts app and Siri turned on |
| Widgets | A widget added to the Home Screen or Lock Screen |
| AirPlay | An AirPlay-capable device on the same network |
| ListenBrainz | A ListenBrainz account and token |
| Lyric translation (OpenAI) | Your own OpenAI API key |
| External metadata | An internet connection — used only when filling in album and artist details. |

## Learn more

- [Install and update Luma Music](install-and-update.md)
- [Set up Luma Music on iPhone or iPad](set-up-luma-music.md)
- [About supported music servers](supported-servers.md)
