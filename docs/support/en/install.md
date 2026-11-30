# Install and update

Install the Luma Music IPA and update when a new build ships.

## What you need

- An iPhone (iOS 18.6 or later) or iPad (iPadOS 18.6 or later)
- A sideloading tool: SideStore, AltStore Classic, or another tool that signs and installs an IPA
- An Apple ID for signing

> **Note**: Luma Music is not yet distributed through the App Store or TestFlight. The 1.0, TestFlight, and App Store plans are in the [roadmap](../../ROADMAP.md).

## Option 1: install from the source

Add the install source once and new RC builds arrive as updates, without handling the IPA.

1. In SideStore or AltStore Classic, open Sources.
2. Tap add (+) and paste the address:

```text
https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json
```

3. Open Luma Music in the list and tap Get.
4. When a new build ships, it appears as an update on the source screen.

You can inspect the source in [AltSource Viewer](https://therealfoxster.github.io/altsource-viewer/view/app/?source=https://raw.githubusercontent.com/GimGyumin/Luma-Music/main/source.json&id=com.kyumin.Music.Luma).

## Option 2: install the IPA directly

1. Download the IPA for the latest RC from [Releases](https://github.com/GimGyumin/Luma-Music/releases).
2. Open the IPA in your sideloading tool and install it.
3. Follow the tool's signing steps.

## When signing expires

Apps signed with a free Apple ID stop launching after a period of time. Re-sign in your sideloading tool to continue.

- SideStore and AltStore each guide you through re-signing.
- Re-signing keeps downloads and settings.
- Credentials live in the Keychain and may survive a reinstall, but a different signing identity can require signing in again.

## Update

- **With the source**: get the new version from the source screen.
- **With the IPA**: download the new IPA and install it the same way.
- After an update, Luma may prepare the library again. Large libraries take time.
- Downloads remain while the signing identity is unchanged.

## First launch after installing

1. Choose a language.
2. Enter the server address and account.
3. Go through storage setup and album cover preparation.
4. When indexing finishes, use the library.

## If installation fails

- Check that your tool is up to date.
- Check that iOS is 18.6 or later.
- Remove an existing app with the same bundle identifier first.
- Check the device limit on the signing Apple ID.
- If it still fails, include the tool's exact error when you [report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose).

## See also

- [Getting started with Luma Music](getting-started.md) — first setup
- [Server connection and compatibility](servers.md) — sign-in problems
- [Troubleshooting](troubleshooting.md) — problems after installing
- [Releases](https://github.com/GimGyumin/Luma-Music/releases) — release notes per build

---

Need more help? [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) · [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose)
