---
id: SU-6001
title: View lyrics
category: lyrics-artwork
type: task
order: 1
summary: Open lyrics in the player, choose where they come from, set the text size, and understand timed lyrics.
keywords: [lyrics, sync, LRC, TTML, karaoke, word timing, source, LRCLIB]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [lyrics-translation, lyrics-problems, privacy]
---

Luma Music shows the lyrics for the song that's playing in the player. When your server provides lyrics and timing, you also get lyrics that follow the song and word-by-word display.

## Open lyrics

1. Play a song.
2. Open Now Playing.
3. Tap the **lyrics** button.

Lyrics replace the queue in the same space. Tap the queue button to return.

## Where lyrics come from

Lyrics can come from two places:

- **Server lyrics** — provided through the OpenSubsonic lyrics extension. LRC or TTML formats can include timing.
- **External provider (LRCLIB)** — an external lyrics service used when the server has none. The app sends the title, artist, album, and duration to find a match.

Choose the method in **Settings → Display & Lyrics → Lyrics & Translation → Lyrics Source**.

| Option | Behaviour |
| :--- | :--- |
| Server only | Uses only lyrics from your server. |
| External (LRCLIB) | Always looks up the external provider. |
| Server first, then external | Uses server lyrics first, and looks externally when they're missing or unsynced. This is the default. |

## Timed lyrics

- When lyrics carry timing, the current line is highlighted as the song plays.
- If the server provides word-level timing, words are shown individually.
- Lyrics without timing display as a whole.
- During instrumental sections, a dot indicator can show progress.

Word timing and pronunciation depend entirely on the lyric data your server provides. The app doesn't invent timing.

## Text size

Choose the size of lyrics and pronunciation in **Settings → Display & Lyrics → Lyrics & Translation → Lyrics Text Size**. This helps on a large iPad screen or when you want lyrics bigger.

## When there are no lyrics

- If the server has none and the external provider finds no match, the lyrics button may be absent or the view may be empty.
- If the title or artist is stored differently on your server, the external lookup can fail.
- With the source set to **Server only**, the app doesn't look externally.

The full sequence of checks is in [If lyrics don't appear or don't match](lyrics-problems.md).

## Offline

- Lyrics you've already viewed are cached on the device and display offline.
- Songs that aren't cached may have no lyrics.
- The external provider needs a network.

## Learn more

- [See lyric translations and pronunciation](lyrics-translation.md)
- [If lyrics don't appear or don't match](lyrics-problems.md)
- [Privacy and Luma Music](privacy.md)
