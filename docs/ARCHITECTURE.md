# Luma architecture

Playback request ownership, buffering, and recovery were revised on 2026-09-28.
See Playback redesign for the current policy and validation
status; it supersedes older warmup/probe and handover descriptions below.

Cache file/metadata mutations are synchronous actor operations;
`PlayerService` holds a weak return link to the container-owned `NowPlayingService`.
Queue edits validate and mutate shared UI state in a single MainActor turn.

Luma is a native SwiftUI client for Subsonic / OpenSubsonic servers. This
repository ships the **iPhone/iPad app**, its widget extension and App Intents.
macOS is a separate **Luma-Mac** project (planned for 2027) and is not built by
`Luma.xcodeproj` here. This document is the map: which layer owns what, how a
tap becomes audio, and where the known debt lives. It is kept in sync with the
code — update it in the same commit as any structural change.

The toolchain baseline is Xcode 27+ / iOS 27 SDK, Swift 5 language mode, with
`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`.

---

## Layers

| Layer | Path | Owns |
|-------|------|------|
| **App** | `Luma/App` | `AppContainer` (composition root), `LumaApp`, commands, notifications, logout. `AppContainer+LibraryActions` holds the pin and favorite actions, with their haptics and toasts, that every page, row and menu shares |
| **Views** | `Luma/Views` | SwiftUI only: `Browse`, `Main` (player, home, search), `Settings`, `Onboarding`, `Platform` (iOS/iPadOS specific), `Wrapped`, lyrics views |
| **ViewModels** | `Luma/ViewModels` | `@Observable` view models, screen state, paging, and formatting. Pages that load everything in one request (albums, artists, playlists, favorites) share the generic `LibraryPageModel` |
| **Observable state** | `Luma/ObservableState` | Long-lived shared state: `PlayerState`, `ServerState`, `CacheSettings`, `StreamingSettings`, `AppleMusicSettings`, `CrossfadeSettings`, `ReplayGainSettings` |
| **Services** | `Luma/Services` | One folder per domain: `Playback` (engines, policies, `Player/` for `PlayerService`, `NowPlaying/`), `Downloads`, `Library`, `Artwork`, `Cache`, `Lyrics` (`Translation/`), `Stats`, `Server`, `Sharing`, `Watch`, `App`, and the integrations (`AppleMusic`, `Jellyfin`, `ListenBrainz`, `MusicBrainz`, `Spotify`, `Recommendations`, `QuickConnect`). Contracts live in `Protocols`. There is no catch-all `Implementations` folder: put a new service in its domain |
| **Diagnostics** | `Luma/Services/Diagnostics` | Consent-gated `DiagnosticsService`, fixed `PerformanceTrace` names, no-op/local/Firebase adapters, playback telemetry |
| **Models** | `Luma/Models` | `Domain` (value types), `Persistence` (SwiftData), `Integrations`, `Navigation`, `Wrapped`, `Recommendations` |
| **Design system** | `Luma/DesignSystem` | Tokens (color/spacing/type/animation) and shared components — see its `README.md` |
| **Utilities** | `Luma/Utilities` | Grouped helpers: `Lyrics` (timeline, karaoke, pronunciation, `Motion/`), `Artwork`, `Storage` (bounded caches, staged writes, local audio files), `Boot`, `Diagnostics` (performance governor, log export), `Formatting`, plus platform shims. `Utilities/PlatformImage.swift` stays at this path: the widget target lists it by path in `project.pbxproj` |

Views never reach a service directly: `AppContainer` is injected through the
SwiftUI environment and view models are constructed from it.

## Files split by responsibility

A large type keeps its stored state and `body`/core flow in `Type.swift` and moves
behaviour into `Type+Feature.swift` extensions. Members are widened from `private`
only where another file of the same type needs them. Keep new behaviour in the
matching extension rather than growing the base file past about 1000 lines.

| Type | Extensions |
| --- | --- |
| `FullPlayerView` | Artwork, Layout, Lyrics, Queue, Portrait, Landscape, Desktop |
| `ArtistDetailView` | Theming, Hero, TopSongs, Shelves, Menu |
| `MainTabView` | Tabs, Sidebar, Destinations, Navigation, Presentation (`MainTabSidebarViews.swift` holds the sidebar subviews) |
| `PlayerService` | adds SystemPlayerEvents and PlaybackRecovery, split out of Engine |
| `DownloadService` | Lookup, Covers, Transfer, Collections, Cancel |
| `ArtworkImageCache` | Network, Storage, Decoding |
| `AVPlayerPlaybackEngine` | Quality, Items |
| `LibraryService` | Discovery, Artists |

Value types that only support one owner sit beside it: `JellyfinModels.swift`,
`AppleImmersiveImageLoader.swift`, `AlbumDetailAppearance.swift`,
`LyricsScrollSupport.swift`.

## Sharing

Sharing in the app uses the system share sheet and drag and drop, and both go
through `ShareService`. On Navidrome it creates the share with the native
`POST /api/share` (Subsonic `createShare` ignores audio quality and downloads);
other servers get a Subsonic share. The link handed out (`ShareService.usesSharePage`
is on) points to Luma's static
share page (`web/share/index.html`), with the server share URL in the fragment;
the page reads Navidrome's public share document in the browser and plays the
tracks on a page built around the artwork, with details and, once playing, a
mini player that opens a Now Playing screen. Year, quality and credits are not in
the share document, so the app adds them to the fragment (`ShareSongDetails`).
Every song's credits (album and playlist shares) and the server's lyrics (song
shares) travel as deflated JSON (`SharePageExtras`), left out when they would make
the link too long (6,000 characters). Lyrics from other sources are not sent.
Each listed song has a menu with its credits and, when the share allows downloads,
a download of that song in the share's quality; a whole album downloads as the
server's ZIP.
An `https` page cannot read an `http` server, so for those it shows the title
carried in the fragment and a button to the server. The page is deployed by copying it to
`luma-share/` in the personal Pages repository, never to Luma-Music.

## Dependency injection

`AppContainer` (`Luma/App/AppContainer.swift`) is the composition root for the app.
It wires:

