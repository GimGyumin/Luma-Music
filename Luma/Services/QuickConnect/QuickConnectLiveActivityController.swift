// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

import ActivityKit

/// Why a Quick Connect code cannot be shown as a Live Activity.
nonisolated enum QuickConnectLiveActivityProblem: Equatable, Sendable {
    /// Luma runs inside another app (such as LiveContainer), so iOS never
    /// registers Luma's widget extension.
    case hostedInAnotherApp
    case turnedOff
    case couldNotStart

    var messageKey: String.LocalizationValue {
        switch self {
        case .hostedInAnotherApp:
            return "Live Activities aren’t available when Luma runs inside another app. To see the code on the Lock Screen, install Luma directly."
        case .turnedOff:
            return "Live Activities are turned off. To see the code on the Lock Screen, turn them on in Settings."
        case .couldNotStart:
            return "The Live Activity couldn’t be started."
        }
    }

    /// iOS installs apps under `…/Containers/Bundle/Application/`. A bundle
    /// anywhere else was loaded by a host app.
    static func isInstalledBySystem(bundlePath: String) -> Bool {
        bundlePath.range(of: "/containers/bundle/application/", options: .caseInsensitive) != nil
    }
}

/// Owns the one Quick Connect Live Activity. It never drives authentication:
/// the coordinator updates this when the server state changes, and every
/// ActivityKit failure is non-fatal to the sign-in flow.
@MainActor
final class QuickConnectLiveActivityController {
    var isAppActive: @MainActor () -> Bool = { true }
    private(set) var problem: QuickConnectLiveActivityProblem?

    private var activity: Activity<QuickConnectActivityAttributes>?
    private var presentedSessionID: String?
    private var updateTask: Task<Void, Never>?

    /// Keeps an activity that matches the persisted session and removes
    /// duplicates left behind by a previous process.
    func reconcile(sessionID: String?) {
        let existing = Activity<QuickConnectActivityAttributes>.activities
        let match = sessionID.flatMap { id in existing.first { $0.content.state.sessionID == id } }
        activity = match
        presentedSessionID = match == nil ? nil : sessionID
        for extra in existing where extra.id != match?.id {
            Task { await extra.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Shows `state`. A new code for the same server updates the existing
    /// activity: ActivityKit allows updates from the background, but a new
    /// activity can only be requested while the app is active.
    func update(
        serverName: String,
        state: QuickConnectActivitySnapshot,
        dismissal: QuickConnectLiveActivityDismissal = .default
    ) {
        if state.isTerminal {
            end(state: state, dismissal: dismissal)
            return
        }
        // A host app still accepts the request, but nothing can draw it.
        let hosted = !QuickConnectLiveActivityProblem.isInstalledBySystem(bundlePath: Bundle.main.bundlePath)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            problem = hosted ? .hostedInAnotherApp : .turnedOff
            Logger.liveActivity.info("[QUICK-CONNECT] Live Activities are disabled hosted=\(hosted, privacy: .public)")
            return
        }
        problem = hosted ? .hostedInAnotherApp : nil
        let content = ActivityContent(state: state, staleDate: state.expiresAt)

        if let current = activity {
            let removed = current.activityState == .dismissed || current.activityState == .ended
            if !removed, current.attributes.serverName == serverName {
                presentedSessionID = state.sessionID
                enqueue { await current.update(content) }
                return
            }
            // The user swiped this code's activity away; do not bring it back.
            if removed, presentedSessionID == state.sessionID { return }
        }

        guard isAppActive() else {
            Logger.liveActivity.info("[QUICK-CONNECT] not started: app is not active")
            return
        }
        for extra in Activity<QuickConnectActivityAttributes>.activities {
            Task { await extra.end(nil, dismissalPolicy: .immediate) }
        }
        do {
            activity = try Activity.request(
                attributes: QuickConnectActivityAttributes(serverName: serverName),
                content: content,
                pushType: nil
            )
            presentedSessionID = state.sessionID
            Logger.liveActivity.info("[QUICK-CONNECT] started for '\(serverName, privacy: .private)'")
        } catch {
            activity = nil
            problem = hosted ? .hostedInAnotherApp : .couldNotStart
            Logger.liveActivity.error("[QUICK-CONNECT] could not start: \(error.logSummary, privacy: .public)")
        }
    }

    /// Ends every Quick Connect activity (including any from an earlier launch).
    func end(
        state: QuickConnectActivitySnapshot? = nil,
        dismissal: QuickConnectLiveActivityDismissal = .immediate
    ) {
        let targets = Activity<QuickConnectActivityAttributes>.activities
        activity = nil
        presentedSessionID = nil
        guard !targets.isEmpty else { return }
        let content = state.map { ActivityContent(state: $0, staleDate: nil) }
        let policy = policy(dismissal)
        enqueue {
            for target in targets { await target.end(content, dismissalPolicy: policy) }
        }
    }

    /// Waits until queued updates have reached the system.
    func settle() async {
        await updateTask?.value
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = updateTask
        updateTask = Task {
            await previous?.value
            await work()
        }
    }

    private func policy(_ dismissal: QuickConnectLiveActivityDismissal) -> ActivityUIDismissalPolicy {
        switch dismissal {
        case .immediate: return .immediate
        case .default: return .default
        case .after(let interval): return .after(.now + interval)
        }
    }
}

private extension Logger {
    nonisolated static let liveActivity = Logger(
        subsystem: "app.luma",
        category: "live-activity"
    )
}
