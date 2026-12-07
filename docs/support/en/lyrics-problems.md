---
id: TS-1007
title: If lyrics don't appear or don't match the song
category: troubleshooting
type: troubleshooting
order: 7
summary: What to check when lyrics are missing, out of sync, or a translation doesn't appear.
keywords: [lyrics, no lyrics, sync, timing, translation, LRCLIB, server lyrics]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [lyrics, lyrics-translation, privacy]
---

Lyrics come from your server and an external provider. When something is wrong, check the lyrics source first.

## Before you begin

- Check whether the server has lyrics for the song. Without the server extension, there may be none.
- Check the lyrics source setting. With **Server only**, the app doesn't look externally.
- Confirm the device has a network connection.

## Try these steps first

1. **Change the source** — set Settings → Display & Lyrics → Lyrics & Translation → Lyrics Source to **Server first, then external**.
2. **Try another song** — see whether only one song is affected.
3. **Reopen the app** — reload cached lyrics.
4. **Check translation** — if only the translation is missing, confirm translation is on and the engine is correct.

## Checks by symptom

### The lyrics button is missing

- Neither the server nor the external provider found lyrics.
- If the title or artist is stored differently on the server, the external lookup fails.

### Lyrics appear but are out of sync

- The timing in the lyrics file may not match the song's actual length.
- Lyrics for another version (live, remastered) may have matched.
- Set the source to prefer server lyrics and check again.

### No translation appears

- Check that translation is on.
- The language pair may not be supported by Apple Translation; download the language in iOS settings.
- With OpenAI, check the API key and remaining quota.

### No pronunciation appears

- Pronunciation depends only on data the server provides. Without it, nothing is shown.
- Choosing Pronunciation in the lyrics text size setting enlarges it when it's available.

## If it still doesn't work

- In a [problem report](report-a-problem.md), include the song title, artist, lyrics source setting, and server type.
- Cleaning up titles and artists on the server often improves external lyric matching.

## Learn more

- [View lyrics](lyrics.md)
- [See lyric translations and pronunciation](lyrics-translation.md)
- [Privacy and Luma Music](privacy.md)
