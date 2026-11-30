# About gapless playback

Remove the silence between consecutive album tracks so a continuous album plays without a break.

## What gapless playback does

- **No silence**: live albums and continuous mixes move from track to track without a gap.
- **Next track prepared early**: the player buffers the next track and continues into it.
- **The file still counts**: silence recorded in the track itself still plays.

## Set it up

- **Turn it on**: Settings → Audio → Song Transitions, then turn on Gapless Playback.
- **Not together with Crossfade**: with "Disable for gapless albums" on, Crossfade steps aside for consecutive album tracks.

## When gapless does not apply

- **Not an album pair**: the next track must be on the same album with the next track number.
- **Dolby Atmos**: spatial audio plays through the system player, which cannot continue the buffered queue.
- **Metered network**: on cellular, if prefetching is not allowed and the next track exists only on the server, a gap can appear.
- **Device limits**: when the device is under memory or thermal pressure, Luma skips buffering ahead.
- **End of the queue**: there is nothing to continue into.

> **Note**: If you hear a gap, first check that gapless playback is on and that the two tracks are consecutive tracks of the same album.

## See also

- [Playback and song transitions](../../support/en/playback.md) — how Gapless and Crossfade differ
- [About Crossfade](crossfade.md) — blending one song into the next
- [Troubleshooting](../../support/en/troubleshooting.md) — when playback stutters
