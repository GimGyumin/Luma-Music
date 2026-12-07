---
id: SU-2004
title: Change server settings or sign out
category: servers
type: task
order: 4
summary: Change the server address, display name, account password, and custom headers, and see what signing out removes.
keywords: [server settings, change address, change password, sign out, remove server, headers, Keychain]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [add-a-server, quick-connect, privacy]
---

If your server address changed or you changed your account password, you can update the server settings in the app. Signing out removes the saved account and music files from the device, so check what it deletes first.

## Open the server settings

1. Tap the profile button at the top of Home.
2. In the account screen, tap the **Server** row.
3. The **Server Configuration** screen opens.

## Change the address and display name

1. In the **Server** section, edit the display name and address.
2. Include `http://` or `https://` in the address.
3. If needed, re-enter your username and password under **Credentials**.
4. Tap **Save**.

Changing the address checks the connection at the new address. If you leave without saving, the app asks whether to discard your changes.

## Change your password

To change your account password, use **Account → Account Info → Change Password**.

- This screen stores the new password on the server and updates the password kept in the device's Keychain.
- If you changed the password in the server's admin screen first, enter the new password in the app as well so the next connection succeeds.

## Manage custom headers

If a reverse proxy requires extra authentication headers, manage them under **Custom Headers** on the **Server Configuration** screen.

- Enter the header name and value, and add or remove rows.
- Headers are stored per server and sent with every request.
- Values are credentials, so don't capture the screen or share it.

## Sign out

1. Tap the profile button at the top of Home.
2. Tap **Account**.
3. Tap **Log Out** at the bottom.
4. Confirm in the dialog.

Signing out removes the following from the device:

- Saved server accounts and sign-in information, including Keychain entries
- Downloaded music, the streaming cache, and cached album covers
- Cached lyrics and translation results
- Items pinned to Home, search history, and the saved queue snapshot

The following are kept:

- App settings and playback preferences
- The listening history stored on the device

Your server's library, playlists, and favorites stay on the server. Signing in again brings them back; downloads have to be fetched again.

## Use a different server

This build uses one active server at a time. To use another server, sign out and sign in to the other one. Signing out removes downloads and the cache from the device, so check whether you need anything first.

## Learn more

- [Add a server to Luma Music](add-a-server.md)
- [Privacy and Luma Music](privacy.md)
- [If you can't sign in](cant-sign-in.md)
