# Audio quality and Dolby Atmos

Set lossless streaming, quality tiers, spatial audio, and the server playback method.

## Quality tiers

Choose one of five tiers in Settings → Audio → Audio Quality.

| Tier | Meaning |
| :--- | :--- |
| Automatic | Follow your server's default. |
| Lossless | Receive the original file without conversion. |
| High Quality | Transcode to AAC 256 kbps. |
| High Efficiency | Transcode to AAC 128 kbps. |
| Data Saver | Transcode to Opus 128 kbps. |

- **Wi‑Fi Streaming** and **Cellular Streaming** are chosen separately.
- **Download Quality** applies only to downloads.
- Turning lossless off leaves the lower tiers; turning it back on restores your saved choices.

## Lossless and Hi‑Res

1. Turn on Lossless Audio.
2. Confirm the original file is FLAC or ALAC on your server.
3. Check the codec and bitrate on the player's quality display.

- Hi‑Res keeps the file's bit depth and sample rate.
- The resolution you hear depends on the network, output device, and Bluetooth codec.
- If your server transcodes, Luma receives the transcoded file too.

> **Note**: Changing quality does not re-download music you already have. It applies to new streams and new downloads.

## Dolby Atmos

1. Open Settings → Audio → Dolby Atmos and turn it on.
2. Allow Dolby Atmos over Cellular if you want it on mobile data.
3. Play a song; Luma looks for a matching spatial version.

- Song title, artwork, and album information stay the same as the original.
- Without a reliable match, Luma plays the original song.
- Changes apply from the next song.
- To choose a version yourself, open Dolby Atmos Version from the song menu and pick Automatic Matching, Use Original Song, or a listed version.
- Download a chosen version from the same screen to keep it offline.

> **Important**: Spatial playback depends on the source file and the connected audio device. Dolby Atmos plays through the system player, so gapless continuation does not apply.

## Server playback method (Jellyfin)

Settings → Audio → Audio Quality → Server Playback Method.

- **Automatic**: picks a method per track.
- **Direct Play**: Jellyfin sends the original without conversion.
- **Universal Transcoding**: uses the selected streaming quality.
- **HLS**: segmented stream that seeks well.
- **Original File**: streams the original Jellyfin file.
- **OpenSubsonic**: uses the server's OpenSubsonic stream endpoint.

> **Note**: Manual methods require server support. Downloaded and cached tracks always play locally.

## Battery and data

- Lossless and Hi‑Res files are larger and use more data and battery.
- On cellular, lower the cellular quality and rely on downloads.
- Battery use varies with screen brightness, device, network, format, and output device.

## See also

- [Playback and song transitions](playback.md) — gapless, Crossfade, volume leveling
- [Downloads and cache](downloads.md) — download quality and storage
- [About lossless audio](../../guides/en/lossless-audio.md) — the short in-app guide
- [Troubleshooting](troubleshooting.md) — quiet or interrupted audio

---

Need more help? [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) · [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose)
