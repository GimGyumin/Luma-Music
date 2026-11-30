# Playback and song transitions

How gapless playback, Crossfade, and volume leveling work together, and when each one applies.

## Transition settings

Settings → Audio → Song Transitions.

- **Gapless Playback**: removes silence between consecutive tracks.
- **Crossfade**: fades the current song out and the next one in.

They share one engine but do different jobs.

| | Gapless | Crossfade |
| :--- | :--- | :--- |
| Purpose | continuous album playback | smoother transitions |
| Action | buffers the next track ahead | shapes volume across the boundary |
| Scope | consecutive tracks of one album | any transition that meets the rules |
| Overlap | none | none (sequential fades) |

## Gapless

1. Turn on Gapless Playback.
2. Play an album from the beginning.
3. The silence between consecutive tracks disappears.

Gapless does not apply when:

- the next track is not the next track number of the same album
- the track plays through the system player, as with Dolby Atmos
- on cellular, prefetching the next track is not allowed
- the device is under memory or thermal pressure
- there is no next track

## Crossfade

1. Open Song Transitions → Crossfade.
2. Set a duration between 0.5 and 5 seconds. Zero turns it off.
3. Leave "Disable for gapless albums" on to skip fades between consecutive album tracks.

Crossfade is skipped when:

- the route is Bluetooth
- the route is wireless, such as AirPlay
- the gapless album exception applies
- you seek or pick another song

> **Note**: Luma does not decode two songs at once. Crossfade fades the end of one song out and the start of the next in, rather than overlapping them.

## Volume leveling (ReplayGain)

1. Turn on Volume Leveling in Settings → Audio.
2. Choose Track or Album mode in the options.
3. Adjust Pre-amp between −15 dB and +15 dB.
4. Leave Prevent Clipping on to stop boosts from distorting.

- Your server's songs must carry ReplayGain tags.
- Untagged songs play at their own level.
- The original file is never modified.

## Queue and Smart Shuffle

- Open the queue on the player to see what plays next.
- At the end of the queue, Smart Shuffle can continue with similar music. It needs listening history and available music.
- Shuffle and repeat are on the player's controls.

## See also

- [Audio quality and Dolby Atmos](audio-quality.md) — spatial playback conditions
- [Lyrics, translation, and pronunciation](lyrics.md) — lyrics follow the playhead
- [About gapless playback](../../guides/en/gapless.md) — the short in-app guide
- [About Crossfade](../../guides/en/crossfade.md) — the short in-app guide

---

Need more help? [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) · [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose)
