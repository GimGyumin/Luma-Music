# Connecting to your server

Open Luma Music, connect it to your own music server, and your library is ready to play.

## Before you begin

- **Supported servers**: Navidrome, OpenSubsonic-compatible servers, and the Jellyfin libraries Luma supports.
- **Server address**: `music.example.com` or `https://music.example.com`. Do not add `/rest` to the address.
- **Account**: a username and password created on your server. Your server administrator must allow API access.

## Connect

- **Open the app**: on first launch, choose a language and continue to the sign-in screen.
- **Enter the address**: type your server address and continue. If you omit `https://`, Luma adds it.
- **Sign in**: enter your username and password.
- **Confirm the connection**: storage setup, album cover preparation, and the introduction follow.
- **Prepare the library**: after the first indexing finishes, albums, artists, songs, playlists, and search are available.

## Other ways to sign in

- **Quick Connect**: if your server supports it, approve this device with the code shown on the server. You never type your password into Luma.
- **Nearby servers**: find Jellyfin or Navidrome servers on the same Wi‑Fi and pick one. Allow Local Network access for Luma in iOS Settings.
- **Custom headers**: if your server sits behind a reverse proxy such as Cloudflare Access or Authelia, add the header name and value in the sign-in options.

> **Note**: Your sign-in details are stored in this device's Keychain and are not sent to GitHub.

> **Important**: An `http://` address can expose the server address, account, and music traffic to the network. Continue only on a network you trust.

## If the connection fails

- Check that the server is running and the address and port are correct.
- Check whether a VPN or firewall blocks Luma's requests.
- A server using a self-signed certificate must be trusted by iOS.
- Open Settings → Account → Server to correct the address or sign in again.
- If it still fails, use Settings → Advanced → Reset Sign-In Data to remove saved servers and start over.

## See also

- [Set up Luma Music](../../support/en/set-up-luma-music.md) — from install to first playback
- [Server connection](../../support/en/cant-connect-to-server.md) — the order to check connection and playback problems
- [About privacy](privacy.md) — where credentials are stored
