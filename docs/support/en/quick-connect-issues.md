---
id: TS-1003
title: If your Quick Connect code doesn't appear or sign-in doesn't finish
category: troubleshooting
type: troubleshooting
order: 3
summary: What to check when the Quick Connect option is missing, the code disappears, or approval doesn't sign you in.
keywords: [Quick Connect, code, missing code, approval, sign-in, Jellyfin]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [quick-connect, cant-sign-in, supported-servers]
---

Quick Connect is available only on Jellyfin servers, and only when the server has it turned on. Use these checks when no code appears or approval doesn't complete.

## Before you begin

- Confirm the server is Jellyfin and that Quick Connect is on. Check the Quick Connect item in the server's admin settings.
- You need another device already signed in to Jellyfin to approve the code.
- Make sure the server address looks the same in the app and on the approval screen.

## The Quick Connect option is missing

1. Check that the server address points to a Jellyfin server.
2. Check that Quick Connect is enabled in the server's admin settings.
3. Restart the server, quit the app completely, and open it again.
4. If the option still doesn't appear, sign in with **Username and Password**.

## The code appears, then disappears

- A code expires after a set time.
- Sending the app to the background can suspend it and stop the approval checks. Return and finish approving within the remaining time, or request a new code.
- Closing and reopening the screen issues a new code. Enter the new code on the server.

## Approval doesn't complete the sign-in

1. Check on the server that the code was actually approved.
2. Check that the app and the server use the same address. Approving on an internal address and signing in through an external one can leave the connection incomplete.
3. Check that the server's clock is accurate. A large difference makes code validation fail.
4. Tap **Try Quick Connect Again** in the app and approve the new code.
5. If it keeps failing, sign in with your username and password.

## The sign-in screen seems to hang

- If the server isn't responding, the screen can stay up. Check the network and reopen the app.
- Approval checks continue for about 10 minutes; after that the screen offers to try again.
- If this repeats, check the server log for Quick Connect requests and mention the server version in a [problem report](report-a-problem.md).

## Learn more

- [Sign in with Quick Connect](quick-connect.md)
- [If you can't sign in](cant-sign-in.md)
- [Report a problem to Luma Music Support](report-a-problem.md)
