# Getting started with Luma Music

Luma Music plays the library on your own music server on iPhone and iPad.

Luma does not provide or host music. You need a Navidrome server, an OpenSubsonic-compatible server, or a supported Jellyfin library, plus your own account.

## What you need

- An iPhone (iOS 18.6 or later) or iPad (iPadOS 18.6 or later)
- A music server you run or can access
- A sideloading tool for the IPA, such as SideStore or AltStore
- Your server address, username, and password

## 1. Install Luma Music

1. Download the IPA for the latest RC from [Releases](https://github.com/GimGyumin/Luma-Music/releases).
2. Open the IPA in your sideloading tool and install it.
3. Follow the tool's signing steps. Apps signed with a free Apple ID need re-signing on the schedule your tool describes.

Faster: add the install source once. See [Install and update](install.md) for the source address and steps.

> **Note**: Luma Music is not yet distributed through the App Store or TestFlight. The distribution plan is in the [roadmap](../../ROADMAP.md).

## 2. Connect your server

1. Open Luma and choose a language.
2. Enter your server address, such as `music.example.com`. Luma adds `https://` for you.
3. Enter your username and password.
4. If your server supports Quick Connect, approve this device with a code instead of a password.
5. After the connection is confirmed, storage setup, album cover preparation, and the introduction follow.

> **Important**: An `http://` address is not encrypted. When Luma warns you, continue only on a trusted network.

## 3. Wait for the library

After the first sign-in, Luma indexes your library. Progress appears on the preparation screen and in a Live Activity.

- When indexing finishes, search, Siri, Shortcuts, and Spotlight can find songs and albums.
- Large libraries take longer. Preparation continues while the app is closed.

## 4. Play something

1. Choose an album or playlist on Home.
2. Tap a song to start playback.
3. Use the player for lyrics, the queue, and quality information.
4. Pin anything you play often to keep it at the top of Home.

## 5. Make it yours

- **Audio quality**: Settings → Audio → Audio Quality
- **Song transitions**: Settings → Audio → Song Transitions
- **Lyrics and translation**: Settings → Display & Lyrics → Lyrics & Translation
- **Downloads**: Settings → Downloads
- **Widgets**: touch and hold the Home Screen → Add Widget → Luma

## If something goes wrong

- For connection problems, see [Server connection and compatibility](servers.md).
- For playback problems, follow [Troubleshooting](troubleshooting.md).
- If it still fails, ask in [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) or [report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose).

## See also

- [Server connection and compatibility](servers.md) — supported servers, Quick Connect, reverse proxies
- [Install and update](install.md) — install source and new builds
- [Audio quality and Dolby Atmos](audio-quality.md) — lossless and spatial audio
- [Troubleshooting](troubleshooting.md) — checks by symptom

---

Need more help? [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) · [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose)
