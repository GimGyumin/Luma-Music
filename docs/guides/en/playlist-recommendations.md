# About personalized recommendations

How the Made for You mixes and Listen Again on Home are chosen.

## Where recommendations appear

- **Home → Made for You**: Get Up!, Heavy Rotation, Your Essentials, New Music, Chill, and Focus mixes appear as cards.
- **Home → Listen Again**: albums you played enough recently come back to you.
- **Open a mix**: tap a card to see its songs and a play button.

## How they are built

- **Computed on the device**: recommendations use this device's listening history and library, not server sorting. Re-sorting on the server does not change the order.
- **Listen Again**: only albums with at least two distinct tracks played in the last 120 days. Repeating one song is not treated as listening to the album.
- **Mixes by mood**: Get Up! leans toward dance, electronic, hip-hop, and pop; Chill leans toward ambient, jazz, acoustic, and R&B.
- **No filler**: with too little history, Luma does not invent albums or empty mixes.
- **Cached briefly**: a built mix is kept for a short while and recomputed later.

> **Note**: These mixes are separate from your server playlists. Server playlists live in the Playlists tab; Luma's recommendations live on Home.

## If recommendations are empty

- With Use Listening History off, Listen Again and the mixes do not fill.
- With little history, no album may meet the Listen Again rule (two distinct tracks within 120 days).
- Changing servers recomputes everything from that account's history.

## See also

- [Library and artwork](../../support/en/use-your-library.md) — shaping Home and the library
- [About Replay](replay.md) — listening history and recaps
- [Using Luma widgets](widgets.md) — the recommendations widget
