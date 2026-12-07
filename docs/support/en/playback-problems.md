---
id: TS-1005
title: If music won't play or playback keeps stopping
category: troubleshooting
type: troubleshooting
order: 5
summary: Narrow down playback that won't start, stops midway, or keeps buffering, using song info.
keywords: [playback, won't play, stops, buffering, transcoding, format, gaps, lossless]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [audio-quality, gapless, airplay-problems]
---

Use these checks when playback won't start, stops midway, or keeps buffering. Song info gives the best clue.

## Before you begin

- Confirm the app can reach the server.
- Check whether the problem song is downloaded or streaming.
- Check whether the same song plays in the server's web interface.

## Try these steps first

1. **Check song info** — open song info in Now Playing and look at the source, delivery method, and actual codec.
2. **Play another song** — see whether one song or many are affected.
3. **Change the network** — try Wi-Fi and cellular.
4. **Lower the quality** — set High Quality in Settings → Music → Audio → Audio Quality.
5. **Reopen the app** — quit it completely and launch it again.

## Checks by symptom

### Nothing happens when you tap play

- The app may not be connected. Check whether library lists appear.
- A download may be incomplete or damaged. Remove it and download again.
- Check that another app isn't holding the device's audio.

### Playback starts and stops immediately

- The server may not support transcoding that format. Change quality and try again.
- For a Dolby Atmos track, set the server playback method back to **Automatic**.
- Check the server log for the error on that request.

### Playback keeps stopping

- Lossless and high-resolution files need more bandwidth. Lower the quality or switch to downloads.
- Weak Wi-Fi or congested cellular causes buffering.
- With very low battery, iOS can limit background work.

### There's a gap between songs

- Atmos, multichannel, and lossless tracks that aren't 44.1 kHz play through the system player, so tracks don't join.
- With shuffle on, consecutive tracks can't be identified.
- See [About gapless playback](gapless.md).

### Only one song won't play

- The file on the server may be damaged or in an unsupported format.
- Ask the server to convert that file to another format.
- Play the same song in another client to see whether the server file is the problem.

## If it still doesn't work

- Note the values in song info: source, delivery method, actual codec, and bitrate.
- Include them in a [problem report](report-a-problem.md).
- The server type and version, the file format, and the length of the affected song help identify the cause.

## Learn more

- [Change audio quality](audio-quality.md)
- [About gapless playback](gapless.md)
- [If you can't use AirPlay](airplay-problems.md)
