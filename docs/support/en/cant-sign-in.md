---
id: TS-1001
title: If you can't sign in
category: troubleshooting
type: troubleshooting
order: 1
summary: What to check, least disruptive first, when the server address and account look right but sign-in fails.
keywords: [sign in, login failed, password, account, authentication, server address, error]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [add-a-server, quick-connect-issues, cant-connect-to-server]
---

Use these checks when the app reaches the server but sign-in fails, or when your username and password produce an error.

## Before you begin

- Recheck the server address and account details. This changes nothing and is the most common cause.
- If you changed your password, update it in the app as well.
- If you run the server, confirm it's running and that the Subsonic API is enabled.

## Try these steps first

1. **Check the address** — see whether it needs a path (`/music`) or a port (`:8443`). Try switching between `https://` and `http://`.
2. **Check the account** — confirm the username exists on the server and isn't disabled. Some servers require the username rather than an email.
3. **Reopen the app** — quit the app completely, open it, and sign in again.
4. **Change the network** — try Wi-Fi and cellular. Turn off any VPN and check again.

## Checks by symptom

### An error such as "wrong username or password"

- Check for leading or trailing spaces, or characters typed by mistake.
- If you reset the password on the server, enter the new one in the app.
- Check whether the server treats passwords case-sensitively.

### The sign-in screen keeps returning

- The server's API version may be old. Update the server.
- If a reverse proxy requires authentication headers, set **Custom Headers**.

### A certificate warning appears

- For a server with a self-signed certificate, review the warning and decide whether to trust it.
- Don't sign in over an unencrypted `http://` address on a public network.

### You sign in with a Jellyfin account

- Quick Connect must be turned on in the server. See [If your Quick Connect code doesn't appear or sign-in doesn't finish](quick-connect-issues.md).
- Jellyfin authentication sits on top of the OpenSubsonic connection. If the OpenSubsonic sign-in fails, Jellyfin sign-in can't proceed either.

## If it still doesn't work

- Check the server log for the sign-in attempt. If nothing appears, the request never reached the server; see [If you can't connect to your server](cant-connect-to-server.md).
- The account's permissions may block library access. Ask the server's administrator.
- Follow [Report a problem to Luma Music Support](report-a-problem.md) and include the app version, server type and version, and the exact error text.

## Learn more

- [Add a server to Luma Music](add-a-server.md)
- [Sign in with Quick Connect](quick-connect.md)
- [Report a problem to Luma Music Support](report-a-problem.md)
