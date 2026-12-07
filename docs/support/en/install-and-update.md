---
id: SU-1003
title: Install and update Luma Music
category: getting-started
type: task
order: 3
summary: Install the IPA from GitHub Releases, and add the source to keep it updated.
keywords: [install, update, IPA, SideStore, AltStore, source.json, re-sign, release]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [system-requirements, set-up-luma-music, report-a-problem]
---

Luma Music is distributed as an IPA file on GitHub Releases. Once it's installed, adding the source to your sideloading tool makes later builds easier to get.

## What you need

- An iPhone or iPad (iOS 18.6 or later)
- A sideloading tool that can install an IPA — SideStore or AltStore Classic
- The Apple ID and signing setup your tool asks for

## Install or update from the source

1. Open the add-source screen in your sideloading tool.
2. Enter this address:

   ```
   https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json
   ```

3. Choose **Luma Music** in the list.
4. Tap **GET** or **Install** to install the latest build.
5. Follow the tool's instructions if it needs to sign the app.

With the source added, a new build appears in the list and you can update from there.

## Install from the IPA file

1. Download the IPA for the version you want from [Releases](https://github.com/GimGyumin/Luma-Music/releases).
2. On your device, open your sideloading tool and choose import IPA or select file.
3. Pick the downloaded IPA and install it.
4. Follow the tool's instructions if it needs to sign the app.

## When re-signing is needed

An app signed with a free Apple ID stops opening after a set period. Re-sign or reinstall when your tool tells you to.

- The period and the procedure depend on the tool and your Apple account type.
- Re-signing usually happens without deleting the app, so data on the device stays.
- If the tool deletes the app before installing again, downloads and the cache can be lost with it.

## What an update keeps

Installing a new build over the existing app usually keeps:

- Server accounts and sign-in information
- App settings and playback preferences
- Downloaded music and the cache

Deleting the app and installing it again removes this data. Your server library, playlists, and favorites live on the server, so signing in again brings them back. Downloads have to be fetched again.

## Check the version

1. Tap the profile button at the top of Home.
2. Tap **Settings**.
3. Tap **About** at the bottom.

The About screen shows the app version and build number. Release notes are on [Releases](https://github.com/GimGyumin/Luma-Music/releases).

## If it won't install

- If the tool rejects the IPA, check that the download finished and that it came from the latest release.
- If signing fails, check the Apple account registered in the tool and the number of devices it can use.
- If the app quits right after opening, see [If Luma Music quits unexpectedly or stops responding](app-stability.md).
- Problems with the sideloading tool itself are covered by that tool's documentation. Luma Music doesn't provide or support the tool.

## Learn more

- [Set up Luma Music on iPhone or iPad](set-up-luma-music.md)
- [About supported music servers](supported-servers.md)
- [Report a problem to Luma Music Support](report-a-problem.md)
