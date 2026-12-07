---
id: SU-7002
title: Manage storage and cache
category: downloads
type: concept
order: 2
summary: How downloads differ from the streaming cache, how to set the cache limit, and how to free space.
keywords: [storage, cache, streaming cache, clear cache, space, covers]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [downloads, artwork, storage-problems]
---

Luma Music stores music files and cache on the device. Downloads and the cache serve different purposes, so knowing which is which keeps you from deleting the wrong thing when space runs low.

## Downloads and the cache

| | Downloads | Streaming cache |
| :--- | :--- | :--- |
| Purpose | Offline playback | Faster start next time |
| Kept | Until you remove them | Oldest replaced when the limit is reached |
| Clearing | Remove by song or album | Clear the cache only |
| Quality | Download quality setting | Cache format setting |

Clearing the cache doesn't remove downloaded music or playlists.

## Cache settings

1. Tap the profile button at the top of Home.
2. Open **Settings → Storage**.
3. Adjust the cache limit and format in the cache section.

- **Limit** — the maximum size of the cache. The default is 2 GB; when it's reached, the oldest tracks are replaced first.
- **Cache format** — the quality kept in the cache. Automatic stores whatever format the server sends.
- **Cellular cache** — when off, the app caches only on Wi-Fi.

A larger limit makes replays faster but uses more storage.

## The Storage screen

**Settings → Storage** shows what the app uses on the device.

- Total use and the size of each category — Music, Lyrics Cache, Artwork Cache, Album & Artist Descriptions, Translation Cache, Discover Cache, and so on
- A clear button for each category
- A **Music** section to clear saved music by artist or album
- **Clear automatic music storage** — keeps your saved music and clears automatically accumulated playback data
- **Album Covers** — full cover download and its progress
- **Clear All Cache & Reset Settings** — clears caches and returns playback settings to their defaults. Downloads and the server sign-in stay.

## Free space in order

1. Look at the largest category in **Storage**.
2. Clear just the cache first. Downloads stay.
3. If you still need space, remove downloads for albums you don't listen to.
4. If a full cover download is running, stop it or clear it.

## What clearing the cache does

- The next play of the same song fetches it from the server again, which can be slightly slower.
- Downloaded music and playlists aren't affected.
- Clearing the lyrics and translation cache means they're fetched or translated again.

## Learn more

- [Download music for offline listening](downloads.md)
- [If Luma Music uses more storage than expected](storage-problems.md)
- [Album artwork and player colors](artwork.md)
