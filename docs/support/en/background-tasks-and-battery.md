---
id: SU-8001
title: Understand background tasks and battery use
category: performance
type: concept
order: 1
summary: What the app does in the background, why battery use and heat can rise after setup, and how to reduce them.
keywords: [battery, heat, background, indexing, performance, cache, data use]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [library-indexing, storage-and-cache, audio-quality]
---

Beyond playback, Luma Music does quiet work on the device: organizing the library, preparing covers, and maintaining the cache. That work uses battery and data, and it can be noticeable after you first connect.

## What happens in the background

- **Library indexing** — organizes the lists received from the server on the device.
- **Covers and colors** — downloads and stores album covers, and calculates the colors used in the player.
- **Cache maintenance** — trims the cache when it exceeds its limit.
- **Downloads** — continues transfers already in progress.
- **Monthly summary** — builds a listening recap from your history.

iOS doesn't always allow this work while the app is in the background. When it doesn't, the app continues next time you open it.

## What can change after setup

On first connection the app has to organize the whole library. During that time you may notice:

- Higher battery use than usual
- A device that feels warm
- More network data used
- Screens that feel briefly slow

This comes from a one-time preparation, and most of it falls away when preparation ends. If battery still drains quickly afterwards, or the device stays hot, don't treat it as normal; look for a cause.

## Reduce battery use

- Play downloaded music offline.
- Use High Quality or High Efficiency on cellular, and keep lossless for Wi-Fi.
- Turn off the moving background.
- Download album covers only as far as you need.
- Keep the cache limit reasonable.
- Disconnect external services you don't use.

## When the device gets warm

- Long playback of high-resolution lossless files takes more power to decode and transfer.
- Preparing covers and colors for a large library at once uses CPU and network heavily.
- Charging while streaming wirelessly adds heat.

iOS limits performance when the device is hot. Lower the playback quality, pause the cover download, and take the device off the charger to let it cool. If it's very hot, close the app and let the device cool down.

## Manage data use

- Lower cellular streaming quality in **Settings → Music → Audio**.
- Turn off automatic downloads over cellular in **Settings → Downloads**.
- Turn off the cellular cache in **Settings → Storage**.
- Turning off metadata enrichment stops album and artist descriptions from being fetched.

## If the app feels slow

- Check whether indexing is running; lists can be slow to appear while it does.
- If storage is nearly full, iOS can slow the app down.
- Restart the device and check again.
- If it stays slow, see [If music is missing or your library won't finish updating](library-missing-or-stuck.md) and [If Luma Music uses more storage than expected](storage-problems.md).

## Learn more

- [About library indexing](library-indexing.md)
- [Manage storage and cache](storage-and-cache.md)
- [Change audio quality](audio-quality.md)
