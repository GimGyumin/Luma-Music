---
id: SU-9001
title: Privacy and Luma Music
category: privacy
type: concept
order: 1
summary: Where your account information is stored, what leaves the device, and how to manage your data.
keywords: [privacy, security, Keychain, data, diagnostics, iCloud, server, transmission]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [external-services, listenbrainz, change-server-settings]
---

Luma Music connects to your music server. There is no account with the app's maker; your library and account live on your server. This article explains what the app stores on the device and what it sends where.

## What is stored on the device

| Information | Where it is stored |
| :--- | :--- |
| Server address, display name, username | The app's local database |
| Server password, Jellyfin token, custom headers | The device's Keychain |
| ListenBrainz username and token | The Keychain |
| OpenAI API key (if you use it) | The Keychain |
| Library information, favorites, playlist metadata | The app's local database |
| Downloaded music, cache, covers | The app's documents and cache folders |
| Playback history, queue, search history | The app's local database |

This data stays on the device. It isn't synced with iCloud or another device; iCloud sync isn't enabled in the app.

## What leaves the device

The app communicates externally only in these cases:

- **Your music server** — library browsing, streaming, downloads, favorites, and playback sync, using the server address and credentials.
- **LRCLIB** — when the lyrics source allows external lookup, the title, artist, album, and duration are sent to find lyrics.
- **MusicBrainz, Wikipedia, Spotify** — when **Enrich Album & Artist Info** is on, album and artist descriptions and links are fetched.
- **ListenBrainz** — when connected and submission is on, listening history is sent.
- **OpenAI** — when the translation engine is set to OpenAI, lyric text is sent for translation. The app's notice states OpenAI may retain inputs for up to 30 days.
- **Apple Translation** — supported translations are processed on the device.
- **GitHub** — the in-app help (guides) are loaded from the repository. The last saved copy opens offline.
- **Firebase** — performance and crash diagnostics, only when you turn on **Share Diagnostics**.

Each feature can be turned off in settings. Disconnect external services you don't use.

## Diagnostics

- **Share Diagnostics** is off by default.
- When on, it sends performance and crash information to Firebase. The app's notice states that song titles, lyrics, account details, and server addresses are excluded from custom reports.
- Turning it off stops new custom traces immediately, though crash data already queued may still be sent.
- Reporting a problem doesn't attach diagnostics or your server address automatically.

## What the app doesn't do

Luma Music shows no ads and doesn't track you. The app's privacy manifest declares no tracking.

## Manage your data

- **Clear downloads and cache** — Settings → Storage
- **Clear lyrics and translation cache** — the matching item in Settings → Storage
- **Clear search history** — the Search screen
- **Disconnect ListenBrainz** — Settings → Account → ListenBrainz
- **Sign out** — the account screen. Saved server accounts, downloads, cache, pins, and search history are removed from the device.

Library and account data on your server are managed there. The app doesn't delete music from your server.

## What the app doesn't provide

- A Luma Music account, cloud storage, or sync service
- Selling your data or sharing it for advertising

## About legal documents

This article describes how the app actually behaves. It isn't a privacy policy or terms of service. If distribution changes or the scope of data processing grows, a separate legal review is needed.

## Learn more

- [Manage external services and metadata enrichment](external-services.md)
- [Connect ListenBrainz](listenbrainz.md)
- [Change server settings or sign out](change-server-settings.md)
