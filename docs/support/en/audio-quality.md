---
id: SU-5002
title: Change audio quality
category: audio
type: task
order: 2
summary: Set streaming quality per network and download quality, choose a server playback method, and learn what each tier means.
keywords: [audio quality, streaming, download quality, AAC, Opus, transcoding, data saver]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [lossless-audio, dolby-atmos, downloads]
---

Audio quality is set separately for streaming and downloads. Choosing to match your network and data plan lets you balance quality against data use.

## Open the quality settings

1. Tap the profile button at the top of Home.
2. Go to **Settings → Music → Audio → Audio Quality**.

## Quality tiers

| Tier | Meaning | When to use |
| :--- | :--- | :--- |
| Automatic | Follows the server's default and adapts to measured network speed. | Most of the time |
| Lossless | Receives the original file without conversion. | Wi-Fi, downloads |
| High Quality | Converts to AAC 256 kbps. | Everyday wireless playback |
| High Efficiency | Converts to AAC 128 kbps. | Saving data |
| Data Saver | Converts to Opus 128 kbps. | Slow links, saving data |

The tier names and descriptions follow the app's language.

## Set Wi-Fi and cellular separately

- **Wi-Fi Streaming** — quality while playing on Wi-Fi. Usually Lossless or Automatic.
- **Cellular Streaming** — quality while playing on cellular. Choose High Quality or High Efficiency to limit data.
- **Downloads** — the quality of downloaded files. Downloads aren't converted again during playback, so pick the quality you want to keep.

## How Automatic behaves

Automatic follows the server's default, and if playback stalls on buffering it lowers the quality ceiling for the rest of the session and resumes. When the network recovers, the ceiling lifts after a short while. The adjustment resets when you reopen the app.

## The Lossless Audio switch

Turning **Lossless Audio** off replaces Automatic and Lossless choices with High Quality. Turning it back on restores the values you chose. See [About lossless audio](lossless-audio.md).

## Server playback method

If you also use a Jellyfin server, you can choose a **Server Playback Method**.

| Method | Meaning |
| :--- | :--- |
| Automatic | The app picks per track and network. |
| Direct Play | The server delivers the original without conversion. |
| Universal Transcoding | Converts to the selected quality. |
| HLS | Uses a stream suited to seeking. |
| Original File | Uses the Jellyfin original as is. |
| OpenSubsonic | Uses the server's OpenSubsonic stream. |

A manual method can fail if the server doesn't support it; switch back to Automatic if it does.

## When changes take effect

- They apply to new streams and new downloads.
- Downloads and the cache you already have keep their existing quality.
- Changing during playback usually applies from the next song.

## Read the quality display

Song info in Now Playing shows the actual playback state. Values come from what the server reports and how the track is delivered, and can differ from what you requested. If the server transcodes, for example, a lossless request arrives as a lossy format.

## Learn more

- [About lossless audio](lossless-audio.md)
- [Download music for offline listening](downloads.md)
- [About volume leveling](volume-leveling.md)
