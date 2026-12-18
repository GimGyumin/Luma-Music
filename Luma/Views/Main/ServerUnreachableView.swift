// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// A device-wide loss of connectivity. The navigation bar and mini player belong to the tab.
struct DeviceOfflineView: View {
    var serverUnavailable = false

    var body: some View {
        let copy: LoadFailureCopy = serverUnavailable ? .serverUnreachable : .offline
        LumaUnavailableText(title: copy.title, message: copy.message)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { PlatformColors.systemBackground.ignoresSafeArea() }
        .contentShape(Rectangle())
    }
}

/// Keeps navigation and the root scroll state mounted while covering the unavailable feed.
private struct ServerReachabilityOverlay: ViewModifier {
    @Environment(\.appContainer) private var container
    let showsDeviceOffline: Bool

    func body(content: Content) -> some View {
        let isOffline = container?.serverState.isOnline == false
        let showOffline = isOffline && showsDeviceOffline
        let serverUnreachable = !isOffline && container?.serverState.isServerReachable == false
        let blocksContent = showOffline || (showsDeviceOffline && serverUnreachable)
        content
            .allowsHitTesting(!blocksContent)
            .accessibilityHidden(blocksContent)
            .overlay {
                if blocksContent {
                    DeviceOfflineView(serverUnavailable: serverUnreachable)
                }
            }
    }
}

extension View {
    func lumaServerReachability(showsDeviceOffline: Bool = true) -> some View {
        modifier(ServerReachabilityOverlay(showsDeviceOffline: showsDeviceOffline))
    }
}
