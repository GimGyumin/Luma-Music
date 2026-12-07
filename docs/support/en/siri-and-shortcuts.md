---
id: SU-A001
title: Use Siri and Shortcuts
category: integrations
type: task
order: 1
summary: Run playback, search, queue, and favorites actions in Luma Music from Siri and Shortcuts, and what they need.
keywords: [Siri, Shortcuts, App Intents, voice, Spotlight, search]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [widgets, search, privacy]
---

Luma Music provides actions to Siri and Shortcuts. You can start playback, search your library, and work with the queue and favorites.

## What you need

- Siri turned on for a device with Luma Music installed
- The Shortcuts app (built into iOS)
- A server you've signed in to at least once, with the library prepared

## Use actions in Shortcuts

1. Open the Shortcuts app.
2. Create a new shortcut with **+**.
3. In **Add Action**, search for `Luma`.
4. Choose an action and run it.

Examples of available actions:

- Play audio, pause, next track
- Search your library
- Open an album, artist, playlist, or song
- Add to the queue
- Add to or remove from Favorites
- Show lyrics
- Change settings
- Check what's playing

Action names and parameters follow the app's language.

## Use Siri

You can ask Siri to play something in Luma Music, for example by including the app name in the request.

- If Siri doesn't find the app, say the app name with the request. The app is Luma, and Siri also recognizes the Korean name 루마.
- Siri can start playback without opening the screen, but it can fail if the library isn't prepared or the server isn't reachable.
- On a locked device, iOS settings may require Siri to unlock first.

## Find things in Spotlight

Songs, albums, and artists in your library are indexed for system search, so you can find them in Spotlight. Tapping a result opens it in Luma Music. The index updates as library preparation runs.

## What the features depend on

Siri and Shortcuts use library information while the app is connected to the server. Actions can fail or return nothing when:

- Library indexing hasn't finished
- The server isn't reachable
- You searched the whole library while only downloads are available

## If actions don't appear

- Open the app once, then check again.
- Confirm Siri is turned on in iOS settings.
- Reopen the Shortcuts app to refresh the action list.

## Learn more

- [Use Luma widgets](widgets.md)
- [Search for songs, albums, and artists](search.md)
- [Privacy and Luma Music](privacy.md)
