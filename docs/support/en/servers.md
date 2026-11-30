# Server connection and compatibility

Which servers Luma Music connects to, how to sign in, and the order to check when a connection fails.

## Supported servers

- **Navidrome**: the server Luma tests most. Library, lyrics, shares, and history sync are supported.
- **OpenSubsonic-compatible servers**: connects through the OpenSubsonic API. Some features depend on which extensions the server provides.
- **Jellyfin**: supported libraries connect with a separate server playback method.
- **Not supported**: Luma is not a music catalog. Commercial streaming accounts such as Apple Music or Spotify cannot be played.

## Connect

1. Open Luma and choose a language.
2. Enter the server address. Luma adds `https://` if you leave it out.
3. Enter your username and password.
4. On success, storage setup → album cover preparation → introduction follow.
5. When indexing finishes, the library and search are available.

## Other ways to sign in

### Quick Connect

1. Choose Quick Connect in the sign-in options.
2. Approve the code shown on the server in your server's admin screen.
3. Luma finishes the connection automatically.

### Nearby servers

1. Allow Local Network access for Luma in iOS Settings.
2. Open the nearby-server option in the sign-in flow.
3. Pick a Jellyfin or Navidrome server on the same Wi‑Fi and enter your account.

### Custom headers

1. Choose Add Header in the sign-in options.
2. Enter the header name and value, for example `CF-Access-Client-Id` and `CF-Access-Client-Secret`.
3. Connect from the same options screen.

> **Note**: Header values are stored in the Keychain with your credentials and are hidden on screen until you reveal them.

## If the connection fails

1. **Address**: enter only the host, such as `music.example.com`. Do not add `/rest`.
2. **Server**: confirm it is running and reachable on your network or the internet.
3. **Permissions**: confirm the account may use the API and stream.
4. **Certificate**: a self-signed certificate must be trusted by iOS.
5. **Network**: check VPNs, firewalls, and captive portals.
6. **Re-enter**: Settings → Account → Server to fix the address or sign in again.
7. **Reset**: Settings → Advanced → Reset Sign-In Data removes saved servers and starts over.

> **Important**: Reset Sign-In Data deletes saved servers and passwords from this device. Downloads remain unless you remove them.

## Unencrypted connections

With `http://`, other devices on the network can see the server address, account, and music traffic. Luma asks for confirmation before continuing.

- Continue only on a network you trust.
- Prefer an HTTPS certificate on your server.

## See also

- [Getting started with Luma Music](getting-started.md) — install to first playback
- [Troubleshooting](troubleshooting.md) — connection and playback checks
- [Privacy and data](privacy.md) — where credentials are stored
- [Connecting to your server](../../guides/en/server-connection.md) — the short in-app guide

---

Need more help? [Discussions](https://github.com/GimGyumin/Luma-Music/discussions) · [Report an issue](https://github.com/GimGyumin/Luma-Music/issues/new/choose)
