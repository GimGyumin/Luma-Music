# About volume leveling

Even out loudness differences between songs using the ReplayGain tags your server provides.

## What volume leveling does

- **Narrows the gap between songs**: quiet tracks come up a little, loud ones come down a little.
- **Never changes the file**: volume is adjusted during playback only.
- **Needs tags**: the server's songs must carry ReplayGain tags. Untagged songs play unchanged.

## Set it up

- **Turn it on**: Settings → Audio → Volume Leveling.
- **Open the options**: the Volume Leveling Options row appears while leveling is on.
- **Mode**: Track matches each song; Album matches the album's average loudness.
- **Pre-amp**: adjust overall level from −15 dB to +15 dB in 0.5 dB steps.
- **Prevent Clipping**: keeps a boost from pushing the signal past the point where it distorts.

> **Note**: Album mode suits classical and live albums where the difference in level between tracks is intentional.

## Check it

- If a song jumps out much louder after you turn leveling on, lower the pre-amp slightly.
- Leave Prevent Clipping on unless you have a reason to turn it off; without it loud tracks can distort.

## See also

- [Playback and song transitions](../../support/en/playback.md) — Gapless and Crossfade
- [About lossless audio](lossless-audio.md) — quality settings
- [Audio quality and Dolby Atmos](../../support/en/audio-quality.md) — spatial playback
