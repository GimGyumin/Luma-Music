---
id: TS-1011
title: If Luma Music uses more storage than expected
category: troubleshooting
type: troubleshooting
order: 11
summary: See what is using space when the app's storage looks larger than expected, and how to reduce it.
keywords: [storage, space, cache, downloads, covers, clear]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [storage-and-cache, downloads, artwork]
---

The space the app uses comes from downloaded music, the streaming cache, covers, and cached lyrics and translations. Seeing which category is large makes the order of clearing obvious.

## Before you begin

- Check total use and the size of each category in **Settings → Storage**.
- Check whether download quality is set to Lossless. A lossless download takes far more space for the same album.
- Compare with the per-app storage view in iOS settings, which also shows system data.

## Try these steps first

1. **Clear the cache** — clear the cache item in Storage. Downloads stay.
2. **Remove downloads you don't play** — clear by artist or album in the Music section.
3. **Clear covers** — if a full cover download is running, stop or clear it.
4. **Clear automatic music storage** — keeps saved music and clears automatically accumulated data.

## Why it looks large

- A lossless album can take several times the space of a lossy one.
- Downloading every cover up front can reach hundreds of megabytes.
- A large cache limit keeps old songs around.
- Translation results are cached too.

## If clearing doesn't reduce it

- iOS's storage display includes system data and can lag. Restart the device and check again.
- Deleting the app removes all its data; after reinstalling, downloads must be fetched again. The server's library returns when you sign in.

## If it still doesn't work

- In a [problem report](report-a-problem.md), include the category sizes from the Storage screen, the app version, and the device model.
- If one category (for example the cache) is unusually large, note its size before clearing it.

## Learn more

- [Manage storage and cache](storage-and-cache.md)
- [Download music for offline listening](downloads.md)
- [Album artwork and player colors](artwork.md)
