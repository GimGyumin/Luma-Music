---
id: TS-1004
title: If music is missing or your library won't finish updating
category: troubleshooting
type: troubleshooting
order: 4
summary: What to check when music on the server doesn't appear in the app or preparation seems stuck.
keywords: [library, missing music, indexing, updating, sync, quick scan]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [library-indexing, use-your-library, search]
---

Use these checks when music you can see on the server is missing in the app, or when library preparation doesn't seem to advance.

## Before you begin

- In the server's web interface, confirm the music appears for the same account. If it isn't on the server, it won't appear in the app.
- Confirm the app can reach the server. Without a connection, lists stop updating.
- Indexing may still be running. Check the step shown on screen.

## Try these steps first

1. **Sync Library Data** — tap the profile button → Account → **Sync Library Data**.
2. **Quick Scan** — on the same screen, tap **Quick Scan** to check for changes.
3. **Reopen the app** — quit it completely and open it again; remaining preparation resumes.
4. **Try searching** — some items that aren't in a list can still be found by search.

## Checks by symptom

### Only some music is missing

- The server may not have recognized that music's tags or folders. Run a library scan on the server.
- If the album artist and track artist differ, the album may appear under a different name.
- Compilation albums can appear split across several artists.

### Music you just added doesn't appear

- Check that the scan finished on the server.
- Run **Sync Library Data** in the app.
- If it's still missing, reopen the app to refresh indexing.

### Preparation seems stuck

- Large libraries take a long time. Watch whether the step indicator changes.
- If it stays on the same step, reopen the app to resume the work.
- When iOS doesn't grant background time, keep the app open and wait.

### Downloads show but streaming lists are empty

- The app may not be connected to the server. Check the network.
- See [If you can't connect to your server](cant-connect-to-server.md).

## If it still doesn't work

- Check the server log for the app's library requests and errors.
- Check the server's library paths and permissions.
- Follow [Report a problem to Luma Music Support](report-a-problem.md) and include the library size, server type and version, and which screen is missing items.

## Learn more

- [About library indexing](library-indexing.md)
- [Use your music library](use-your-library.md)
- [Search for songs, albums, and artists](search.md)
