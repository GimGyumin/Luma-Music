---
id: SU-4003
title: About gapless playback
category: playback
type: concept
order: 3
summary: How Luma Music plays consecutive album tracks without a break, and when it can't.
keywords: [gapless, gaps, album, song transitions, tracks, silence]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [crossfade, play-music, dolby-atmos]
---

Gapless playback removes the empty time a player inserts between two consecutive tracks on an album. Live albums and song cycles that run together play through without a break.

## Default setting

Gapless is on by default. To turn it off:

1. Tap the profile button at the top of Home.
2. Go to **Settings → Music → Audio**.
3. Tap **Song Transitions**.
4. Turn **Gapless** off.

The change applies from the next song.

## How it works

Before the current song ends, Luma Music prepares the next song, then starts it at the exact point the current one finishes. This removes the gap a player would otherwise leave while switching tracks.

Preparing the next song depends on a few conditions:

- The next track must be consecutive on the same album for the app to prepare a join.
- The next file must be available to fetch ahead of time.
- The current playback path must support joining tracks.

## When tracks don't join

You may hear a short gap in these situations. It's a limit of the playback path, not a fault.

- **Dolby Atmos or multichannel tracks** — spatial and surround audio plays through the system player, which doesn't continue a prepared queue.
- **Lossless tracks that aren't 44.1 kHz** — these play through the system player to keep their original sample rate.
- **Data-saving settings on cellular** — if you've chosen not to use data for prefetching, the next song isn't fetched ahead.
- **A device limited by heat or memory** — the app plays without preparing ahead.
- **No next song, or the end of the list** — there is nothing to join.
- **A section where crossfade applies** — crossfade takes priority over gapless.

## What gapless doesn't remove

Gapless removes only the empty time the player adds. Silence recorded in the music itself — a quiet tail at the end of a track, or an intentional pause in an album — still plays. Tracks that sound separated in that case are behaving correctly.

## Listen by album

Gapless works best with consecutive album tracks. With shuffle on, the order changes, so the app can't identify a consecutive pair and doesn't prepare a join. Turn shuffle off when you want to hear an album from start to finish.

## How it relates to crossfade

Luma Music doesn't use gapless and crossfade together. With crossfade on, tracks fade out and in rather than join, and gapless doesn't apply in that stretch. Crossfade settings include an option to skip fading between consecutive album tracks. See [Use crossfade](crossfade.md).

## Learn more

- [Use crossfade](crossfade.md)
- [About Dolby Atmos playback](dolby-atmos.md)
- [If music won't play or playback keeps stopping](playback-problems.md)
