---
id: SU-5001
title: About lossless audio
category: audio
type: concept
order: 1
summary: What playing the server's original file means, how Hi-Res is identified, and how the output path limits quality.
keywords: [lossless, FLAC, ALAC, Hi-Res, high resolution, sample rate, bit depth, DAC]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [audio-quality, dolby-atmos, volume-leveling]
---

Lossless audio is a file that hasn't thrown information away to compress it. In Luma Music, lossless playback means receiving and playing your server's original file without conversion.

## What lossless means here

- **The file isn't converted.** In lossless quality Luma Music doesn't ask the server to transcode; it receives the original file.
- **It differs from lossy compression.** MP3, AAC, and Opus discard parts you're unlikely to hear to make files smaller. FLAC and ALAC restore the original PCM data exactly.
- **Files are large.** A lossless file is much bigger than a lossy version of the same song, so streaming data and download size grow.

## What counts as lossless

Luma Music judges playback quality from the format, bit depth, and sample rate the server reports.

| Classification | Basis |
| :--- | :--- |
| Lossless | Lossless formats such as FLAC, ALAC, WAV, and AIFF |
| Hi-Res Lossless | Lossless at 24-bit or more and 48 kHz or more |
| Lossy | AAC, MP3, Opus, Vorbis, and similar |

The quality shown for a song reflects the format actually delivered. If the server transcodes, a lossless original won't be labelled lossless.

## Playback paths and quality

Luma Music uses two playback paths, depending on the track.

- **Streaming engine** — plays most tracks. Its output is fixed to stereo 44.1 kHz.
- **System player** — plays Dolby Atmos, surround, tracks with more than two channels, and lossless tracks that aren't 44.1 kHz. This keeps the original sample rate.

So a 48 kHz or 96 kHz lossless file plays through the system player, and that path doesn't join consecutive tracks without a gap.

## Why the final output isn't necessarily lossless

Even when the original file arrives without conversion, the sound passes through several stages before it leaves the device.

- **Bluetooth** — the wireless codec is lossy, so lossless quality doesn't survive. Resolution drops depending on the codec and device.
- **AirPlay** — audio is sent in a format the output device and network support.
- **Built-in speakers and wired connections** — the device's audio processing and volume control apply.
- **External DAC** — a USB DAC can take the digital signal without the device's own conversion. Supported resolution depends on the DAC.
- **Volume leveling** — when on, playback gain is adjusted.

For that reason, Luma Music separates the fact that it receives the original file from any claim that the final output is bit-for-bit identical. The latter depends on the whole output path.

## Turn lossless on

1. Tap the profile button at the top of Home.
2. Go to **Settings → Music → Audio → Audio Quality**.
3. Turn on **Lossless Audio**.
4. Choose a quality for **Wi-Fi Streaming** and **Cellular Streaming**.

Turning Lossless Audio off replaces Automatic and Lossless choices with High Quality (AAC 256 kbps). Turning it back on restores your saved choices. Downloaded and cached music keeps its existing quality; changes apply to new streams and new downloads.

## Data and storage

Lossless files are large, so consider:

- Use High Quality on cellular, and keep lossless for Wi-Fi or downloads.
- A lossless download quality makes an album take much more space than a lossy one.
- Check usage in **Settings → Storage**.

## Learn more

- [Change audio quality](audio-quality.md)
- [About Dolby Atmos playback](dolby-atmos.md)
- [About volume leveling](volume-leveling.md)
