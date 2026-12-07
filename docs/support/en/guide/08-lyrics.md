---
id: MAN-08
title: 8. Lyrics
category: manual
type: reference
order: 08
summary: Lyrics sources, time-synced display, translation engines, pronunciation, and text size.
keywords: [user guide, lyrics, sync, translation, pronunciation, LRCLIB, TTML]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [lyrics, lyrics-translation, privacy]
---

Open lyrics with the lyrics button in Now Playing. The better the lyric data your server has, the more accurate the display.

## Lyrics source

Set it in **Settings → Display & Lyrics → Lyrics & Translation → Lyrics Source**.

- **Server only** — uses only server lyrics.
- **External (LRCLIB)** — always looks up the external provider.
- **Server first, then external** — uses server lyrics, filling in externally when they're missing or weaker. The default.

External lookup uses the title, artist, album, and duration.

## Timed lyrics

With timing, the current line is highlighted. With word-level timing from the server, words are shown individually. Without timing, the full text appears together.

Word timing and pronunciation depend only on server data; the app doesn't invent them.

## Translation

Turn on translation under **Lyrics & Translation**.

- **Apple Translation** — translates on the device.
- **OpenAI Translation** — translates with your API key and sends lyrics to OpenAI. The app's notice states inputs may be retained for up to 30 days.

You can choose the language and strategy, and auto-translate runs when a song opens.

## Pronunciation

When the server provides pronunciation (for example, furigana), it appears with the original text. Without it, only the translation appears.

## Text size

**Lyrics Text Size** decides whether lyrics or pronunciation gets the larger text.

## Offline

Lyrics and translations you've viewed are cached on the device. Songs not in the cache may have no lyrics.

## Learn more

- [View lyrics](../lyrics.md)
- [See lyric translations and pronunciation](../lyrics-translation.md)
- [Privacy and Luma Music](../privacy.md)
