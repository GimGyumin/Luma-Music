---
id: SU-3002
title: About library indexing
category: library
type: concept
order: 2
summary: Why the app organizes library information after you connect, how to follow progress, and how to sync again.
keywords: [indexing, updating library, sync, preparation, Live Activity, quick scan, sync library data]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [use-your-library, background-tasks-and-battery, library-missing-or-stuck]
---

To show your server's library quickly, Luma Music organizes library information on the device when you first connect and when the server's library changes. The app calls this indexing.

## Why indexing happens

No matter how large your library is, asking the server for everything each time a screen draws makes lists slow to appear. Luma Music keeps the following information on the device:

- Basic artist, album, and song information
- Album covers and the colors taken from them
- The lists that search, Siri, and widgets use

When it's done, the library, search, Siri, and widgets open without waiting for the server to respond.

## The steps

On a first connection, or when the library syncs again, the **Updating your library** screen shows three steps.

1. **Library indexing** — receives the lists from the server and organizes them on the device.
2. **Album covers and background colors** — prepares covers and calculates the colors used in the player.
3. **Syncing your library** — applies the latest changes.

Each step is marked complete as it finishes.

## Follow progress

- While it runs, the **Updating your library** screen shows the current step and cover progress.
- Closing that screen with **Download Later** doesn't stop preparation.
- To see it again, tap the profile button at the top of Home. The account screen shows library preparation at the top.
- On iPhone, a Live Activity on the Lock Screen and in the Dynamic Island also shows progress.

## How long it takes

Time depends on the size of your library, how fast the server responds, the network, and the device. Libraries with many songs and large covers take longer. The app doesn't promise a finish time; it reports progress and the current step.

## What you can do while it runs

You can browse and play from lists already received before indexing finishes. These become complete only after preparation ends:

- Full search results
- Library search from Siri and Shortcuts
- Recent items in widgets

## Sync again

If you added music to the server and the app doesn't show it:

1. Open **Account** from the profile button.
2. Tap **Sync Library Data**.
3. To rebuild everything, use **Quick Scan**.

| Item | What it does |
| :--- | :--- |
| Sync Library Data | Fetches the server's current lists and updates the device. |
| Quick Scan | Checks quickly for changes. |

If you rescanned the library on the server itself, the app picks up the change on the next launch or sync.

## If indexing doesn't finish

The app asks iOS to continue preparation in the background when you close it, but iOS doesn't always grant background time. Reopening the app continues the remaining work. If progress hasn't moved for a long time, see [If music is missing or your library won't finish updating](library-missing-or-stuck.md).

## Learn more

- [Understand background tasks and battery use](background-tasks-and-battery.md)
- [Manage storage and cache](storage-and-cache.md)
- [If music is missing or your library won't finish updating](library-missing-or-stuck.md)
