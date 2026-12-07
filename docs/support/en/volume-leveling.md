---
id: SU-5004
title: About volume leveling
category: audio
type: concept
order: 4
summary: Use ReplayGain tags to even out loudness between songs, and learn the limit on some playback paths.
keywords: [volume leveling, ReplayGain, pre-amp, clipping, volume]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [lossless-audio, audio-quality, play-music]
---

Volume leveling reduces the loudness differences between songs, so you don't have to adjust the volume between a quiet track and a loud one. Luma Music uses the ReplayGain tags your server provides.

## Turn it on

1. Tap the profile button at the top of Home.
2. Go to **Settings → Music → Audio**.
3. Turn on **Volume Leveling**.
4. Tap **Volume Leveling Options** to change the details.

## Options

| Setting | Meaning |
| :--- | :--- |
| Mode: Track | Levels each song separately. Best for shuffled playlists. |
| Mode: Album | Levels by album, keeping the loudness differences inside an album. |
| Pre-amp | Raises or lowers the overall level by a fixed amount. |
| Prevent clipping | Keeps a boost from distorting the sound. |

## When tags are missing

Volume leveling uses the ReplayGain tags the server sends. A song without tags plays at its original level. Song info shows whether leveling was applied.

## Limits by playback path

Luma Music uses two playback paths, depending on the track.

- On tracks that use the **system player** (Dolby Atmos, multichannel, and lossless that isn't 44.1 kHz), the app can't raise the level above the original; it can only reduce it.
- In that case song info reports that positive gain isn't available on this path.

The limit exists to keep the original signal intact.

## The original file doesn't change

Volume leveling is applied during playback. It doesn't modify the file on your server or a downloaded copy. Turning it off returns to the original level from the next song.

## If loudness still jumps

- With Album mode, per-song leveling doesn't apply inside an album.
- Songs without tags can differ in loudness from the ones around them.
- A Bluetooth speaker's own volume control can change what you hear.

## Learn more

- [Change audio quality](audio-quality.md)
- [About lossless audio](lossless-audio.md)
- [Play music](play-music.md)