- shared `@Observable` state (`PlayerState`, `ServerState`, settings objects);
- SwiftData `ModelContainer`s (library data + listening history);
- service protocols (`ServerServiceProtocol`, `LibraryServiceProtocol`,
  `CacheServiceProtocol`, `DownloadServiceProtocol`, `MediaResolverProtocol`,
  `PlayerServiceProtocol`, `NowPlayingServiceProtocol`, `FavoritesServiceProtocol`,
  `PinServiceProtocol`, `PlaylistServiceProtocol`, `RadioServiceProtocol`,
  `KeychainServiceProtocol`, `SiriCatalogServiceProtocol`).

Tests use protocol fakes at application boundaries. `Models/Domain` and
`Services/Protocols` keep value models and service contracts independent of
SwiftUI, UIKit, AppKit, global `shared` instances, and unchecked `Sendable`.
`ci_scripts/check_source_policy.py` checks these boundaries. Platform adapters
and system callbacks can import the framework they bridge. App-owned services
that hold account state enter through `AppContainer`. Existing process-wide
caches and system adapters have their own lifetime and synchronization.

## Diagnostics

`DiagnosticsBootstrap` installs exactly one sink: No-op (no consent / no config),
local signposts (tests, development builds, local flag), or Firebase (iOS with
consent and a validated `GoogleService-Info.plist`). `DiagnosticsCenter` is the only
entry point; it samples, caps active traces, drops invalid attributes, and closes
abandoned work as cancelled. Trace names are a closed enum — no song, account,
server, URL or free-form string can become a metric name. The layer is
observational: no playback, cache, lyrics, search, or network policy reads a
diagnostics result.

See Firebase diagnostics,
Performance trace catalog, and
Diagnostics privacy.

## Playback pipeline

1. A view calls a view model, which calls `PlayerServiceProtocol`. The
   `PlayerService` actor owns the live transport and serializes engine changes.
2. `MediaResolver` + `AudioQualityClassifier` decide *how* the track is fetched:
   lossless original bitstreams stay untouched, surround and Dolby sources are
   handed to a system player, everything else may go through cache/transcode.
3. `CacheService` / `DownloadService` provide a local file when one exists or when
   the cache policy (per Wi-Fi / cellular / downloads) asks for one.
4. The engine (`// MARK: - Playback engine` in `PlayerService`) runs dual-path:
   `AudioStreaming` (AVAudioEngine) for stereo and `AVPlayer` for spatial /
   multichannel / wireless routes, with gapless pre-queue and crossfade handled by
   their own sections.
5. Progress, scrobbles, stats and widget/Now Playing metadata are pushed by timers
   and helpers observing the same actor state (`NowPlayingService`,
   `WidgetSyncService`, `StatsService`, ListenBrainz).

Audio quality labels (`AudioQualityKind` in
`Luma/Models/Domain/AudioQualityInfo.swift`) are derived from server metadata
and shown on albums, in the player and in the song info sheet: `dolbyAtmos`,
`dolby(codec:channels:)`, `multichannel(channels:codec:)`, `hiResLossless`,
`lossless`. Dolby and multichannel badges stay visible even when the request
reports transcoding — those streams are bitstreamed raw.

### Gapless playback

Consecutive queue transitions are seamless by default: at track start
`PlayerService` resolves the *next* entry and hands it to the AudioStreaming
engine (`audioPlayer.queue`), which pre-buffers it. When EOF arrives the engine has
already moved into that entry, so `finalizeGaplessBridge` advances app state
(current track/index, Now Playing, scrobble, ReplayGain) **in place** instead of
calling `play()`, which would flush the engine and re-create the silence.

Whether an entry may be armed is decided by `GaplessPolicy` (pure, unit-tested in
`GaplessPolicyTests`), not by ad-hoc checks in the queue code:

| Condition | Result |
|---|---|
| Nothing follows the track | no bridge (`.endOfQueue`) |
| Crossfade > 0 and the pair is not a gapless album pair | no bridge (`.crossfade`) |
| Crossfade > 0, album pair, "Disable for gapless albums" on | bridge (`.bridge`) |
| Next track is multichannel / Atmos (AVPlayer path) | no bridge (`.requiresSystemPlayer`) |
| Gapless turned off in Settings → Playback | no bridge (`.disabledByUser`) |
| Metered **or constrained** network (Low Data Mode), remote stream, cellular use off | no bridge (`.meteredNetwork`) |
| Device thermally critical / memory pressured / backgrounded | no bridge (`.deviceConstrained`) |
| Anything else (playlist, shuffle, Autoplay) | bridge (`.bridge`) |

Every non-bridge outcome is logged with its reason
(`[GAPLESS] '<title>' not pre-queued — <reason>`), so a reported "gap" can be
diagnosed from a device log instead of guesswork. The stale-bridge guards stay: if
the queue changed after arming, or the watchdog fired without the engine confirming
EOF, the bridge is flushed and the normal `play()` path takes over.

A bridged join also logs `GaplessPolicy.formatContinuity` when the neighbours differ
in channel layout, sample rate or codec (`[GAPLESS] format continuity: …`). The join
still bridges; Apple only promises a gapless join for matching formats, so this is
the first thing to read when a gap is reported between unlike files.

**Live transcodes.** A server-side real-time transcode (Subsonic `format=…`,
Jellyfin transcoding) arrives without encoder delay/padding metadata (no iTunSMPB,
no LAME header in ADTS), so `GaplessTrimMetadata` cannot trim it. Such joins can
carry the encoder's priming silence; original files, cached copies and downloads
are trimmed normally.

**Watchdog vs. bridge.** The end-of-track watchdog runs off *metadata* duration,
which is often a touch shorter than the real stream, so it can fire while the engine
is still switching into the pre-buffered entry. Tearing the bridge down there made
the next track play for ~1 s and then restart from zero (the engine had advanced, and
`play()` re-loaded it). `handleEndOfTrack` therefore gives an armed bridge a grace
window: `audioPlayerDidStartPlaying` (authoritative) or the engine's clock restarting
near 0 confirms the transition, and app state is advanced in place. Only when neither
appears within the window is the bridge cancelled and the normal advance used.

Gapless is **not** limited to album siblings any more — playlists, shuffled
queues and Autoplay transitions are seamless too. Low Power Mode deliberately keeps
it enabled (it is a listening behaviour, not decoration); only a thermally
critical device, memory pressure or the app being backgrounded defers the
pre-buffer (see the budget table below).

