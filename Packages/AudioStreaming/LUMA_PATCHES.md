# Luma dependency repair

Vendored from the resolved AudioStreaming 1.4.5 revision
`e28a74b7b8632fc14312b7a79dcd82fa302779af` (MIT, see LICENSE).
Source, codec bridge and upstream tests are retained. No generated binaries are checked in.

RemoteAudioSource: reject a nonmatching response to a nonzero byte
range before decoding, never retry an unseekable response from byte zero after
delivering bytes, bound reconnect attempts, cancel the probe on close and fence
late response callbacks. Retry/network callbacks execute on the source queue.
Luma handles the propagated error with its bounded seek-before-play recovery.

AudioPlayer / AudioRendererContext: stop the hardware output before stopping/resetting
its manual render graph, and also on deinitialization; disconnect the output callback.
The context now frees its own buffers when its last render owner releases it instead
of AudioPlayer freeing them while a retained processor can still render. An existing
Luma GaplessContinuityTests engine replacement test crashed on iPhone and macOS
before this fix (garbage mNumberBuffers / audio IO thread). It passes after the fix.
Gapless remains enabled; both native and AudioStreaming transition tests are retained.

RemoteContinuityTests reproduces duplicate prefix delivery in the original source
(three failing tests / seven assertions) and verifies a valid range still works.
Run `swift test --package-path Packages/AudioStreaming --filter RemoteContinuityTests`.

Build hygiene: the vendored copy also had two C narrowing conversions
(`VorbisFileBridge.c` `sample_rate`/`ov_seekable`) and three unused-value
warnings in `OggVorbisStreamProcessor.swift`. Luma's CI fails a build that
emits any warning, so those were made explicit (`(int)` casts, `let`, removed
unused bindings). No behaviour changes.

Keep these checks when updating upstream; remove the local patch only after the
upstream implementation passes them. This local package makes the repair survive
clean checkouts and package cache resets.

RemoteAudioSource: the two-attempt continuation bound now resets after 256 KB of
new audio, so a second network switch late in a long song can also continue from
its byte offset. Drops without that much progress stay bounded.

RemoteAudioSource / RemoteMp4Restructure: unregister finished streams. The probe
(`bytes=0-1`) request is now removed from `NetworkingClient` when its response
arrives and on close, instead of staying in the client's task map for the life of the
player (one per open or reconnect from byte zero). `close()` also stops the MP4 scan
stream, which previously kept downloading a skipped track in the background because the
session finishes rather than cancels its tasks. When the server cannot seek a
moov-after-mdat file, the scan stream is now stopped before the failure is reported,
instead of streaming on and reporting the same failure for every later chunk. The
restructure state used by `seekAdjusted(offset:)` is left untouched on close.

RemoteAudioSource: the network path monitor starts on the first open instead of in
`init`. A source created for a queued gapless entry that is never opened no longer
registers an `NWPathMonitor` and wakes on every path change. The monitor still runs
until the source is released (it cannot be restarted after `cancel()`).

Mp4Restructure: a moov-after-mdat file is recognised from the mdat atom's header. The
header gives the atom's size, so the moov's offset is known at once; the check used to
wait until the whole mdat (the entire audio payload) had been buffered in memory before
asking for the moov. Files whose mdat size runs to end of file (size 0) still wait, as
before.

MP4EditList / AudioFileStreamProcessor (2026-12-14): a local AAC MP4 whose
AudioFileStream gives no packet table (no `iTunSMPB`; FFmpeg writes only the
`moov/trak/edts/elst` edit list) now takes its priming and remainder from the
edit list, so the audible PCM window trims the encoder priming as it does for
iTunSMPB files. Only a single non-empty edit is used, total trim is capped at
10% of the track, and the fallback is never used when a packet table exists, so
a file carrying both is not trimmed twice (TN2258, QuickTime appendix G).
`FileAudioSource.fileURL` and `AudioEntry.localFileURL` expose the local path.

AudioPlayerRenderProcessor / PCMTransition (2026-12-19): `PCMTransition.outgoingTrim`
(0–8 s) ends the outgoing entry early. The overlap is anchored to the last frame less the
trim, the trimmed frames are released from the ring with the hand-over and count as
played, so the entry finishes normally. `applyAnalyzedTransition` needs `duration +
outgoingTrim` of audio left. `PCMTransition.outgoingSweep` replaces the bass handover with a
one-pole high-pass on the outgoing track whose coefficient depends only on the frame
position, so the output does not depend on the block size. As with the bass handover, the
peak look-ahead starts from the current filter state and is an estimate. Tests:
`RenderedCrossfadeTests.testTrimmedOutgoingTailIsNeverHeard`,
`PCMOverlapTests.testOutgoingSweepThinsOnlyTheOutgoingTrack`.
