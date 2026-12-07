---
id: SU-9002
title: Connect ListenBrainz
category: privacy
type: task
order: 2
summary: Link a ListenBrainz account to submit listening history and get similar artists and fresh releases.
keywords: [ListenBrainz, scrobble, listening history, recommendations, token, disconnect]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
related: [privacy, external-services, play-music]
---

ListenBrainz is a public music listening service. Connecting Luma Music lets you submit listening history and see new music and similar artists in the app, based on that history.

## What you need

- A ListenBrainz account (listenbrainz.org)
- A user token for submitting listening history

## Connect for recommendations

1. Tap the profile button at the top of Home.
2. Tap **ListenBrainz**.
3. Enter your **username**.
4. Tap **Connect**.
5. The connection status appears.

This step enables recommendations. Submitting listening history is a separate switch below.

## Turn on listening history submission

1. Turn on **Submit listens to ListenBrainz**.
2. Enter the **user token** issued by the ListenBrainz website.
3. Confirm the connection.

The token is stored in the Keychain.

> **Note**: If your server already relays listens to ListenBrainz, leave this off to avoid duplicate scrobbles.

## What is sent

With submission on, the title, artist, album, and playback time go to ListenBrainz. That information is stored in your ListenBrainz account and may be public depending on that service's settings.

## Disconnect

- **Disconnect** removes the account connection and stops recommendation data.
- **Forget username** also removes the username stored on the device.
- Turning off submission stops future listens from being sent.

## If recommendations don't appear

- Recommendations become meaningful once enough listening history exists.
- If **Use Listening History** is off in **Settings → Music → History**, the app doesn't build a history.
- Without a network, recommendations and fresh releases can't load.

## Learn more

- [Privacy and Luma Music](privacy.md)
- [Manage external services and metadata enrichment](external-services.md)
- [Play music](play-music.md)
