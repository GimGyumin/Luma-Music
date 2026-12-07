---
id: MAN-05
title: 5. Playback settings
category: manual
type: reference
order: 05
summary: Audio quality, lossless, Dolby Atmos, song transitions, and volume leveling in one place.
keywords: [user guide, audio quality, lossless, Atmos, crossfade, gapless, volume leveling]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [audio-quality, lossless-audio, crossfade]
---

Playback settings sit under **Settings → Music → Audio**. Match quality, transitions, and volume to your tracks and network.

## Audio quality

Choose one of five tiers under **Audio Quality**.

| Tier | Meaning |
| :--- | :--- |
| Automatic | Follows the server default and adapts to the network |
| Lossless | Plays the original file without conversion |
| High Quality | AAC 256 kbps |
| High Efficiency | AAC 128 kbps |
| Data Saver | Opus 128 kbps |

Wi-Fi, cellular, and downloads are set separately. Turning off the Lossless Audio switch replaces Automatic and Lossless with High Quality.

## Lossless and Hi-Res

Lossless means receiving the server's original file. At 24-bit and 48 kHz or more it's shown as Hi-Res. Lossless tracks that aren't 44.1 kHz play through the system player to keep their sample rate, and that path doesn't join tracks without a gap.

Bluetooth and AirPlay can reduce quality on output. Receiving a lossless file isn't the same as an identical final output.

## Dolby Atmos

If the server has a spatial version, the app finds it automatically. A song's menu lets you choose a specific version. You can stop fetching it on cellular and prefer the spatial file when downloading.

## Song transitions

The **Song Transitions** screen holds gapless, crossfade, and Music Haptics.

- **Gapless** — joins consecutive album tracks; on by default.
- **Crossfade** — fades the current song out and the next in, 0 to 12 seconds; songs don't overlap.
- **Disable for gapless albums** — skips fades between connected album tracks.
- **Music Haptics** — vibrates with the music on supported devices.

Crossfade doesn't apply over Bluetooth or AirPlay.

## Volume leveling

**Volume Leveling** uses ReplayGain tags to even out loudness.

- **Track** — per song.
- **Album** — per album.
- **Pre-amp** and **Prevent clipping** adjust overall level and distortion.

Songs without tags aren't adjusted. On the system player path the app can only reduce level, not raise it.

## Listening history

Turning off **Use Listening History** in **Settings → Music → History** stops the app recording playback. Recently Played, Replay, and recommendations can then be empty.

## Learn more

- [Change audio quality](../audio-quality.md)
- [About lossless audio](../lossless-audio.md)
- [Use crossfade](../crossfade.md)
