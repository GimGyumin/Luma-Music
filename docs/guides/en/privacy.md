# About privacy

What Luma Music keeps on your device, and what leaves it.

## Kept only on this device

- **Server credentials**: server address, username, and password live in this device's Keychain.
- **Downloads and cache**: saved music and streaming cache stay on the device.
- **Listening history**: the records behind Replay and Recently Played stay on the device.
- **Translation cache**: translated lyrics are cached on the device.

## Off by default

- **No advertising SDK**: Luma does not include one.
- **Diagnostics sharing**: Firebase Crashlytics and Performance diagnostics are off by default. Turn on Share Diagnostics in Settings → Advanced to send them.
- **Excluded from custom reports**: song titles, lyrics, account details, server addresses, and credentials.

> **Important**: Turning diagnostics sharing off stops new custom traces immediately. Firebase collection settings may need an app restart to take full effect.

## What optional features send

- **LRCLIB lyrics**: external lyrics send the song title and artist to LRCLIB. Set Lyrics Source to Server only to stop it.
- **Lyric translation**: the OpenAI engine sends lyric text to OpenAI, which may retain inputs for up to 30 days. Apple Translation processes supported translations on device.
- **Metadata lookups**: album and artist descriptions may use MusicBrainz, Wikidata, Wikipedia, or Cover Art Archive.
- **Spotlight**: with Show Library in Spotlight on, only song, artist, album, and playlist titles are shared with system search. Audio, lyrics, server credentials, and listening history are excluded.
- **Siri and Shortcuts**: spoken search terms may go to Apple services, but server passwords and tokens are never included.

## Connection security

- An `http://` address is unencrypted, so the server address, account, and music traffic can be visible on the network. When Luma warns you, continue only on a trusted network.
- Prefer HTTPS on your server.

## Erase data

- **Cache**: Settings → Advanced → Clear Cache removes playback cache, artwork, descriptions, and translations. Downloads and sign-in stay.
- **Downloads**: remove them by album or playlist, or clear all, in Settings → Downloads.
- **Translation cache**: clear it in Settings → Display & Lyrics → Lyrics & Translation.
- **Server details**: Settings → Advanced → Reset Sign-In Data removes saved servers and passwords.
- **All cache and settings**: reset from Settings → Downloads → Storage to restore streaming, playback, cache, and lyrics defaults. Downloads and sign-in are kept.

## See also

- [Connecting to your server](server-connection.md) — HTTPS and stored credentials
- [About lyrics sync](lyrics-sync.md) — lyric sources and translation engines
- [Report a problem](../../support/en/report-a-problem.md) — what to remove before reporting a problem
