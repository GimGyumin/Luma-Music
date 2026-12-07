---
id: SU-1004
title: Set up Luma Music on iPhone or iPad
category: getting-started
type: task
order: 4
summary: Choose a language, connect a server, set up the cache and covers, and play your first song.
keywords: [setup, first launch, onboarding, server, sign in, cache, album covers, get started]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [install-and-update, add-a-server, library-indexing]
---

The first time you open Luma Music, five short steps finish the setup. With a server address and account ready, you can play your first song within a few minutes.

## 1. Choose your language

On the first screen, choose the language the app should use and tap **Continue**. Korean and English are supported, and you can change the choice later in **Settings → About**.

## 2. Connect to your server

1. Enter the server address, for example `music.example.com`.
   - `https://` is added automatically. To use an unencrypted address, type `http://` yourself.
   - If your server appears in the list, you can select it instead.
2. Tap **Connect**.
3. Enter your username and password.
4. If the server is Jellyfin and supports Quick Connect, you can sign in with **Quick Connect** instead of a password.

If the connection fails, the screen shows an error. Check the address, the network, and the server, and see [If you can't connect to your server](cant-connect-to-server.md).

## 3. Set up the cache

The streaming cache keeps part of the songs you played recently on the device, so the same song starts faster next time.

- **Storage Limit** sets the maximum size of the cache. When it's reached, the oldest tracks are replaced first.
- **Cache format** chooses the quality kept in the cache. The default, **Automatic**, stores whatever format the server sends.
- **Use cellular data** lets the app cache when you're not on Wi-Fi. If you have a limited data plan, leave it off.

You can change these later in **Settings → Storage** and **Settings → Music**.

## 4. Prepare album covers

Downloading the covers for your library makes lists and the player appear faster.

- Tap **Download** to fetch covers for the whole library.
- Tap **Download Later** to skip. Covers load as you open screens, and you can start the full download later in **Settings → Storage → Album Covers**.

Downloading every cover uses more storage and data.

## 5. Read the introduction

The last screen briefly introduces the main features. Tap **Get Started** to begin preparing your library.

## Wait for the library to finish preparing

On first connection, the app organizes your library's information. The screen shows **Updating your library** and works through three steps in order:

1. Library indexing
2. Album covers and background colors
3. Syncing your library

If you tap **Download Later** to close this screen, preparation continues. To see it again, tap the profile button at the top of Home; the account screen shows the current progress. When it finishes, the library is available to search, Siri, and widgets.

## Play your first song

1. In the **Library** tab, open **Albums** or **Songs**.
2. Tap a song to start playing.
3. Tap the player bar at the bottom of the screen to open **Now Playing**.

## Open settings

Tap the profile button at the top of Home, then choose **Settings**. Server accounts, ListenBrainz, and external app connections are managed in the upper part of the same screen.

## Learn more

- [Add a server to Luma Music](add-a-server.md)
- [About library indexing](library-indexing.md)
- [Play music](play-music.md)
