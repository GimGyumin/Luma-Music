---
id: SU-4002
title: Use Now Playing and the queue
category: playback
type: task
order: 2
summary: What the full player shows, and how to add, reorder, and remove songs in the queue.
keywords: [now playing, queue, play next, reorder, song info, playback details]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [play-music, gapless, lyrics]
---

**Now Playing** gathers the current cover, information, and playback controls in one place. The queue follows it and shows what plays next.

## Open Now Playing

- Tap the player bar at the bottom of the screen.
- Or swipe the player bar up for the full-screen player.

## What the screen shows

From the bottom up:

1. The current album cover and background color — the background uses colors taken from the cover.
2. Song title, artist, and album name.
3. Playback position and time remaining — tap or drag to seek.
4. Play, previous, and next.
5. Shuffle, repeat, lyrics, queue, and AirPlay buttons.
6. Volume, favorite, share, and song info.

Depending on the device and screen size, some buttons may sit inside a menu.

## See how a song is playing

Song info shows:

- Where it plays from: a server stream, the cache, or a downloaded file
- The delivery method: Direct Play, transcoding, HLS, and so on
- The file format and the codec actually received
- The bitrate limit and sample rate
- Whether volume leveling was applied

These values come from what the server reports and can differ from the stream that actually arrives. When you're troubleshooting, this is the first place to look.

## Open the queue

Tap the queue button in Now Playing.

- **Now Playing** — the current song
- **Next** — the songs that follow
- Scrolling down shows the rest of the list.

## Edit the queue

- Touch and hold a song and choose **Play Next** to move it directly after the current song.
- Tap **Edit** and drag the handles to reorder.
- Swipe a song to remove it.
- Use clear when you want to empty the list.

The queue order is stored on the device, so it continues after you close and reopen the app.

## Lyrics and queue

The lyrics button shows lyrics in place of the queue. Both share the same space; tap the queue button to return.

## If the wrong song plays next

- Check that repeat isn't set to repeat one song.
- Shuffle plays the list out of order when it's on.
- If consecutive album tracks don't run together, see [About gapless playback](gapless.md).

## Learn more

- [Play music](play-music.md)
- [View lyrics](lyrics.md)
- [Stream audio with AirPlay](airplay.md)
