---
id: SU-2003
title: Sign in with Quick Connect
category: servers
type: task
order: 3
summary: Sign in to a Jellyfin server by approving a code instead of typing a password.
keywords: [Quick Connect, Jellyfin, code, approve, passwordless sign in]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [add-a-server, cant-sign-in, supported-servers]
---

Quick Connect signs you in to a Jellyfin server without typing a password. Luma Music shows a code, and you approve that code on a device or admin screen that's already signed in to Jellyfin.

## What you need

- A Jellyfin server with **Quick Connect** turned on in its settings
- A network that can reach the same server as Luma Music
- A device that can approve the code — the Jellyfin web admin screen, or another app already signed in to Jellyfin

## Get a code

1. Open Luma Music and enter the server address.
2. On the sign-in method screen, tap **Quick Connect**.
3. Note the code shown on screen.

If the server doesn't have Quick Connect turned on, this option doesn't appear. Sign in with your username and password instead.

## Approve the code on the server

1. Sign in to the Jellyfin web interface as an administrator or user.
2. Open **Quick Connect** in your user settings.
3. Enter the code shown in Luma Music and approve it.
4. Return to Luma Music.

When the approval is seen, the app signs in and starts preparing your library. Approval is checked at short intervals, so returning to the app after approving on the server continues the sign-in shortly.

## If the code expires

- A code expires after a set time. Luma Music keeps checking for approval for about 10 minutes.
- After that, the screen offers to try again. Tap **Try Quick Connect Again** for a new code.
- With a new code, enter the new code on the server.

## If you leave the app

While the screen is open, Luma Music checks for approval at short intervals. If you send the app to the background, iOS may suspend it and the checks stop. Come back and finish approving within the remaining time to continue, or request a new code if the time has passed.

Luma Music doesn't keep authentication alive with a Live Activity. During library preparation a Live Activity shows progress, but it doesn't keep a Quick Connect approval running in the background.

## If approval doesn't sign you in

- Make sure the app and the server refer to the same server address. If the internal and external addresses differ, the approval may apply somewhere else.
- If the server clock is far off, code validation can fail.
- If nothing happens after approval, tap **Try Quick Connect Again** and approve the new code on the server.

The full sequence of checks is in [If your Quick Connect code doesn't appear or sign-in doesn't finish](quick-connect-issues.md).

## Use a password instead

To sign in with a username and password, tap **Change** on the sign-in method screen and choose **Username and Password**, then enter your Jellyfin account password.

## Learn more

- [Add a server to Luma Music](add-a-server.md)
- [About supported music servers](supported-servers.md)
- [If you can't sign in](cant-sign-in.md)
