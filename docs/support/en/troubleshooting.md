# Troubleshooting

Checks in order, by symptom. Most problems start with the server connection, the network, the cache, or a setting.

## First

1. Confirm the server is running and reachable on the internet or your Wi‑Fi.
2. Confirm the device has a network connection.
3. Confirm the device and server clocks are not far apart.
4. Note whether the server address or account changed recently.

## Cannot connect to the server

- Do not add `/rest` to the address; `https://` is optional.
- Check whether a VPN or firewall blocks Luma.
- A self-signed certificate must be trusted by iOS.
- Fix the address in Settings → Account → Server and sign in again.
- If it still fails, use Settings → Advanced → Reset Sign-In Data.

## Playback stalls or does not start

- Lossless or Hi‑Res can take a moment to start. Wait briefly.
- If cellular playback stalls, lower Cellular Streaming quality.
- Silence between consecutive album tracks: check that Gapless Playback is on.
- Sudden volume drop on Bluetooth or AirPlay: Crossfade is skipped there by design.
- A Dolby Atmos song that plays the original: check the server for a matching spatial version.

## Lyrics do not appear

1. Check that the server has lyrics.
2. Check the source is not Server only.
3. If words do not highlight, the lyrics may be line-synced.
4. Check the translation engine and language.
5. Clear the translation cache and reopen.

## A download stalls

- Check free storage.
- Connect to Wi‑Fi if cellular downloads are off.
- Reopening the app resumes interrupted downloads.
- If it repeats, remove that album in Settings → Downloads → Storage and download it again.

## Storage is low

1. Open Settings → Downloads → Storage and find the largest category.
2. Lower the automatic storage limit.
3. Remove downloads you no longer need.
4. Run Settings → Advanced → Clear Cache.

## Display problems

- **Covers load slowly**: check the network and server, then clear the artwork cache in Settings → Advanced → Clear Cache.
- **No immersive artwork**: check the cover's resolution and edges. Force Immersive View changes the frame, not the cover.
- **Text is cut off**: check the system text size and the lyrics text size.
- **Motion is uncomfortable**: turn on Reduce Motion in iOS Accessibility.

## Logs and diagnostics

- Settings → Advanced shows the diagnostics sharing state and the last test trace.
- The diagnostics check records a fixed-name test trace and verifies local collection. It does not prove a Firebase upload succeeded.
- When reporting, include reproduction steps, the Luma build, device and OS, and server type.

> **Important**: Before posting logs or screenshots, remove server addresses, usernames, passwords, and tokens. Diagnostics are never attached automatically.

## If the problem remains

- Ask in [Discussions](https://github.com/GimGyumin/Luma-Music/discussions).
- [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose) with reproduction details.
- If a reset is needed, use Settings → Advanced → Reset Sign-In Data. It deletes saved servers and passwords.

## See also

- [Server connection and compatibility](servers.md) — connection problems
- [Playback and song transitions](playback.md) — gapless and Crossfade conditions
- [Downloads and cache](downloads.md) — storage management
- [Privacy and data](privacy.md) — what to remove before reporting

---

Need more help? [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) · [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose)
