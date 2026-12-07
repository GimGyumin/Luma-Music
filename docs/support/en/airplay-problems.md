---
id: TS-1008
title: If you can't use AirPlay
category: troubleshooting
type: troubleshooting
order: 8
summary: What to check when AirPlay devices don't appear, there's no sound, or audio keeps dropping.
keywords: [AirPlay, no devices, no sound, drops, network, Bluetooth]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [airplay, cant-connect-to-server, playback-problems]
---

AirPlay is an iOS feature, and discovery and streaming depend heavily on the network. Use these checks when a device isn't listed or no sound comes out.

## Before you begin

- Confirm the iPhone and the output device are on the same Wi-Fi network.
- Check the output device's power and volume.
- Confirm playback is actually running; a paused song produces no sound.

## Try these steps first

1. **Reopen the AirPlay list** — tap the AirPlay button in Now Playing again.
2. **Restart devices** — restart the output device and the iPhone.
3. **Try another device** — see whether another AirPlay device works.
4. **Turn off Bluetooth** — a Bluetooth connection can send the audio somewhere else.

## Checks by symptom

### The AirPlay list is empty

- Check that both are on the same network. A guest Wi-Fi and the internal network don't see each other.
- If the router has client isolation on, devices can't communicate.
- Check that local network access is allowed in iOS settings.

### Connected but there's no sound

- Check the output device's volume and mute state.
- Check that the device's input source is correct.
- Pause and resume in the app.

### Audio drops or lags

- A weak or congested wireless signal causes dropouts.
- Move the output device and router closer.
- Check that another device isn't using most of the bandwidth.

### Playback stops when you switch to AirPlay

- The connection to the server may have dropped. Check the network.
- Try a downloaded song to see whether streaming is the problem.

## If it still doesn't work

- In a [problem report](report-a-problem.md), include the output device type, iOS version, network setup, and symptom.
- Problems with the AirPlay device itself are covered by its manufacturer's documentation.

## Learn more

- [Stream audio with AirPlay](airplay.md)
- [If music won't play or playback keeps stopping](playback-problems.md)
- [Play music in the background](background-playback.md)
