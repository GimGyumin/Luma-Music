# Using Siri and Shortcuts

Find and play Luma's music from Siri, Shortcuts, and Spotlight.

## Before you start

- You must be signed in to an OpenSubsonic server.
- The first library indexing must finish before songs, albums, artists, and playlists can be found.
- On iOS 27 or later, Settings → Music → System Search offers Show Library in Spotlight for system search.

## Use Siri

- Say "Play in Luma" to start or pause Luma playback.
- Open songs, albums, artists, and playlists by name.
- Spoken search terms may be sent to Apple services, but server passwords and tokens are never included.

## Add a Shortcut

- Open the Shortcuts app and create a shortcut.
- Search actions for Luma. You can open a song, album, artist, or playlist, play, or add to the queue.
- Suggested shortcuts appear in the Luma section of the Shortcuts app the first time you open Luma.

## Find music in Spotlight

- Turn on Show Library in Spotlight in Settings → Music → System Search.
- Tap Reindex Spotlight Library to submit the library again. Processing can take time.
- Only song, artist, album, and playlist titles are shared. Audio, lyrics, server credentials, and listening history are not.
- Turning it off removes Luma's search index.

> **Note**: Indexing may be deferred to protect playback and battery. Try again later.

## If something is not found

- Check that indexing has finished. Large libraries take longer on first setup.
- Check that the server is reachable. Some items are unavailable offline.
- If it still fails, run Reindex Spotlight Library.

## See also

- [Using Luma widgets](widgets.md) — Home Screen widgets
- [About privacy](privacy.md) — what Spotlight and Siri receive
- [Troubleshooting](../../support/en/troubleshooting.md) — when search results are empty
