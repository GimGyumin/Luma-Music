# Siri, Shortcuts, widgets, and Spotlight

Connect Luma Music to system features so music opens from the Home Screen, Lock Screen, your voice, and search.

## Widgets

### Available widgets

- **Now Playing**: current song and playback controls. Small, medium, large.
- **Recently Played**: music you played recently.
- **Recommendations**: personal mixes such as Get Up!, Heavy Rotation, and New Music.
- **Pinned**: the albums, playlists, songs, and artists pinned to Home.

### Add one

1. Touch and hold the Home Screen to enter edit mode.
2. Tap the add button in the top-left corner.
3. Choose Luma, then a widget and size.
4. Lock Screen widgets are added from the Lock Screen editor.

### Refresh

- Changing tracks refreshes Now Playing and Recently Played.
- Recomputed mixes refresh the Recommendations widget.
- Otherwise iOS redraws on its own schedule. Opening Luma from a widget brings it up to date.

## Siri and Shortcuts

### Before you start

- Sign in to an OpenSubsonic server.
- Let the first library indexing finish so songs, albums, artists, and playlists can be found.

### Siri

- Say "Play in Luma" to start or pause playback.
- Open songs, albums, artists, and playlists by name.

### Shortcuts

1. Create a shortcut in the Shortcuts app.
2. Search actions for Luma.
3. Combine open song, album, artist, or playlist, play, and add to queue actions.

> **Note**: Spoken search terms may be sent to Apple services, but server passwords and tokens are never included.

## Spotlight (system search)

1. Open Settings → Music → System Search.
2. Turn on Show Library in Spotlight.
3. Tap Reindex Spotlight Library to submit the library again.

- Only song, artist, album, and playlist titles are shared.
- Audio, lyrics, server credentials, and listening history are excluded.
- Turning it off removes Luma's search index.
- Indexing may be deferred to protect playback and battery.

> **Note**: System search integration is available on iOS 27 or later. On earlier versions, use Siri and Shortcuts to open music.

## If something is not found

1. Check that indexing has finished.
2. Check that the server is reachable.
3. Run Reindex Spotlight Library.
4. Restart the app and try again.

## See also

- [Using Luma widgets](../../guides/en/widgets.md) — the short in-app guide
- [Using Siri and Shortcuts](../../guides/en/siri-shortcuts.md) — the short in-app guide
- [Privacy and data](privacy.md) — what the search index shares
- [Troubleshooting](troubleshooting.md) — when search results are empty

---

Need more help? [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) · [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose)
