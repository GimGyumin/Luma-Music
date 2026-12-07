---
id: SU-4004
title: Use crossfade
category: playback
type: task
order: 4
summary: Fade one song out and the next in, choose the length, and learn where fades don't apply.
keywords: [crossfade, fade, song transitions, Bluetooth, AirPlay, gapless albums]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [gapless, play-music, airplay]
---

Crossfade fades the current song out and the next one in. Luma Music's crossfade doesn't overlap the two songs; it fades the current track out, then fades the next track in.

## Turn crossfade on

1. Tap the profile button at the top of Home.
2. Go to **Settings → Music → Audio → Song Transitions**.
3. Turn on **Crossfade**.
4. Move the **Crossfade Duration** slider to set the fade time.

The length runs from 0 to 12 seconds, and 0 seconds means off. The default is off.

## When it applies

- It applies when a song changes and the next track is ready.
- For consecutive album tracks, **Disable for gapless albums** decides whether to fade. With it on, connected album tracks join without a fade.
- Skipping a song yourself changes tracks immediately, without a fade.

## Where it doesn't apply

Fades are bypassed on these paths:

- **Bluetooth output** — wireless codec latency makes sequential fades unreliable.
- **AirPlay output** — fades are bypassed for the same reason.
- **Dolby Atmos and multichannel** — fades don't apply while the system player handles the track.

In those cases the song changes normally.

## Using it with gapless

With crossfade on, transitions use fades so there's no empty time between songs. Gapless therefore doesn't run in the stretch where crossfade applies. If seamless albums matter to you, keep **Disable for gapless albums** on.

## Choosing a length

- 1–3 seconds: a gentle change that doesn't alter the mood much.
- 4–6 seconds: natural transitions when you listen through a playlist.
- 8 seconds or more: a clear transition; with many short songs, the start of each song can be cut into noticeably.

A fade longer than the song itself swallows much of the track, so check the length you choose.

## If you don't hear a crossfade

- Check whether the output is Bluetooth or AirPlay. Fades don't apply there.
- If both the end and the start of the songs are quiet, a fade is hard to notice.
- If the gapless option is on, album tracks may join without a fade.
- The setting applies from the next song; if you changed it during playback, check the next transition.

## Learn more

- [About gapless playback](gapless.md)
- [Stream audio with AirPlay](airplay.md)
- [About volume leveling](volume-leveling.md)
