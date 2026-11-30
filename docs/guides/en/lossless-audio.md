# About lossless audio

Play the original file your server holds without converting it to a lossy format.

## What lossless playback means

- **The original file**: FLAC and ALAC files stream without conversion.
- **Your server decides**: if your server is set to transcode, Luma receives the transcoded file too.
- **Hi‑Res**: Luma keeps the file's bit depth and sample rate. The resolution you actually hear depends on the file, the network, and the output device.
- **Bluetooth**: the wireless codec may reduce the original resolution, so wireless can sound lower than wired or AirPlay.

## Set it up

- **Turn on lossless**: Settings → Audio → Audio Quality, then turn on Lossless Audio.
- **Wi‑Fi quality**: Automatic, Lossless, High Quality (AAC 256), High Efficiency (AAC 128), or Data Saver (Opus 128).
- **Cellular quality**: choose a lower quality for mobile data separately.
- **Downloads**: choose a separate format for downloads.
- **Server playback method**: for Jellyfin, choose Automatic, Direct Play, Universal Transcoding, HLS, Original File, or OpenSubsonic.

> **Note**: Quality changes apply to new streams and new downloads. Music you already downloaded or cached keeps its existing quality.

## Check what is playing

- The player shows the current codec and bitrate.
- Song Info shows the original file's format and resolution.
- Turning lossless off keeps your saved quality choices; turning it back on restores them.

## Why it might not be lossless

- The server transcodes because of its own settings or bandwidth limits.
- Cellular quality is set lower than lossless.
- A Dolby Atmos version or another playback method uses a separate stream.
- The output device or Bluetooth codec reduces the resolution.

## See also

- [Audio quality and Dolby Atmos](../../support/en/audio-quality.md) — quality tiers and spatial audio
- [About offline downloads](offline-downloads.md) — download quality
- [About streaming cache](streaming-cache.md) — how much space caching uses
