# About Crossfade

Blend the end of one song into the start of the next.

## What Crossfade does

- **Fade out, then fade in**: the current song gets quieter, then the next gets louder.
- **No overlap**: Luma does not play two decoders at once. Playback moves through the songs in order and only shapes the volume.
- **Up to five seconds**: choose 0 seconds (off) to 5 seconds in 0.5-second steps.

## Set it up

- **Turn it on**: Settings → Audio → Song Transitions → Crossfade, then raise the duration above 0.5 s.
- **Turn it off**: lower the duration to 0 s.
- **Gapless albums exception**: with "Disable for gapless albums" on, consecutive tracks from one album do not fade.

## When Crossfade is skipped

- **Bluetooth**: fades are bypassed on Bluetooth headphones and speakers.
- **AirPlay**: fades are bypassed on wireless system routes.
- **Gapless playback**: the album exception above skips the fade for consecutive album tracks.
- **Seeking**: moving the playhead or picking another song cancels a fade in progress.

> **Note**: Crossfade and gapless playback share one playback engine but do different jobs. Use gapless for albums in their original order and Crossfade for a smoother playlist.

## See also

- [Playback and song transitions](../../support/en/playback.md) — using both features
- [About gapless playback](gapless.md) — continuing without silence
- [Troubleshooting](../../support/en/troubleshooting.md) — when volume suddenly drops
