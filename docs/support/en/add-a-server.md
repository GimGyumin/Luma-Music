---
id: SU-2002
title: Add a server to Luma Music
category: servers
type: task
order: 2
summary: Connect by typing an address or choosing a nearby server, and sign in with your username and password.
keywords: [add server, server address, sign in, nearby servers, username, password, reverse proxy, custom headers]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [supported-servers, quick-connect, cant-sign-in]
---

One server is enough to start using Luma Music, and you can register several servers and switch between them when you need to. This article covers adding a server and signing in.

## What you need

- The server address — a domain, an IP address, or a reverse proxy address
- A username and password on that server
- A network that can reach the server

## Add a server

1. Open the app and tap the profile button at the top of Home.
2. With no server yet, the account screen shows **No Server Configured**. Open the add-server screen from **Settings → Server**, or follow the prompt on the first-run screen.
3. Enter the **server address**.
   - `https://` is added automatically.
   - An address that starts with `http://` has to be typed yourself, and it isn't encrypted.
4. Tap **Connect**.
5. Enter your username and password.
6. When the server is verified, tap **Done**.

If this is the first connection, preparing your library follows. See [About library indexing](library-indexing.md).

## Choose a nearby server

If a server is on the same Wi-Fi network, you can find it without knowing the address.

1. On the sign-in screen, tap **Nearby Servers**.
2. Choose your server in the list.
3. Enter your username and password.

The list is built by searching the local network. If iOS asks for local network access, allow it so the list can appear. If the server still isn't found, type the address instead.

## Connect to a Jellyfin server

There are two ways to connect to Jellyfin.

- **Username and password** — sign in as above, and add Jellyfin authentication if you want it.
- **Quick Connect** — connect by approving a code instead of entering a password. The Jellyfin server must have Quick Connect turned on; see [Sign in with Quick Connect](quick-connect.md).

## Servers behind a reverse proxy or access layer

If your server sits behind Cloudflare Access, Authelia, or a similar layer, add the headers it requires under **Custom Headers** on the sign-in screen.

1. Expand **Custom Headers**.
2. Enter the **header name** and **value**, for example `CF-Access-Client-Id` and its value.
3. Add more rows if you need several headers.

Header values are credentials, so don't share them. Headers are stored per server.

## If the address is wrong

- If your server needs a path, include it, for example `/music`.
- If it uses a port, include it, for example `https://example.com:8443`.
- To change an address later, see [Manage multiple servers and accounts](change-server-settings.md).

## If signing in fails

If the password is correct but sign-in still fails, check the account's status on the server, its library permissions, and the server's log. The order of checks and fixes by error is in [If you can't sign in](cant-sign-in.md).

## Learn more

- [About supported music servers](supported-servers.md)
- [Manage multiple servers and accounts](change-server-settings.md)
- [If you can't sign in](cant-sign-in.md)
