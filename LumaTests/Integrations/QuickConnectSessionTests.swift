// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.

import Foundation
import Testing
@testable import Luma

@Suite("Quick Connect session state")
struct QuickConnectSessionTests {
    private func session(expiresIn seconds: TimeInterval) -> QuickConnectSession {
        let now = Date()
        return QuickConnectSession(
            id: UUID().uuidString,
            code: "123456",
            secret: "server-secret",
            serverBaseURL: URL(string: "https://music.example.com")!,
            displayName: "Music",
            customHeaders: ["X-Test": "1"],
            createdAt: now,
            expiresAt: now.addingTimeInterval(seconds)
        )
    }

    @Test func expiryUsesTheServerSessionDeadline() {
        #expect(!session(expiresIn: 60).isExpired)
        #expect(session(expiresIn: -1).isExpired)
    }

    @Test func suspendedIsStillAnActiveRequest() {
        #expect(QuickConnectCoordinatorState.suspended.isBusy)
        #expect(!QuickConnectCoordinatorState.suspended.isTerminal)
        #expect(!QuickConnectCoordinatorState.expired.isBusy)
        #expect(QuickConnectCoordinatorState.expired.isTerminal)
    }

    @Test func diagnosticsNeverPutTheCodeInAStateLabel() {
        let state = QuickConnectCoordinatorState.awaitingApproval(
            code: "123456",
            expiresAt: Date().addingTimeInterval(60)
        )
        #expect(state.logName == "awaitingApproval")
        #expect(!state.logName.contains("123456"))
    }

    @Test func authenticationOnlyBecomesTerminalAfterTheServerConfirmsIt() {
        #expect(!QuickConnectCoordinatorState.authenticating.isTerminal)
        #expect(QuickConnectCoordinatorState.authenticated(username: "listener").isTerminal)
        #expect(QuickConnectCoordinatorState.failed(message: "offline").isTerminal)
    }

    @Test func expiredOrRefusedCodesAreReplacedButOtherFailuresAreNot() {
        for error in [JellyfinClientError.quickConnectTimedOut, .authenticationRequired,
                      .unavailable(statusCode: 404), .unavailable(statusCode: 401)] {
            #expect(QuickConnectCoordinator.isCodeUnusable(error))
        }
        #expect(!QuickConnectCoordinator.isCodeUnusable(JellyfinClientError.quickConnectDisabled))
        #expect(!QuickConnectCoordinator.isCodeUnusable(JellyfinClientError.unavailable(statusCode: 503)))
        #expect(!QuickConnectCoordinator.isCodeUnusable(URLError(.notConnectedToInternet)))
    }

    @Test func activityContentFromAnOlderBuildStillDecodes() throws {
        // Earlier builds stored no sessionID or staleDetail in the content.
        let data = Data(#"{"code":"123456","phase":"waiting","status":"Waiting"}"#.utf8)
        let snapshot = try JSONDecoder().decode(QuickConnectActivitySnapshot.self, from: data)
        #expect(snapshot.sessionID == nil && snapshot.staleDetail == nil)
    }

    @Test func onlySystemInstalledBundlesCanShowALiveActivity() {
        #expect(QuickConnectLiveActivityProblem.isInstalledBySystem(
            bundlePath: "/private/var/containers/Bundle/Application/1A/Luma.app"))
        #expect(!QuickConnectLiveActivityProblem.isInstalledBySystem(
            bundlePath: "/var/mobile/Containers/Data/Application/1A/Documents/Applications/Luma.app"))
    }

    @Test @MainActor func failedInitializationIsNotLeftInPreparing() {
        let viewModel = OnboardingViewModel(serverService: MockServerService())
        viewModel.applyQuickConnectState(.preparing)
        #expect(viewModel.quickConnectState == .starting)

        viewModel.failQuickConnect(message: "No code")
        #expect(viewModel.quickConnectState == .failed(message: "No code"))
        #expect(!viewModel.isLoading)
    }

    @Test @MainActor func viewModelMirrorsDetachedCoordinatorStates() {
        let viewModel = OnboardingViewModel(serverService: MockServerService())
        viewModel.applyQuickConnectState(.awaitingApproval(
            code: "654321",
            expiresAt: Date().addingTimeInterval(60)
        ))
        #expect(viewModel.quickConnectState == .awaitingApproval(code: "654321"))
        #expect(viewModel.isLoading)

        viewModel.applyQuickConnectState(.suspended)
        #expect(viewModel.quickConnectState == .suspended)
        #expect(!viewModel.isLoading)

        viewModel.applyQuickConnectState(.authenticated(username: "listener"))
        #expect(viewModel.quickConnectState == .authenticated)
        #expect(viewModel.username == "listener")
    }
}
