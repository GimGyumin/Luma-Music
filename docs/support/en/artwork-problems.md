---
id: TS-1009
title: If album artwork doesn't appear
category: troubleshooting
type: troubleshooting
order: 9
summary: What to check when covers are blank or only partly present, or immersive artwork doesn't apply.
keywords: [album artwork, cover, image, immersive, colors]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [artwork, storage-and-cache, library-missing-or-stuck]
---

Album covers depend on the images your server provides. Use these checks when covers are missing or only some appear.

## Before you begin

- Check whether the cover appears in the server's web interface.
- If the server has no cover, the app can't show one.
- Confirm the device has a network connection.

## Try these steps first

1. **Reopen the album** — close the album screen and open it again.
2. **Sync Library Data** — tap the profile button → Account → Sync Library Data.
3. **Download all covers** — start the full download in Settings → Storage → Album Covers.
4. **Reopen the app** — quit it completely and launch it again.

## Checks by symptom

### No covers appear at all

- The server may not provide covers, or its cover paths may be wrong.
- The cover cache may be damaged. Clear the album cover item in Storage and download again.

### Only some albums have no cover

- The server may have no cover for that album, or one at low resolution.
- Set the cover for that album on the server.
- Compilations with several artists can end up with a different cover.

### Covers show but immersive artwork doesn't apply

- Immersive artwork applies only to covers that qualify. The edges must extend naturally and the resolution must be sufficient.
- Check that **Immersive Album Artwork** is on in **Settings → Music → Albums**.

### The colors look different from what you expect

- Colors are calculated from the cover, so they change when the cover changes.
- Turning off matching the album background to appearance shows the colors without brightness adjustment.

## If it still doesn't work

- In a [problem report](report-a-problem.md), include the album name, server type, and whether the cover exists.
- Check the server log for errors on cover requests.

## Learn more

- [Album artwork and player colors](artwork.md)
- [Manage storage and cache](storage-and-cache.md)
- [If music is missing or your library won't finish updating](library-missing-or-stuck.md)
