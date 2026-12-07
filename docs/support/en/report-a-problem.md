---
id: TS-1012
title: Report a problem to Luma Music Support
category: troubleshooting
type: task
order: 12
summary: The details that help fix a bug or playback problem, and the information you should never include.
keywords: [report, bug, issue, feedback, diagnostics, GitHub]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [app-stability, playback-problems, privacy]
---

Telling us exactly what happened helps find the cause faster. Luma Music takes reports on GitHub Issues.

## Before you report

- Search these support articles for the symptom first.
- Check that you're on the latest build.
- Reproduce the problem and note whether it happens the same way each time.

## Open a report

In the app, tap **Settings → Help & Support → Send Feedback** to open the report form. You can also create a new issue at [Issues](https://github.com/GimGyumin/Luma-Music/issues/new/choose).

## What to include

| Item | Where to find it |
| :--- | :--- |
| App version and build | Settings → About |
| Device and iOS version | iOS Settings → General → About |
| Server type and version | Server info on the server screen |
| The screen where it happened | For example Now Playing, Library → Albums |
| What you did just before | Playback, a settings change, starting a download |
| Whether it repeats | Always / sometimes / once |
| For playback issues, the song info values | Source, delivery method, actual codec, bitrate |
| Error text | Exactly as shown on screen |

## What not to include

Don't post the following publicly. If you need to share them, redact them first.

- Server password, API token, ListenBrainz token, OpenAI API key
- Custom header values
- A server address or internal IP you don't want public
- Screenshots containing full lyrics or personal information

Diagnostics and your server address aren't attached automatically. Review anything you attach first.

## Reporting a playback problem

Include:

- The source shown in song info (server stream, cache, downloaded file)
- The delivery method (Direct Play, transcoding, HLS, and so on)
- The actual codec and bitrate
- Your network (Wi-Fi, cellular, VPN)
- The output device (built-in speaker, Bluetooth, AirPlay)

## After you report

- Replies can take time. Rather than filing the same issue twice, add details to the existing one.
- When a fix or a clear answer emerges, it goes into these articles.

## Learn more

- [If Luma Music quits unexpectedly or stops responding](app-stability.md)
- [If music won't play or playback keeps stopping](playback-problems.md)
- [Privacy and Luma Music](privacy.md)