### Lyrics: server + external race

Every lyrics surface (full player, mini player, library generator) asks `LyricsService`,
an actor. Embedded (server) lyrics used to be fetched *and then* the LRCLIB fallback, so a
slow server made the screen wait for both in series — the 8.3 s cold open in the log. Both
lookups now start together inside `resolveEmbeddedWithFallback` (`withTaskGroup`) and one
pure function decides the winner:

```swift
LyricsService.chooseSource(embedded:embeddedSettled:external:externalSettled:serverHeadStartElapsed:)
```

- The server gets a **1.5 s head start**: a usable external answer that lands first waits
  that long, so karaoke coming from the server is never pre-empted by plain LRC.
- Server karaoke always wins; external karaoke upgrades plain server lyrics; external
  *synced* lyrics upgrade unsynced server lyrics; an empty or failed server answer defers to
  any usable external one.
- A losing lookup is discarded when the decision is made; the task group is cancelled on
  return, so nothing keeps running for a surface that already moved on.
- The decision is pure, so every branch is unit-tested without a network
  (`LumaTests/Lyrics/LyricsSourceRaceTests.swift`).

## Network cost

`NWPath.isExpensive` only flags metered links (cellular, hotspot). A throttled Wi-Fi link, or one
iOS reports as constrained (Low Data Mode), limits the same background work without being
"expensive" — which used to let the app run the live stream, the ephemeral cache, the gapless
pre-buffer and the crossfade prefetch against one slow link at once.

`NetworkMonitor` records both `isExpensive` and `isNetworkConstrained`, and
`ServerState.isLimitedNetwork` folds them through the pure `NetworkCostPolicy`. Everything that
spends bandwidth in the background — ephemeral cache writes, gapless pre-buffering, crossfade
prefetch, automatic downloads, speculative next-track artwork, and the stream-quality choice in
`MediaResolver` — gates on `isLimitedNetwork`, never on `isExpensive` alone. On a limited network
those transfers stay opt-in behind the user's cellular switches (Settings → Cache and
Settings → Audio Quality → Downloads, which are independent: turning downloads off does not stop
the streaming cache).

### Adaptive "Automatic" on a limited network

Active speed probing was removed (see `PLAYBACK_REDESIGN.md`): a remote resolve never makes a second
audio GET to measure the link. New streams follow the per-network quality setting (`cellularFormat` on
a metered or constrained link, `wifiFormat` otherwise). When the user left the choice on **Automatic**
(`CacheFormat.matchStream`) or the server playback method on **Automatic**, a lower quality ceiling can be
learned from actual stalls and failures during playback; it is session-scoped and never speculatively
upgraded. An explicit quality (Lossless, AAC, Data Saver) or route (Direct Play, Universal, HLS, …) is an
instruction and is never overridden. Dolby/multichannel still bypasses transcoding entirely.

`ServerState.measuredBytesPerSecond` stays nil in production: the probe that filled it was deleted on
2026-12-15. `AdaptiveQualityPolicy` and `NetworkCostPolicy` still accept a rate and treat nil as unknown.

## Jellyfin playback methods (always Automatic)

`JellyfinPlaybackRoute` names the routes a resolve can take, but it is **not** a setting: Settings →
Audio Quality has no playback-method row, and `MediaResolver` always asks `PlaybackDecisionPolicy`
for `.automatic`. Direct Play vs a server-side transcode therefore follows from the configured
quality, the current network and the source itself. Passing a concrete route still returns it
unchanged, so a future manual override would not need any policy change.

Jellyfin's own model is that the client posts what it can decode and what the connection allows, and
the server answers Direct Play or Transcoding. The app used to send an **empty** `PlaybackInfo` body,
so Navidrome answered "Direct Play is fine" for a lossless original even on a 1 Mbps link.
`JellyfinPlaybackInfoRequest` now carries `MaxStreamingBitrate` (bit/s) plus a `DeviceProfile`
(`iOSAudioCapability.deviceProfile`) with the containers/codecs this app can decode.

Navidrome's Jellyfin layer is experimental and may ignore parts of that, so the client keeps the
final say. `PlaybackDecisionPolicy` combines three inputs and never returns `.automatic`:

| Input | Source |
|---|---|
| `SupportsDirectPlay` / `SupportsDirectStream` / `SupportsTranscoding`, `Bitrate`, `Container`, `MediaStreams` | the `MediaSource` from `PlaybackInfo` |
| can this app decode that container/codec/sample-rate/bit-depth? | `iOSAudioCapability` |
| what may this connection use? | `AdaptiveQualityPolicy.streamingCeilingKbps` (user quality ∩ measured link) |

Order: an explicitly requested route (never set by the app today) → Dolby/Atmos/multichannel keeps the
bitstream (Direct Play) → downloaded file
(Direct Play) → Direct Play when it is decodable **and** fits the ceiling → Universal when it does not
and the server can transcode → OpenSubsonic when Jellyfin cannot (the Subsonic endpoint still applies
`maxBitRate`/`format`, which is exactly what a ceiling needs).

A source bitrate the server never reported is judged by container: a **lossless** container
(ALAC/FLAC/WAV/DSD…) is not assumed to fit a tight ceiling — that is the "ALAC 900 kbps under a
256 kbps cap" case — while a lossy one is, so a fast 5G link keeps Direct Play. Every decision is
logged once as `[ROUTE] '<id>' → <route> (reason=…, ceiling=…bps, limited=…)`.

Universal Transcoding requests are sent with `static=false`; `static=true` means "serve the file
untouched", which silently defeated the transcode the user asked for.

The probe runs whenever Automatic is in play, on **every** network — not just metered ones — because
iOS reports a throttled 1 Mbps Wi-Fi as unlimited, and that is the case that stalls. Its result is
published to `ServerState.measuredBytesPerSecond`, which feeds back into `NetworkCostPolicy`: a link
measured below `slowBytesPerSecond` (~2 Mbps) counts as **limited**, so a slow Wi-Fi link stops
background caching, prefetch, pre-buffering and cover preloading exactly like cellular does. A
later fast measurement clears it again.

