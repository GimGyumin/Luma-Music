---
id: SU-5003
title: About Dolby Atmos playback
category: audio
type: concept
order: 3
summary: How Luma Music finds and plays a spatial version, the cellular and download options, and when it doesn't apply.
keywords: [Dolby Atmos, spatial audio, surround, version selection, download]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [lossless-audio, audio-quality, playback-problems]
---

When a Dolby Atmos version exists on your server, Luma Music can find and play it. Spatial audio places sound around the listener, and how much you notice depends on the device and the output.

## Turn it on

1. Tap the profile button at the top of Home.
2. Go to **Settings → Music → Audio → Dolby Atmos**.
3. Turn on **Dolby Atmos**.

The setting applies from the next song.

## How it plays

- If the server has a Dolby Atmos version of the same song, the app matches and plays it.
- The title, cover, and album information stay those of the original song.
- Without a reliable match, the original plays.
- Spatial audio plays through the system player, so consecutive tracks don't join without a gap.

## Choose a version yourself

Open the Dolby Atmos version item in a song's menu to choose:

- **Automatic match** — use the version the app picks.
- **Use original** — don't use the spatial version.
- A specific version in the list — use the one you choose.

The choice is stored per song, and you can download the chosen version for offline listening.

## Cellular and downloads

- **Allow on cellular** — when off, the app doesn't fetch spatial versions on cellular. Dolby files already on the device keep playing.
- **Download Dolby Atmos Version** — when downloading, saves the spatial file if a matching version exists. Otherwise your download quality applies.
- Downloads you already have don't change when you change the setting.

## Listening

Spatial audio works best with:

- Headphones or speakers that support surround, or a device that handles spatial audio
- A path that plays through the system player

On ordinary stereo Bluetooth headphones the sense of direction can be much reduced.

## If something seems wrong

- If a song sounds stereo, check whether the server has an Atmos version and whether automatic matching found it.
- If you hear a gap, it's because Atmos plays through the system player. See [About gapless playback](gapless.md).
- If a track won't play, set the server playback method back to Automatic and try again.

## Learn more

- [Change audio quality](audio-quality.md)
- [About gapless playback](gapless.md)
- [If music won't play or playback keeps stopping](playback-problems.md)
