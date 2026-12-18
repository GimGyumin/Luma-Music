// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import AVFoundation
import Foundation
import Observation
import OSLog
import WatchConnectivity

/// The iPhone end of the watch link: answers requests through `WatchRemoteHandler` and pushes
/// what is playing whenever it changes. Inert on iPad and when no watch is paired.
///
/// The app delegate activates it at launch, because a watch message can start the app without
/// showing any scene; the services are attached once the container exists.
@MainActor
final class PhoneWatchConnection: NSObject, WatchDownloadRequesting {
    private var handler: WatchRemoteHandler?
    private var playerState: PlayerState?
    private let attachment = BootReadiness()
    private var pushTask: Task<Void, Never>?
    private var lastPushed: WatchNowPlaying?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func attach(handler: WatchRemoteHandler, playerState: PlayerState) {
        guard self.handler == nil else { return }
        self.handler = handler
        self.playerState = playerState
        attachment.markReady()
        for name in [Notification.Name.lumaFavoritesChanged, AVAudioSession.routeChangeNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(reportedStateChanged), name: name, object: nil)
        }
        observe()
        pushAfresh()
    }

    /// Route changes are posted off the main thread.
    @objc private nonisolated func reportedStateChanged() {
        Task { @MainActor in self.schedulePush() }
    }

    /// Re-arms after every change; `position` is left out because the watch advances it itself.
    private func observe() {
        guard let playerState else { return }
        withObservationTracking {
            _ = playerState.currentTrack
            _ = playerState.currentRadio
            _ = playerState.playbackState
            _ = playerState.isShuffled
            _ = playerState.repeatMode
            _ = playerState.duration
            _ = playerState.pendingSeekPosition
            _ = playerState.trackRestartRevision
            _ = playerState.queueRevision
        } onChange: { [weak self] in
            // Unwrapped here so the task captures a constant, not the weak variable.
            guard let self else { return }
            Task { @MainActor in
                self.schedulePush()
                self.observe()
            }
        }
    }

    /// A track change updates several properties in a row; send them as one message.
    private func schedulePush() {
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.push()
        }
    }

    var canSaveToWatch: Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        return session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
    }

    /// Queued by the system, so it arrives even if the watch app is closed or out of reach.
    func saveToWatch(_ order: WatchDownloadOrder) {
        guard canSaveToWatch, let data = try? WatchLink.encode(order) else { return }
        WCSession.default.transferUserInfo([WatchLink.downloadKey: data])
    }

    private func push() {
        let session = WCSession.default
        guard let handler, session.activationState == .activated, session.isPaired,
              session.isWatchAppInstalled else { return }
        let state = handler.state()
        if let playing = state.nowPlaying {
            if let lastPushed, playing.isSameReport(as: lastPushed) { return }
        } else if lastPushed == nil {
            // Right after a launch the session is not restored yet; an empty state would
            // replace the song the watch still remembers.
            return
        }
        lastPushed = state.nowPlaying
        do {
            let message: [String: Any] = [WatchLink.stateKey: try WatchLink.encode(state)]
            // The context survives until the watch app next runs; the message arrives at once
            // when it is already on screen.
            try session.updateApplicationContext(message)
            if session.isReachable {
                session.sendMessage(message, replyHandler: nil, errorHandler: nil)
            }
        } catch {
            lastPushed = nil
            Logger.watch.error("[WATCH] state push failed: \(error.logSummary, privacy: .public)")
        }
    }

    private func answer(_ data: Data) async -> Data {
        await attachment.wait(timeout: .seconds(10))
        let reply: WatchReply
        if let handler {
            do {
                reply = await handler.reply(to: try WatchLink.decode(WatchRequest.self, from: data))
            } catch {
                // A watch app newer than this build can send a request it does not know.
                reply = .failure(.unavailable)
            }
        } else {
            reply = .failure(.notReady)
        }
        return (try? WatchLink.encode(reply)) ?? Data()
    }

    /// Forgets the last push so a watch that has just appeared receives the current state.
    private func pushAfresh() {
        lastPushed = nil
        schedulePush()
    }
}

extension PhoneWatchConnection: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        if let error {
            Logger.watch.error("[WATCH] activation failed: \(error.logSummary, privacy: .public)")
            return
        }
        Task { @MainActor in pushAfresh() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The person switched to another watch.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in pushAfresh() }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveMessageData messageData: Data,
        replyHandler: @escaping (Data) -> Void
    ) {
        // WatchConnectivity allows the reply from any thread.
        nonisolated(unsafe) let reply = replyHandler
        Task { @MainActor in reply(await answer(messageData)) }
    }
}
