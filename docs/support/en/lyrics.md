# Lyrics, translation, and pronunciation

Load lyrics from your server or an external source, follow them word by word, and read translation and pronunciation alongside.

## How lyrics appear

- **Line sync**: the current LRC line is emphasized.
- **Word-level highlight**: LRC or TTML with word timing fills in as the words are sung.
- **OpenSubsonic lyrics v2**: translations and pronunciation supplied by the server are used as provided.
- **Auto-scroll**: keeps the current line centered. Scrolling yourself pauses it.
- **Seeking**: jumps straight to the line at the new position.

## Choose a lyrics source

1. Open Settings → Display & Lyrics → Lyrics & Translation.
2. Choose a source.

| Setting | Behavior |
| :--- | :--- |
| Server only | uses only server lyrics |
| External (LRCLIB) | always fetches from LRCLIB, preferring synced lyrics |
| Server first, then external | uses LRCLIB when the server has none or only unsynced lyrics |

> **Note**: External lyrics send the song title and artist to LRCLIB. Choose Server only to stop that request.

## Translation

1. Turn on Translate Lyrics.
2. Choose a translation engine.

### Apple Translation

- Supported languages are translated on device.
- You can choose a strategy: Automatic, High quality preferred, Faster translation, or Standard.
- With iOS 26 or later and Apple Intelligence, you can save an Apple Intelligence prompt to set the style. A prompt uses the on-device model instead of the translation strategy.

### OpenAI

- Enter an API key; it is stored in the Keychain.
- Lyric text is sent to OpenAI, which may retain inputs for up to 30 days.

### Both

- Translation languages: Korean, English, Japanese, Chinese, Spanish, French.
- Auto-Translate on Load translates as soon as lyrics open.
- Translations are cached on the device and can be cleared in Lyrics & Translation.

## Pronunciation

Show English lyrics with Korean pronunciation.

1. Set Lyrics Text Size to Pronunciation.
2. Read pronunciation under the words in the player.

- Supported words come from the CMU pronouncing dictionary.
- Proper nouns and abbreviations missing from the dictionary may have no pronunciation.

## If lyrics do not appear

1. Check that the server has lyrics.
2. Check that the source is not fixed to Server only.
3. If words do not highlight, the lyrics may be line-synced only.
4. If translation does not appear, check that it is on and the engine and language are correct.
5. Clear the translation cache and reopen.

## See also

- [About lyrics sync](../../guides/en/lyrics-sync.md) — the short in-app guide
- [Playback and song transitions](playback.md) — the playhead and lyric position
- [Privacy and data](privacy.md) — what translation and lyric lookups send
- [Troubleshooting](troubleshooting.md) — when lyrics arrive late

---

Need more help? [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) · [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose)
