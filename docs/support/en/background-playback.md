---
id: SU-4006
title: Play music in the background
category: playback
type: task
order: 6
summary: What keeps music playing after you leave the app or lock the screen, and how to control it from the Lock Screen.
keywords: [background, lock screen, audio session, phone call, interruption]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [play-music, now-playing-and-queue, background-tasks-and-battery]
---

Luma Music keeps playing when you open another app or lock the screen. Playback continues as long as the app can reach your server and iOS keeps the audio session active.

## When you leave the app

- Going to the Home Screen or opening another app doesn't stop playback.
- Locking the screen doesn't stop playback; the Lock Screen shows the current song and controls.
- Force-quitting the app stops playback. iOS doesn't keep audio playing for an app that has been quit.

## Lock Screen and Control Center

The Lock Screen and Control Center show the current cover, title, artist, and playback controls.

- Play, pause, previous, and next work from there.
- You can move the playback position.
- You can change the output device.

## When a call or another app starts

A phone call or another app's audio interrupts the session.

- Playback often resumes by itself when the call ends.
- If it doesn't, tap play.
- Short sounds such as alarms or navigation prompts lower the music briefly and then release it.

## If tracks stop in the background

- On a weak network the next song may not be fetched in time, which can cause a break. If data saving is on for cellular, the app doesn't prefetch the next song.
- With very low battery or a hot device, iOS can limit background work.
- If the server stops responding, streaming stops. Downloaded music plays without a network.

## Reduce battery use

- Playing downloaded music offline uses less data and power than streaming.
- Choosing High Quality instead of lossless uses less data and power. See [Change audio quality](audio-quality.md).

## Learn more

- [Use Now Playing and the queue](now-playing-and-queue.md)
- [Understand background tasks and battery use](background-tasks-and-battery.md)
- [If music won't play or playback keeps stopping](playback-problems.md)
