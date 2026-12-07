---
id: SU-9003
title: Manage external services and metadata enrichment
category: privacy
type: concept
order: 3
summary: Turn album and artist enrichment, external release links, and translation engines on or off.
keywords: [external services, metadata, MusicBrainz, Wikipedia, Spotify, release links, enrichment]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [privacy, lyrics-translation, use-your-library]
---

Luma Music can fill in album and artist descriptions your server doesn't have, and can open an album in another app. Every one of these features is optional; turning it off stops the external request.

## Enrich album and artist info

For albums and artists without a description on your server, the app looks for one in MusicBrainz and Wikipedia.

1. Tap the profile button at the top of Home.
2. Go to **Settings → Music → Library**.
3. Turn **Enrich Album & Artist Info** on or off.

- When on, album and artist screens show descriptions from external sources.
- If your server already has a description, the server's value wins.
- When off, no external request is made and only server information is shown.

## External release links

These links open an album in another music app or a page with information about it.

1. Open **Settings → Account → External Apps**.
2. Choose a provider, or use **Add your own provider** to register a URL format.
3. Choose **Open in another app** from an album's menu.

Following a link takes you to that app or website. How it handles your information is covered by that service's policy.

## Lyric translation engine

- **Apple Translation** — translates on the device; lyrics don't leave it.
- **OpenAI Translation** — translates with your API key, and lyric text is sent to OpenAI.

The engine choice and what is sent are described in [See lyric translations and pronunciation](lyrics-translation.md).

## External lyrics provider

With the lyrics source set to **External (LRCLIB)** or **Server first, then external**, the app sends the title, artist, album, and duration to LRCLIB when the server has no lyrics. To use only server lyrics, set the source to **Server only**.

## What is sent

| Feature | Information sent |
| :--- | :--- |
| Enrichment | Album and artist names and identifiers |
| External release links | Album identifier |
| LRCLIB lyrics | Title, artist, album, duration |
| OpenAI translation | Lyric text |
| ListenBrainz | Title, artist, album, playback time |

## Turn everything off

To keep external communication to a minimum:

1. Turn off **Settings → Music → Library → Enrich Album & Artist Info**.
2. Set **Settings → Display & Lyrics → Lyrics & Translation → Lyrics Source** to **Server only**.
3. Turn off **Settings → Account → ListenBrainz → Submit listens**.
4. Set the translation engine to **Apple Translation**.

The app then communicates only with your server.

## Learn more

- [Privacy and Luma Music](privacy.md)
- [See lyric translations and pronunciation](lyrics-translation.md)
- [Connect ListenBrainz](listenbrainz.md)
