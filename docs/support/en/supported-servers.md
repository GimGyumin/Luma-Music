---
id: SU-2001
title: About supported music servers
category: servers
type: concept
order: 1
summary: How Luma Music connects to OpenSubsonic and Subsonic servers, and what a Jellyfin library adds.
keywords: [servers, Navidrome, OpenSubsonic, Subsonic, Jellyfin, compatibility, API]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [add-a-server, quick-connect, cant-connect-to-server]
---

Luma Music doesn't provide music. It connects to a music server you already run and plays that library. The app speaks the OpenSubsonic and Subsonic APIs, and a Jellyfin server can add authentication and extra playback methods on top.

## The base: OpenSubsonic and Subsonic

Navidrome and most other self-hosted music servers offer the Subsonic API, and recent servers add OpenSubsonic extensions. Luma Music uses that API to:

- Read artists, albums, songs, and playlists from your library
- Sync favorites and playback activity
- Stream original files and ask the server to transcode
- Read lyrics the server provides

What the server supports changes what you see. If a server doesn't offer the lyrics extension, for example, the app uses an external lyrics provider or shows no lyrics.

## Jellyfin servers

Adding a Jellyfin account lets you use the same server the Jellyfin way.

- **Quick Connect** — connect by approving a code on a device that's already signed in, without typing a password.
- **Playback method** — choose Automatic, Direct Play, Universal Transcoding, HLS, Original File, or OpenSubsonic.
- **Playback details** — see how a track is being delivered and what codec actually arrives.

Jellyfin authentication is optional and sits on top of the OpenSubsonic connection. Without a Jellyfin account, you can still use the server through OpenSubsonic.

## What's worth preparing on the server

| Item | Why it matters |
| :--- | :--- |
| An HTTPS address with a valid certificate | Keeps your username and password encrypted in transit. |
| Library access for the account you use | Otherwise songs and playlists may not appear. |
| The server's transcoding settings | They affect quality, data use, and playback compatibility. |
| OpenSubsonic extensions | Improve lyrics, pronunciation, and some metadata. |

## Configurations that aren't supported

- Accounts on streaming services that provide the music themselves (Apple Music, Spotify, and so on)
- A plain file or web server that doesn't offer the Subsonic API
- A Luma-specific server — the app doesn't ship a server program

## Before you connect

With an address and account ready, follow [Add a server to Luma Music](add-a-server.md). To connect to Jellyfin without a password, see [Sign in with Quick Connect](quick-connect.md).

## Learn more

- [Add a server to Luma Music](add-a-server.md)
- [Manage multiple servers and accounts](change-server-settings.md)
- [If you can't connect to your server](cant-connect-to-server.md)
