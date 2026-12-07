---
id: SU-6003
title: Album artwork and player colors
category: lyrics-artwork
type: concept
order: 3
summary: How immersive artwork, the moving background, and colors taken from the cover work in the player.
keywords: [album artwork, cover, immersive, animated background, album colors, background]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [use-your-library, storage-and-cache, artwork-problems]
---

Luma Music doesn't just show album covers small. It extends them into the background of the player and album screens, and it takes colors from the cover to match the mood of the song.

## Immersive album artwork

Immersive artwork extends the album cover naturally to the edges of the screen.

- Turn **Immersive Album Artwork** on or off in **Settings → Music → Albums**.
- When on, covers that qualify continue into the background of the player and album screens.
- When off, every album uses a cover card instead.

The extension doesn't apply to every cover. The server must provide a cover at sufficient resolution, and the cover's edges must extend naturally. Covers that are flat color, or that have text running to the edge, aren't extended.

## Colors from the cover

- Opening an album calculates representative colors from the cover and uses them for the background and accents.
- Results are stored on the device, so they aren't recalculated next time.
- **Match Album Background to Appearance** adjusts the background's brightness for light and dark mode.
- Without a cover or color information, the default background is used.

## Moving background

With **Animated Background** on in **Settings → Music → Now Playing**, the background moves slowly with the music while Now Playing is on screen.

- It runs only while the screen is visible, so it affects battery use.
- On devices with Reduce Motion on, movement may be reduced.
- Turn it off if you want to save battery.

## If covers don't appear

- A server without covers shows a placeholder.
- Start a full cover download in **Settings → Storage → Album Covers**.
- The full sequence of checks is in [If album artwork doesn't appear](artwork-problems.md).

## Storage

Covers and color information take space too. Downloading every cover up front uses more storage but makes screens faster. Check usage in **Settings → Storage**.

## Learn more

- [If album artwork doesn't appear](artwork-problems.md)
- [Manage storage and cache](storage-and-cache.md)
- [Use Now Playing and the queue](now-playing-and-queue.md)
