---
id: TS-1006
title: If you can't download music or it won't play offline
category: troubleshooting
type: troubleshooting
order: 6
summary: What to check when downloads won't start or stall, and when saved music won't play offline.
keywords: [download, offline, download failed, storage, stalled download, won't play]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [downloads, storage-and-cache, cant-connect-to-server]
---

Downloads fetch files from your server and store them on the device. Failures usually come from the connection, storage, or the server's response.

## Before you begin

- Confirm the app can reach the server.
- Check that the device has free space.
- Note whether you closed the app after starting the download. Transfers continue in the background, but iOS can stop them.

## Try these steps first

1. **Try again** — remove the download and start it again.
2. **Lower the quality** — set download quality to High Quality and download again.
3. **Reopen the app** — quit it completely and open it; in-progress downloads reappear.
4. **Try another album** — see whether only one album fails.

## Checks by symptom

### Downloads won't start

- The download quality may ask for a format the server doesn't support. Switch to Automatic or High Quality.
- If the server refuses to transcode, the download fails. Check the server's settings.
- With cellular automatic downloads off, manual downloads still work. If a manual download also fails, the connection is the likely cause.

### Downloads stall

- Reopen the app and see whether they continue.
- Change the network.
- Running out of storage can stop a transfer.

### Music won't play offline

- Check that the song is in Downloads; if it isn't, the download didn't finish.
- The file may be damaged. Remove the download and fetch it again.
- After signing in with a different account, the previous account's downloads aren't shown.

### Downloads disappeared

- Signing out removes downloads from the device.
- They may have been cleared in Storage → Music.
- Deleting and reinstalling the app removes downloads.

## If it still doesn't work

- Follow [Report a problem to Luma Music Support](report-a-problem.md) and include the download quality, number of songs, server type and version, and any error.
- Check the server log for errors on the download request.

## Learn more

- [Download music for offline listening](downloads.md)
- [Manage storage and cache](storage-and-cache.md)
- [If you can't connect to your server](cant-connect-to-server.md)
