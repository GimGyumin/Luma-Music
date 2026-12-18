// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import WatchConnectivity

/// The watch's route to the iPhone.
@MainActor
protocol WatchTransport: AnyObject {
    /// Called with every state the iPhone pushes.
    var onState: ((WatchState) -> Void)? { get set }
    /// Called when the iPhone comes into or goes out of reach.
    var onReachabilityChange: ((Bool) -> Void)? { get set }
    /// Called when the iPhone asks the watch to save a collection.
    var onDownloadOrder: ((WatchDownloadOrder) -> Void)? { get set }
    func activate()
    func send(_ request: WatchRequest) async throws -> WatchReply
    /// Renews what lets the watch reach the server on its own.
    func refreshAccount() async
    /// The account last learnt of: nil while unknown, empty once signed out.
    var library: String? { get }
}

extension WatchTransport {
    func refreshAccount() async {}
    var library: String? { nil }
}

/// The iPhone could not be reached.
struct WatchUnreachableError: Error {}

@MainActor
final class PhoneConnection: NSObject, WatchTransport {
    var onState: ((WatchState) -> Void)?
    var onReachabilityChange: ((Bool) -> Void)?
    var onDownloadOrder: ((WatchDownloadOrder) -> Void)?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ request: WatchRequest) async throws -> WatchReply {
        // The first screen asks for state while the session is still activating.
        for _ in 0..<30 where WCSession.default.activationState != .activated {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard WCSession.default.activationState == .activated else { throw WatchUnreachableError() }
        let data = try await Self.exchange(try WatchLink.encode(request))
        return try WatchLink.decode(WatchReply.self, from: data)
    }

    /// Nonisolated so the reply handlers, which run on a WatchConnectivity queue, are not
    /// treated as main-actor closures.
    private nonisolated static func exchange(_ data: Data) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            WCSession.default.sendMessageData(data) { reply in
                continuation.resume(returning: reply)
            } errorHandler: { _ in
                continuation.resume(throwing: WatchUnreachableError())
            }
        }
    }

    private nonisolated static func state(in message: [String: Any]) -> WatchState? {
        guard let data = message[WatchLink.stateKey] as? Data else { return nil }
        return try? WatchLink.decode(WatchState.self, from: data)
    }
}

extension PhoneConnection: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        // The context holds the last state the iPhone sent, even while this app was not running.
        let state = Self.state(in: session.receivedApplicationContext)
        let reachable = session.isReachable
        Task { @MainActor in
            if let state { onState?(state) }
            onReachabilityChange?(reachable)
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in onReachabilityChange?(reachable) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let state = Self.state(in: applicationContext) else { return }
        Task { @MainActor in onState?(state) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let data = userInfo[WatchLink.downloadKey] as? Data,
              let order = try? WatchLink.decode(WatchDownloadOrder.self, from: data) else { return }
        Task { @MainActor in onDownloadOrder?(order) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let state = Self.state(in: message) else { return }
        Task { @MainActor in onState?(state) }
    }
}
