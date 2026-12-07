---
id: TS-1010
title: If Luma Music quits unexpectedly or stops responding
category: troubleshooting
type: troubleshooting
order: 10
summary: What to check when the app closes by itself or the screen freezes, without losing your data.
keywords: [crash, freeze, not responding, bug, diagnostics, stability]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [storage-problems, report-a-problem, privacy]
---

When the app closes by itself or the screen freezes, the cause is hard to see. These steps check the likely causes without losing information.

## Before you begin

- Force-quit the app and open it again; a temporary problem often ends there.
- Check that the device's storage isn't nearly full.
- Check that you're on the latest build.

## Try these steps first

1. **Force-quit and reopen** — swipe the app away in the app switcher.
2. **Restart the device** — restart the iPhone or iPad.
3. **Free some storage** — clear the cache in Settings → Storage.
4. **Check for a new build** — look for a newer release on GitHub Releases.

## Checks by symptom

### It closes repeatedly on one screen

- Note what you did on that screen. A particular album, song, or setting change may be the cause.
- Check whether that item is damaged, for example an album with very large covers or an extremely long playlist.
- Keep using the app while avoiding the item, and keep your data backed up.

### It slows down or freezes with a large library

- While indexing runs, lists can be slow. Check the progress.
- If a full cover download is running, wait or stop it.

### It closes at very low battery

- iOS can limit background work. Charge the device and try again.

## Diagnostics

**Settings → Advanced → Diagnostics** shows the sharing state. Share Diagnostics is off by default; turning it on lets the developer receive crash information. Turning it on is your choice.

## If it still doesn't work

- In a [problem report](report-a-problem.md), include:
  - The app version and build (Settings → About)
  - The device and iOS version
  - The screen where it happened and what you did just before
  - Whether the problem repeats

Before suggesting a reinstall that erases data, note that the server's library stays on the server and returns when you sign in, while downloads on the device must be fetched again.

## Learn more

- [If Luma Music uses more storage than expected](storage-problems.md)
- [Privacy and Luma Music](privacy.md)
- [Report a problem to Luma Music Support](report-a-problem.md)
