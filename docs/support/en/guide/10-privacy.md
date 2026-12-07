---
id: MAN-10
title: 10. Privacy
category: manual
type: reference
order: 10
summary: What the app stores on the device, what it sends out, and how to manage your data.
keywords: [user guide, privacy, security, Keychain, diagnostics, delete data]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [privacy, external-services, change-server-settings]
---

Luma Music doesn't create an account with its maker. Your account and library are on your server, and the app stores only what it needs on the device.

## What is stored on the device

- Server address, display name, username
- Server password, Jellyfin token, custom headers — in the Keychain
- ListenBrainz token, OpenAI API key — in the Keychain
- Library information, favorites, playlist metadata
- Downloads, cache, covers
- Playback history, queue, search history

This data stays on the device and isn't synced with iCloud.

## What leaves the device

- **Your server** — library, playback, downloads, sync
- **LRCLIB** — song details when external lyrics are allowed
- **MusicBrainz, Wikipedia, Spotify** — when enrichment is on
- **ListenBrainz** — listening history when submission is on
- **OpenAI** — lyric text when OpenAI is the translation engine
- **GitHub** — the in-app help documents
- **Firebase** — only when you turn on diagnostics sharing

## Diagnostics

Share Diagnostics is off by default. When on, it sends performance and crash information; the app's notice states song titles, lyrics, account details, and server addresses are excluded.

## Manage your data

- Clear cache and downloads in Storage
- Clear search history on the Search screen
- Disconnect ListenBrainz
- Sign out to remove data from the device

## What the app doesn't do

- Show ads or track you
- Sell your data
- Delete music from your server

## Legal documents

This guide describes how the app behaves; it isn't a privacy policy. If distribution or data processing changes, a separate legal review is needed.

## Learn more

- [Privacy and Luma Music](../privacy.md)
- [Manage external services and metadata enrichment](../external-services.md)
- [Change server settings or sign out](../change-server-settings.md)