When the engine still re-buffers mid-track (`playing → bufferring`), `PlayerService` counts the
underruns: one is a hiccup, two in one track mean the Automatic pick was too high. It then lowers
`StreamingSettings.adaptiveCeiling` one tier (`.matchStream → .aac256 → .aac128`, never past the
floor) and marks the link slow, so the next resolve is lighter and background work stops. The
ceiling is session-only and is cleared by a fast measurement, never persisted.

Choosing an explicit cellular quality in Settings skips the probe altogether, which is the way to
avoid the ~96 KB it costs.

`AlbumCoverPreloadService` — which otherwise downloads every album's hero cover — parks its pass
while audio is playing on a limited/slow link and resumes when playback stops (bounded at 5
minutes so preparation can still finish).

## LAN discovery

`JellyfinLANDiscoveryService` speaks the official Jellyfin UDP 7359 protocol ("Who is
JellyfinServer?"). iOS refuses a send to `255.255.255.255` unless the app holds Apple's **Multicast
Networking entitlement**, and that refusal used to be reported as "discovery is unavailable" even
after the user granted Local Network access. Discovery now sends the question to the **unicast**
address of every host on each usable IPv4 interface (`probeTargets()` → `hostAddresses(ipv4:netmask:)`,
bounded to `maximumHostScan` per interface) and keeps the broadcast as a best-effort extra: one
accepted datagram is enough to continue listening, so a refused broadcast no longer fails the round.
Only a blanket refusal (`EPERM` / `EACCES` / `ENETUNREACH`) becomes
`JellyfinLANDiscoveryError.permissionDenied`, which the sign-in screen shows with an Open Settings
button instead of a generic error.

`NSLocalNetworkUsageDescription` is required and present; the multicast entitlement is **not**
required by this design.

## Artwork priority and launch preparation

**The playing cover has its own lane.** The player, mini player and
lock screen load through their own session and fetch gate (`playbackPriority`,
`CoverArtView.isPlaybackCover`), so covers on a scrolling page cannot hold them up. New
artwork bytes never use cellular (`ArtworkNetworkPolicy`), playing cover included. When a
full-size original fails for a temporary reason, the resized cover is fetched instead.

**Downloaded cover first.** A downloaded album stores its cover on disk under the id recorded
during library preparation, which is not always the song's own media-file cover id. Every playback
surface resolves through one rule (`AppContainer.playbackCoverId(for:)` — explicit cover id, then
the prepared album cover, then the song id) so the player, mini player and lock screen show the
**downloaded** artwork instead of opening a server request for a different image.
`NowPlayingSnapshot` carries `albumId` and `NowPlayingService` receives a prepared-id provider, so
the lock screen tries the downloaded id before the song's own one. `ArtworkImageCache` keeps its own
order — RAM → tiered disk → plain disk → network — so a downloaded file always wins over a fetch.

**Launch preparation.** `LibraryChangeDetector` compares the media-file count reported by
`getScanStatus` with the count recorded the last time the library was prepared, per server. A
different count means tracks were added or removed. `LibraryPreparationService` rebuilds the local
index, optionally reconciles the entire artwork library when the user enabled that in Storage, then
refreshes catalog-derived caches. An index failure stops the pass without recording the new count,
so a later retry can recover. First sign-in opens the library immediately and starts indexing in the
background; visible covers load on demand. The first server-count observation records a baseline.

### AVPlayer hand-over (why a track change is audible sooner)

The AVPlayer/Spatial path used to stop the outgoing item *first* and then start the incoming one, so the
listener heard silence for however long the server needed to warm up a transcode plus AVPlayer needed to
fill its buffer. Two things changed:

- **The outgoing player stays audible until the incoming one reports `.playing`.** `startEnginePlayback`
  parks it (`outgoingSystemPlayer`) instead of tearing it down, and `handleSystemPlayerTimeControlStatus`
  releases it the moment the new item produces audio. A parked player is also released by
  `pauseEngine`/`tearDownSystemPlayer` (pause/stop must never leave the previous track audible) and by a
  4 s `scheduleOutgoingSystemPlayerFailsafe`, so a stream that never starts cannot leave two tracks
  playing. Its observers are dropped when it is parked, so its end-of-track notification cannot skip the
  queue.
- **`preferredForwardBufferDuration` is 6 s, not 20 s** for remote streams: 20 s of a ~400 kbps
  transcode is ~1 MB, i.e. seconds of buffering before the first frame on a ~200 KB/s link.
  `automaticallyWaitsToMinimizeStalling` and the underrun adaptation remain the safety net.

`[TRANSITION-TIMING]` therefore logs three points: `resolve finished` (network + route decision),
`hand-over completed` (engine handed the URL) and `audio started … after the request` (what the listener
actually waits for).

## Stream quality: who decides

`Automatic` quality has two independent levers, and keeping them apart is what stops a healthy Wi-Fi
link from playing a lossy transcoded stream:

| Lever | Decided by | Effect |
|---|---|---|
| Cellular vs Wi-Fi **quality policy** | `isExpensive`/`isNetworkConstrained` only (metered, hotspot, Low Data Mode) | picks `cellularFormat` (default AAC 128) vs `wifiFormat` (Automatic) |
| **Adaptive ceiling** for Automatic | the ceiling learned from playback stalls (`AdaptiveQualityPolicy`; no active probe) | caps the stream only when the file itself does not fit the link |

A *measured-slow* link must never switch the quality policy: it is a throughput signal, so it may only
lower the ceiling. `MediaResolver` reads `serverState.isLimitedNetwork` for background-transfer gating,
but passes `isExpensive || isNetworkConstrained` as `isLimitedNetwork:` to the quality policy.

Details that matter:

- **The probe measures the body window, not the request.** Time to first byte (server latency, a
  transcode starting up) used to be counted as transfer time, which reported a healthy link as
  ~96 KB/s and capped Automatic to a 397 kbps transcode. A sample below 24 KB or with no measurable
  window now reports "unknown" instead of a rate, so Automatic stays as configured; a link that really
  cannot keep up still steps down through the underrun path.
- **Headroom**: 50 % of the measurement on a limited (metered/constrained) link, 80 % on an unmetered
  one — 2× headroom on Wi-Fi is what turned a ~1.7 Mbps measurement into a sub-lossless cap.
- **No ceiling when the file fits**: `streamingCeilingKbps` returns `nil` for Automatic when the
  source bitrate fits the measurement, so the server answers Direct Play instead of transcoding to a
  bitrate that merely sits under the measurement (`MaxStreamingBitrate` is what Jellyfin answers
  PlaybackInfo against).
- `[QUALITY]` logs one line per resolve with configured/source/measured/metered → format/ceiling, so
  "why is this lossy?" is answerable from a device log.

## Reachability: device route vs. server answer

`ServerState.isOnline` (from `NetworkMonitor`/`NWPathMonitor`) only says the device has a route. A
Wi-Fi link whose upstream is down still reports satisfied, and a server that is restarting answers
nothing while the device is perfectly connected. `ServerReachabilityMonitor` owns the second question:

| | |
|---|---|
| `ServerState.isServerReachable` | False when the active server does not answer |
| Probe | `ServerService.testConnection()` — one bounded `ping`, no retries |
| While reachable | one check every 60 s |
| While unreachable | retries after 3, 6, 12, 24, then 30 s |
| No device route | `isOnline == false` flips it immediately, no ping wasted |
| Foreground / "Try Again" | `checkNow()` |

Which surfaces read it:

- **Home, Discover, Recently Added, Artists, Albums, Favorites, Playlists** show
  `ServerUnreachableView` instead of their content (`MainTabView.reachabilityGated`).
- **Library, Downloads and Search are never gated**: they read the local index and the download
  store. Search uses bounded pages from the local index while it is healthy. If index creation fails,
  an online search falls back to the server; offline search shows an error with a rebuild action.
- **Playback** keeps working from downloads/cache, and `LumaApp` re-runs
  `playerService.handleNetworkRestored()` on both `isOnline` **and** `isServerReachable` transitions.

## Track hand-over invariant

`play()` flips `state.currentTrack`, `duration`, `position` and `isSeekable` to the incoming track
*before* resolving its source, and sets `isTrackTransitionPending`. While that flag is set the
progress ticker keeps running (it also drives scrobbling, prefetch and fade-out) but must not:

- write the outgoing engine's clock into `state.position` (`startProgressTimer`), or
- publish that clock to the lock screen (`periodicNowPlayingPush(elapsed:)`).

Resolving can wait on the network, so violating either rule showed the *previous* track's progress
under the new track's title for as long as the hand-over took. `[TRANSITION-TIMING]` logs report the
resolve time and the total hand-over time per skip; the throughput sample that `MediaResolver` takes
for Automatic quality runs inline only on the first resolve of a session — later tracks use the
cached rate and refresh it in the background, so a skip never waits on a measurement.

**A play request for the track that is already playing is ignored.** `play(tracks:startIndex:)` returns
early when the queue is unchanged, the scrubber is past 2 s and playback is `.playing`/`.loading`; the
early return logs the caller from `Thread.callStackSymbols` so a future duplicate can be traced. Without
that guard a re-issued request (a re-mounted list, a re-sent tap, a queue re-sync) tore the engine down
and restarted the song at 0:00 mid-track. Legitimate restarts are unaffected: they either carry a
different queue, start from the beginning of the track, or run through `resume()`/`skipToNext()`.

## Cover identity on playback surfaces

Every playback surface (full player, mini player, lyrics header, lock screen, theme colour) resolves
its artwork through `AppContainer.playbackCoverId(for:)`, in this order:

1. `explicitCoverArtId` — a manually chosen cover,
2. the id the album was **prepared** under (`AlbumCoverPreloadService.preparedCoverArtId(forAlbumId:)`)
   — that is the `{id}@hero` / `{id}@thumb` file a download or the library cover preload wrote to disk,
3. `effectiveCoverArtId` — the song's own media-file cover.

The bare song id is never used as a cover id: `getCoverArt?id=<songId>` is a different request from the
one the cache and the preloader use, so it could only ever miss the cover already on disk and re-fetch
it from the server.


## Platform support: iPhone and iPad

This repository targets **iOS/iPadOS**, plus a watchOS companion embedded in the
iPhone app (see *Apple Watch companion*). The iOS targets use
`SUPPORTED_PLATFORMS = "iphoneos iphonesimulator"`. The separate **Luma-Mac** project owns the macOS UI and is
not built by this project.

The app is universal (`TARGETED_DEVICE_FAMILY = "1,2"`, `UIRequiresFullScreen = NO`) with all
four iPad orientations, so iPadOS multitasking — Split View, Slide Over, Stage Manager — is allowed and
the app must stay correct at any column width.

`LumaWideLayout` is the single place that decides which layout family applies:

| Surface | Rule |
|---|---|
| Detail / album / playlist | `usesDesktopDetail(horizontalSizeClass:)` — iPad regular width uses the sidebar layout; iPhone uses the compact stack |
| Full player chrome | `usesWidePlayerLayout(horizontalSizeClass:verticalSizeClass:)` — iPad regular width *or* iPhone landscape |
| Content column | `lumaContentWidth(.readable)` caps dense text at 640–1080 pt on iPad regular width |

Two rules that matter on iPad specifically:

- **Never derive layout from `UIScreen.main.bounds`.** On iPad that is the *device* width, not this
  view's width: in Split View a 1300 pt screen can hold a 320 pt column. Seed a first-frame value with a
  constant and correct it from the container's geometry on the first layout pass
  (`AlbumDetailView.heroHeight`), or cap the fallback (`LyricWordKaraokeLine`).
- **Live Activities have no Dynamic Island on iPad**, so the Lock Screen presentation is the one users
  see there. `LibraryPreparationLiveActivity` supplies both, and the artwork is re-rendered at
  presentation size for either.


A preparation pass (index rebuild + album artwork + cache invalidation) publishes one
`LibraryPreparationProgress` value; the in-app screen and the Live Activity render that same value
instead of each reaching into the index and cover services.

`LibraryPreparationLiveActivityController` (iOS only) starts an ActivityKit activity when a pass
begins — which is exactly when `LibraryPreparationView` goes on screen, satisfying Apple's
"a task the user is actively tracking" rule — updates it as progress moves (coalesced to one push
per 1.5 s, since ActivityKit budgets updates), and ends it on completion or failure. **Phase titles
are localized by the app** and travel inside `ContentState`: the widget extension has no string
catalogue of its own. The lock screen shows the cover currently being prepared via
`SharedWidgetData.image(forCoverArtId:)`, which reads `{id}.jpg` from the app-group `CoverArt`
directory. The app's own cache is a *different* store — `{id}@hero` inside the app container, which
the extension cannot read — so the pass bridges the cover it is about to display through
`WidgetSyncService.bridgeCoverArt`, and only while an activity is actually on screen.

Wiring requirements, easy to miss:

| Piece | Where |
|---|---|
| `NSSupportsLiveActivities` + `…FrequentUpdates` | `Luma-Info.plist` (app target) |
| `ActivityConfiguration` | `LumaWidgets/LibraryPreparation/`, registered in `LumaWidgetsBundle` |
| Shared attributes visible to the extension | `Luma/Shared/LibraryPreparationActivity.swift` — the app folder is a synchronized group, but the extension needs an explicit entry in `PBXFileSystemSynchronizedBuildFileExceptionSet` in `project.pbxproj` |

**Background continuation.** `BGProcessingTask` `app.luma.library.preparation` is registered in
`LumaApp` and submitted when a pass starts (`requestBackgroundContinuation` injected into
`LibraryPreparationService`). iOS decides when such a window runs — typically charging and idle — and
can expire it at any time, so this is *"resumes when allowed"*, not "always running in the
background". That is safe because the pass is resumable: every cover checks the disk first, so an
expired window loses no work and the next one continues from there. `BGTaskSchedulerPermittedIdentifiers`
lists the identifier.

Two ActivityKit rules that shape the code (both from Apple's `Activity.request` reference):

- **An activity can only be *started* while the app is in the foreground.** A background pass can only
  *update* an activity that already exists, so `isAppActive` (injected from `AppContainer`, keeping
  UIKit out of the Services layer) gates `Activity.request` and the attempt is logged instead of
  throwing.
- **Artwork larger than the presentation can prevent the activity from starting**, so the extension
  re-renders the cover at display size (`activityCoverImage`). The bridged covers are 600×600, which
  is larger than a 52 pt lock-screen thumbnail.

`reconcileOnLaunch()` ends activities left over from a previous run, which Apple asks apps to do
because the system can stop the app while an activity is live.

**Triggers.** A pass starts from three places, and the reporting lives in the pass itself so all of
them are followed identically:

| Trigger | Why |
|---|---|
| Launch-time change check (`RootView`) | The server reports a different file count than last time |
| Completed manual scan (`AccountSettingsView.startScan`) | The user just said "I added music", so waiting for the next launch would leave the index and artwork stale |
| `AlbumCoverPreloadService` cover pass | Onboarding's first download, a launch resuming one that was interrupted, and the manual download in storage settings |

The cover pass reports through `LibraryPreparationService.receiveExternalProgress`, so the Live
Activity, the localized phase title and the app-group artwork bridge stay in one place. A relaunch
whose previous cover pass did not finish (`snapshotStore.finishedFullPass == false`) re-runs it and
the preparation screen comes back with cover counts, because the launch reconcile already treats an
unfinished pass as a full pass. `prepareIfLibraryChanged` waits for a cover pass instead of skipping,
so a resume can never leave the index stale.

**An interrupted cover pass resumes; it does not restart.** The hero file on disk is the pass's
record of progress, so the batch loop queues only the covers that are missing
(`ArtworkImageCache.hasPreparedHeroCover` → `DownloadService.hasLocalCoverArt`, a filesystem probe)
and counts only those, which makes the progress bar, the `n / m` on the screen and the Live Activity
all describe the work that is actually left. The authoritative gate is unchanged:
`downloadOriginalAndCacheAsHero` still returns early when a hero file exists, so nothing can be
fetched twice even if the probe is wrong. When *nothing* is missing the pass reports no start at all,
so a no-op resume cannot put a Live Activity or the preparation screen in front of the user. The
probe matches the `{id}@hero` filename only; a cover stored under an older media-identity id is
queued conservatively, then satisfied from disk by the authoritative check.

The app is built as iOS/iPadOS only, so the ActivityKit path is always
compiled and verified by an iOS build. The app, widget and test sources carry
no `#if os(macOS)` branches; macOS code belongs to the separate Luma-Mac project.

## Apple Watch companion

`LumaWatch` (`com.….watchkitapp`, watchOS 11+) is copied into `Luma.app/Watch`,
so installing the iPhone app offers it to the paired watch. While the iPhone is
in reach it plays the audio and answers every request. The watch can also play by
itself, streamed or saved, and browse the library without the iPhone. It never
receives the password: it keeps a salted token in its Keychain.

| Side | Code | Role |
|---|---|---|
| Both | `Luma/Shared/Watch/WatchLink.swift` | Request, reply and state types. Compiled into both targets through a membership exception in `project.pbxproj`, with `RepeatMode.swift` and `MusicPlaceholderArtwork.swift` |
| iPhone | `Services/Watch/WatchRemoteHandler` | Turns a request into `PlayerService`, `LibraryService`, `RadioService` and favorites calls. Holds no playback state |
| iPhone | `Services/Watch/PhoneWatchConnection` | `WCSession` delegate, owned and activated by `LumaAppDelegate`; `AppContainer.connectWatch` attaches the services. Pushes the state when `PlayerState`, favorites or the audio route change, never for elapsed time alone |
| iPhone | `App/AppContainer+Watch` | Wiring, the cover JPEG (UIKit stays out of `Services`) and the output route's name |
| Watch | `LumaWatch/Model`, `LumaWatch/Views` | `WatchStore` mirrors the last report; screens follow Music and Now Playing on Apple Watch |
| Watch | `Model/StandaloneTransport`, `Model/WatchServer` | Asks the iPhone first and the music server when the iPhone is out of reach |
| Watch | `Model/WatchPlayer`, `Model/WatchDownloads` | `AVQueuePlayer` on a long-form audio session; background downloads for offline play |
| Both | `Shared/Watch/WatchStreamSigner`, `WatchLocalQueue`, `WatchDownloadIndex` | Stream addresses, the watch queue and what is saved, as pure types the iPhone test bundle covers |

- **Screens.** Music's Home (recently played and added albums), Radio, Library
  and Search. Now Playing is the system's `NowPlayingView`, which shows the cover,
  transport and crown volume and talks to the iPhone's remote command center, not
  to `WatchLink`. It takes the crown only when it appears, so the screen makes it
  anew after a sheet closes. Its AirPlay button opens a sheet in Now Playing's
  order: the device, Up Next, add to a playlist, share, favorite, the artist and
  the album, then "play similar" and suggestions; or Play when nothing is loaded,
  which restores the last session. The device row lists the watch and the iPhone
  and moves playback between them; the iPhone's route is shown only. An album
  plays as soon as it is chosen; Go to Album, playlists and Favorites show songs.
- **Playlists and links** are made by the iPhone (`addToPlaylist`, `shareLink`),
  the link with its sharing settings. Neither works out of the iPhone's reach.
- **Live radio** replaces `currentTrack` with `currentRadio`, so the reported
  state is built from the station and a state request must not restore the last
  session while one plays.
- **Album and artist pages.** `DetailPages` frames both. The iPhone sorts an artist's
  releases with `ArtistAlbumCategorizer`; the watch on its own goes by the server's
  release types. Top songs and similar artists are asked for after the page, because
  a server may fetch them elsewhere. `star`, `shareLink` and `addToPlaylist` take a
  `WatchSubject`, so they work on something that is not playing.
- **Payload limit.** A WatchConnectivity message holds about 64 KB, so lists
  arrive in pages of `WatchLink.pageSize` and covers are re-encoded below
  `maximumArtworkBytes`.
- **Progress.** The watch advances `position` from `sampledAt`; no message is sent
  for elapsed time.
- **Stale rows.** A queue or track row is sent back with its song id, and the
  iPhone refuses it when the list has changed; the watch then reloads its lists.
  `queueRevision` in the state reloads Up Next after edits on the iPhone.
- **Cold launch.** A watch request can launch the iPhone app in the background.
  The session is active from `didFinishLaunching`; a request waits for the
  container and the same boot gate as Siri, answers `notReady` if neither
  arrives, and restores the last session before a transport command. Whether a
  scene-less launch builds the container has not been verified on a device.
- **Simulator.** `--luma-watch-demo` (Debug only) runs the watch app against a
  made-up phone; add `--luma-watch-screen home|library|radio|nowPlaying|options|album|artist|upNext|playlists|tracks`.

- **Playing on the watch.** The iPhone pauses and hands over its queue and
  elapsed time, and takes them back on request. A newer command drops the
  stream reply of an older one.
- **Downloads** are filed under the account they came from (a hash of the server
  URL and user name). Other accounts' files stay on disk but are hidden. A
  500 MB reserve is kept free.
- **Accounts without a password token** (Quick Connect, API key) work only
  while the iPhone is in reach; the watch deletes any ticket it held.

Not included: complications, and live radio on the watch itself.

## Settings

`SettingsView` is the in-app hub (계정 / 재생 / 콘텐츠 / 앱), with detail screens in
`Luma/Views/Settings/Screens`. Preferences live in `ObservableState` objects
that persist to `UserDefaults` (`luma.streaming.*`, `luma.cache.format`, …);
credentials live only in the Keychain. Retired preference values are migrated on
launch (`CacheFormat.migrateLegacyStoredValues`) instead of being silently dropped.

The system Settings bundle was removed in v1.1: its rows duplicated the in-app
screen, drifted from it, and the bundle was already excluded from the target.

## Localization

User-facing strings go through `Localizable.xcstrings` and `AppUILanguage`, which
resolves a locale-specific bundle at runtime so language changes apply without a
relaunch. Count strings use `LumaCountLabel` rather than English pluralisation
(`"3 songs"` + `"s"` breaks Korean). `LumaTests/System/AppLocalizationTests.swift`
guards coverage and formatting.

## Platform surfaces

| Surface | Location | Notes |
|---------|----------|-------|
| iOS/iPadOS app | `Luma/Views/Platform/iOS` | Full player, lyrics surface, share sheet |
| macOS | **Luma-Mac (separate project)** | Not built or tested in this repository |
| Widgets | `LumaWidgets` | Shares `Luma/Shared/SharedNowPlayingState.swift` |
| App Intents / Siri | `Luma/Siri` | Entities, intents, mappings, `SiriBridge` |
| Now Playing (iOS 27) | `Luma/Services/Playback/LumaMediaSessionController.swift` | `MediaSessionRepresentable` bridge |

## Testing

`LumaTests` uses Swift Testing (`@Test` / `#expect`), one suite per concern (see
`docs/TESTING.md` for the unit and device tiers), and
runs on an **iOS Simulator** destination (see `.github/workflows/ci.yml`):

```sh
SIMULATOR_UDID="$(xcrun simctl list devices available | awk -F '[()]' '/iPhone/ {print $2; exit}')"
xcodebuild test -project Luma.xcodeproj -scheme LumaTests \
  -destination "platform=iOS Simulator,id=${SIMULATOR_UDID}" \
  CODE_SIGNING_ALLOWED=NO
```

`LumaUITests` covers the shell and the authenticated listening journey;
behavioural coverage is expected at the unit level, where the seams (protocols
+ pure classifiers) make it cheap.

---

## Battery, thermal and performance budget

Every adaptive decision funnels through one value:
`LumaPerformance` (lock-free façade) → `PerformanceBudget` → `PerformanceGovernor`.

- **`PerformanceGovernor`** (`Luma/Utilities/Diagnostics/PerformanceGovernor.swift`, MainActor,
  `@Observable`) is the only type that reads system state: thermal state, Low Power Mode, memory
  warnings, the Reduce Motion setting, and the scene phase pushed from `LumaApp`. It latches
  thermal **recovery** through `ThermalHysteresis` — degrade instantly, restore only after 20 s of
  a cool device — so a phone sitting on a thermal boundary cannot flap the UI between animated and
  flat every few seconds.
- **`PerformanceBudget`** is a pure `Sendable` value. `PerformanceBudget.make(...)` takes six
  scalars and derives every knob: decorative motion, beat visuals, Liquid Glass chrome, heavy
  artwork analysis, prefetch batch size + pacing, mesh frame interval, beat publish interval, and
  lyrics tick rate. Because it is pure, the whole policy is unit-tested
  (`LumaTests/System/PerformanceBudgetTests.swift`).
- **Readers**: views read `governor.budget` inside `body` (Observation re-renders them on change);
  services, view models and the **audio render thread** read the statics on `LumaPerformance`
  (one atomic byte holds all six policy inputs; no lock, actor hop, or `ProcessInfo`
  call per frame or per buffer).

| Signal | Chrome | Beat visuals | Artwork analysis | Bulk prefetch | Lyrics tick |
|---|---|---|---|---|---|
| cool, foreground, full power | animated | live | on | batches of 3 | 60 Hz / 30 Hz |
| `fair` thermal | animated | live | on | batches of 2 | 60 Hz / 30 Hz |
| Low Power / `serious` / `critical` | static | off | deferred (memoized colour) | 1 at a time, 2 s apart | 30 Hz / 20 Hz |
| backgrounded / memory warning | static | off | deferred | 1 at a time, padded | n/a |

One knob is deliberately **not** tied to Low Power Mode, because it is a playback behaviour rather
than polish: `allowsGaplessPrebuffer` (gapless, see above). Silence between tracks is not something
a listener trades away to save power, and an armed bridge normally reads an already-cached file;
only `critical` thermal pressure, memory pressure or a backgrounded app defer it.

Rules for new code:

1. Do not read `ProcessInfo` / `UIAccessibility` for throttling decisions in a view, view model or
   service. Add a knob to `PerformanceBudget` (with a test) so the policy stays in one place.
2. Degrade, don't break: when expensive work is skipped the UI falls back to a cached or cheap
   value (memoized colour, static gradient), never to an empty screen.
3. No `TEMP` kill switches. A feature that costs too much is throttled by the budget, it is not
   deleted from the product.

Verify on a device with Console.app (`subsystem: app.luma.performance`): every budget change
logs one line, e.g. `thermal=serious lowPower=false active=false motion=false beat=false glass=false`.

---

## Known debt

### Explicit transport and seek states

`PlaybackState.loading` means initial acquisition only. `buffering` means the current
track is waiting for data, and `recovering` means it is being reopened at its saved
position. All three retain play intent and a cancellable pending control. Engine
waiting/confirmation and resume rules live in `PlaybackState`, shared by both engines;
late engine notifications cannot turn a user pause into playback. Advancing media time
also confirms waiting phases. Waiting finalizes the listening segment; confirmation
starts a new segment, so buffer waits are excluded from listening time.

`PlaybackSeekState` owns a target and deadline together. Reconciliation either waits,
lands, or expires, clearing the whole operation atomically. Seeking remains separate
from transport because a paused track may be scrubbed without resuming it. EOF and
recovery gates consult this operation instead of independently maintained target and
deadline variables. Engine generations, restore information and gapless ownership remain
actor-owned; this change does not yet introduce separate transition/session coordinators.

### Playback state ownership after the first file decomposition

`PlayerService.swift` holds stored state and dependency wiring. Its actor extensions
cover engine, gapless, transition and iOS audio-session responsibilities.
`GaplessBridgeState` and `SystemPlaybackState` group bridge flags and the AVPlayer
handover/recovery generation, so their reset and invalidation rules are explicit. The actor still
owns these values; the move preserves execution order and generation guards.
`PlaybackListeningSession` owns occurrence identity, audible segments, elapsed listening
time and the scrobble threshold. `PlayerService` retains the publication checks and I/O.
Cross-file members are now module-internal, while file-local helpers remain private. This is an
explicit intermediate tradeoff: smaller responsibility files do not remove shared mutable state or
make the two playback engines interchangeable.

See the refactor notes for the file map, search paging changes and
validation. `AVPlayerPlaybackEngine` now owns native transport, next-item preparation, observations,
seek fencing and stall monitoring. Common transport uses `PlaybackEngine`; the AudioStreaming delegate
lives on its own subprotocol. Generation-tagged native events return to PlayerService for queue and
quality policy. The four collaborators below are extracted; transitions and interruptions still need
device verification.

The intended decomposition is by **state ownership**, not by line count:

| Target collaborator | Takes over | Needs from PlayerService |
|---------------------|-----------|--------------------------|
| `CrossfadePrefetcher` (extracted 2026-12-15) | background copy of the next song: request flag, in-flight task, generation fence, transfer session, scheduling and network-cost rules | which song to copy, the resolved source, the cache write |
| `PlaybackSessionStore` (extracted 2026-12-15) | checkpoint identity and validity, the 30 s timer, loading, and the rules for the restored queue. Installing it into the player is a transport command and stays in the actor, as does `pendingRestoreInfo`, which every seek and recovery path shares | queue, position, account |
| `NowPlayingPusher` (extracted 2026-12-15) | push validity (epoch), the resolved ISRC with its Music Haptics and prefetch tasks, the artwork-preload retry flag, and the one place that builds a finite track's `NowPlayingSnapshot` | player state, the now-playing service, the ISRC lookups |
| `AudioRouteCoordinator` (extracted 2026-12-15) | `AVAudioSession` configuration and retry, the requested sample rate, the five system observers, and `AudioInterruptionState`, the pure rules for calls, screenshots and lost outputs. Migrating between engines stays in the actor | transport intent, engine selection |

`CrossfadePrefetcher` replaces the planned `CrossfadeEngine`. The actor no longer holds fade tasks or a
volume ramp: the overlap and its equal-power curve live in AudioStreaming (`PCMTransition`), so the prefetch
was the only crossfade state left to move. It is a class owned by the actor, not an actor, because
`cancelGaplessBridge()` has to cancel it without a suspension point.

The other three follow the same shape: a plain class or struct that the actor owns, with state and
synchronous rules only. Every `await` stays in `PlayerService`, so no extraction added a suspension point.

Each extraction is one commit: introduce the collaborator, move
the section, keep `PlayerServiceProtocol` unchanged, and verify on a device
(gapless transition, crossfade, interruption, session restore, Dolby playback)
before merging. The first seam is already taken: `AudioStreamingDelegate` moved to
`Luma/Services/Playback/AudioStreamingDelegate.swift`, because it is the only
type in the file with zero access to actor-private state.
