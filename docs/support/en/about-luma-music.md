---
id: SU-1001
title: About Luma Music
category: getting-started
type: concept
order: 1
summary: What Luma Music does, what it doesn't do, and which music servers it works with.
keywords: [Luma Music, overview, music client, Navidrome, OpenSubsonic, Jellyfin, open source]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [system-requirements, supported-servers, set-up-luma-music]
---

Luma Music is an app for playing the music in your own music server on iPhone and iPad. It is not a music service like Apple Music or Spotify. It is a client that loads and plays the library you already have.

## What Luma Music does

Luma Music connects to a music server, loads your library, and lets you find, organize, and play it.

- Browse albums, artists, songs, playlists, and favorites from your server.
- Play the file your server sends, or ask the server to convert it when needed.
- Download songs and albums to the device and play them without a network.
- Show time-synced lyrics, with translations and pronunciation where the server provides them.
- Work with Siri, Shortcuts, widgets, and the music information on your Home Screen.

## What Luma Music doesn't do

- **It doesn't provide music.** There is no catalog in the app; the music stays on your server.
- **It doesn't upload music files.** Adding to and organizing your library happens on the server.
- **It doesn't create an account.** You sign in with an account that already exists on your server.
- **It doesn't connect to an Apple Music subscription.** Luma Music doesn't use Apple Music's catalog, library sync, or DRM files.

## What you need

To use Luma Music, you need three things:

1. An iPhone (iOS 18.6 or later) or iPad (iPadOS 18.6 or later)
2. A music server you can reach — an OpenSubsonic-compatible server such as Navidrome, or a supported Jellyfin library
3. The server address and an account on that server

Without a server, Luma Music has no music to play. Preparing a server is covered in [About supported music servers](supported-servers.md).

## How the app is organized

The app has four tabs.

| Tab | What it does |
| :--- | :--- |
| Search | Find songs, albums, and artists in your library. |
| Home | Shows what you played recently, recommendations, and a summary of your library. |
| Discover | Shows new music and genre-based collections. |
| Library | Opens Recently Added, Artists, Albums, Songs, Downloads, and Playlists. |

On iPhone the tabs appear in the tab bar at the bottom. On iPad they appear in the sidebar. To open settings, tap the profile button at the top of Home, then choose **Settings**.

## How it's distributed

Luma Music is an open-source project distributed as an IPA file through GitHub Releases. It is not available on the App Store or TestFlight yet. You install it with a sideloading tool such as SideStore or AltStore, and an app signed with a free Apple ID has to be re-signed periodically following the tool's instructions. See [Install and update Luma Music](install-and-update.md).

## Learn more

- [System requirements for Luma Music](system-requirements.md)
- [Set up Luma Music on iPhone or iPad](set-up-luma-music.md)
- [Privacy and Luma Music](privacy.md)
