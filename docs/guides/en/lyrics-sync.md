# About lyrics sync

Show lyrics in time with playback, with word-level highlighting and optional translation.

## Supported lyrics

- **Plain LRC**: line-synced display.
- **Word-timed LRC and TTML**: each word highlights as it is sung.
- **OpenSubsonic lyrics v2**: translations and pronunciation supplied by the server are used as provided.
- **Apple Music–style TTML**: Luma reads the TTML document your server supplies.

## Choose a lyrics source

- **Server only**: use only lyrics from your server.
- **External (LRCLIB)**: always fetch from LRCLIB, preferring synced lyrics.
- **Server first, then external**: use LRCLIB when the server has no lyrics, or only unsynced ones.

> **Note**: External lyrics send the song title and artist to LRCLIB. Choose Server only to stop that request.

## How lyrics appear

- The current line is emphasized at the playback position.
- With word timing, words fill in as they pass.
- In fast passages the highlight animation shortens to keep the beat.
- Scrolling the screen yourself pauses auto-scroll for a moment.
- Seeking jumps to the line at the new position.

## Translation and pronunciation

- **Translate lyrics**: Settings → Display & Lyrics → Lyrics & Translation.
- **Translation Engine**: Apple Translation or OpenAI. OpenAI requires an API key and sends lyric text to OpenAI.
- **Apple Intelligence prompt**: with iOS 26 or later and Apple Intelligence, an on-device model can follow a style prompt.
- **Translation Language**: Korean, English, Japanese, Chinese, Spanish, or French.
- **Auto-Translate on Load**: translate as soon as lyrics open.
- **Pronunciation**: set Lyrics Text Size to Pronunciation to show English lyrics with Korean pronunciation.

## If lyrics do not appear

- Check that the server has lyrics and that Lyrics Source is not set to Server only.
- If words do not highlight, the lyrics may have line timing only.
- If translation does not appear, check that translation is on and confirm the target language and engine.
- Clear the translation cache in Settings → Display & Lyrics → Lyrics & Translation.

## See also

- [Lyrics, translation, and pronunciation](../../support/en/lyrics.md) — the full lyrics guide
- [About privacy](privacy.md) — what translation and lyric lookups send
- [Lyrics problems](../../support/en/lyrics-problems.md) — when lyrics arrive late
