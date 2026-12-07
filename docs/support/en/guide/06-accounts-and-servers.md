---
id: MAN-06
title: 6. Accounts and servers
category: manual
type: reference
order: 06
summary: Adding a server, signing in, Quick Connect, changing server settings, and signing out.
keywords: [user guide, account, server, sign in, Quick Connect, sign out]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [add-a-server, quick-connect, change-server-settings]
---

Luma Music works by signing in to your server. This chapter covers connecting, managing the account, and what signing out means.

## Supported servers

- A server offering the OpenSubsonic or Subsonic API, such as Navidrome
- A Jellyfin server, adding authentication and playback methods

Jellyfin authentication sits on top of the OpenSubsonic connection.

## Add a server

1. Tap the profile button at the top of Home.
2. With no server, the account screen shows **No Server Configured**.
3. In the add-server screen, enter the address; `https://` is added automatically.
4. Tap **Connect** and enter your username and password.

If the server is on the same Wi-Fi, you can choose it under **Nearby Servers**. If a reverse proxy needs authentication headers, add them under **Custom Headers**.

## Quick Connect

A password-free way to sign in to Jellyfin.

1. Enter the server address and tap **Quick Connect**.
2. Note the code on screen.
3. Approve the code in Jellyfin's Quick Connect.
4. The app signs in automatically.

A code is valid for about 10 minutes. Sending the app to the background can stop the checks. A Live Activity doesn't keep authentication alive.

## Change server settings

Profile button → **Server** opens the server configuration.

- Change the display name and address
- Re-enter username and password
- Manage custom headers

Changing the address checks the connection at the new one.

## Change the password

**Account → Account Info → Change Password** changes the server password. The app updates the server and the device Keychain together.

## Sign out

**Account → Log Out** removes server accounts, downloads, cache, covers, lyrics cache, pins, search history, and the queue from the device. App settings and the device's listening history stay.

The library and playlists on your server aren't touched; they return when you sign in. Downloads must be fetched again.

## A limit in this build

One server is active at a time. To use another, sign out and sign in to that server.

## Learn more

- [Add a server to Luma Music](../add-a-server.md)
- [Sign in with Quick Connect](../quick-connect.md)
- [Change server settings or sign out](../change-server-settings.md)
