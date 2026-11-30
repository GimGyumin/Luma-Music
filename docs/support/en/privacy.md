# Privacy and data

What Luma Music keeps on your device, and what leaves it when you use optional features.

## At a glance

| Data | Where | When it leaves |
| :--- | :--- | :--- |
| Server address, account, password | device Keychain | never |
| Downloaded music | device storage | never |
| Listening history | device | exchanged with your server if Replay sync is on |
| Diagnostics | device by default, Firebase if enabled | when Share Diagnostics is on |
| Lyrics lookup | external | when LRCLIB is the chosen source |
| Lyrics for translation | external | when the OpenAI engine is chosen |
| Spotlight index | on-device system search | stays on the device |

## Defaults

- **No advertising SDK**: Luma does not include one.
- **Diagnostics off**: Firebase Crashlytics and Performance diagnostics are off by default.
- **Credentials**: stored in the Keychain and shown only where needed.
- **HTTP warning**: unencrypted connections need your confirmation.

## Diagnostics

Turning on Share Diagnostics in Settings → Advanced sends limited crash and performance information to Firebase.

- Custom reports exclude song titles, lyrics, account details, server addresses, and credentials.
- Disabling sharing stops new custom traces immediately.
- Firebase collection settings may need an app restart to take full effect.
- On Mac, diagnostics stay on the device; Firebase upload is iOS-only.

## What optional features send

### Lyrics

- **LRCLIB**: sends the song title and artist. Choose Server only to stop it.
- **OpenAI translation**: sends lyric text; the provider may retain it for up to 30 days. The API key is stored in the Keychain.
- **Apple Translation**: processes supported translations on device.

### Metadata and artwork

- Album and artist descriptions and artwork may use MusicBrainz, Wikidata, Wikipedia, or Cover Art Archive.
- Turning off Apple Music artwork lookup stops new requests.

### Siri and Spotlight

- Spotlight receives only song, artist, album, and playlist titles.
- Spoken search terms may go to Apple services, but server passwords and tokens are never included.

## Erase data

| What | Where |
| :--- | :--- |
| Playback cache, artwork, descriptions, translations | Settings → Advanced → Clear Cache |
| Downloads | Settings → Downloads, or Settings → Downloads → Storage → Downloaded Music |
| Translation cache | Settings → Display & Lyrics → Lyrics & Translation |
| Servers and passwords | Settings → Advanced → Reset Sign-In Data |
| Cache and streaming, cache, lyrics settings | Settings → Downloads → Storage → Reset all cache and settings |
| Spotlight index | Settings → Music → System Search, turn it off |

> **Important**: Reset Sign-In Data deletes saved servers and passwords. Downloads and listening history remain unless you remove them.

## Before reporting a problem

Remove or cover:

- the server address and username
- passwords, tokens, and API keys
- anything showing another person's private information

## See also

- [About privacy](../../guides/en/privacy.md) — the short in-app guide
- [Server connection and compatibility](servers.md) — HTTPS and credentials
- [Lyrics, translation, and pronunciation](lyrics.md) — what each engine sends
- [Troubleshooting](troubleshooting.md) — checks before reporting

---

Need more help? [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) · [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose)
