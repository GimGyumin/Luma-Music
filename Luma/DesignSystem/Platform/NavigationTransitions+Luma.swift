// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

extension View {
    /// Applies a zoom navigation transition (iOS 18+). No-op on macOS where the API is unavailable.
    @ViewBuilder
    func lumaZoomTransition(sourceID: String?, in namespace: Namespace.ID?) -> some View {
        modifier(LumaZoomTransition(sourceID: sourceID, namespace: namespace))
    }

    /// Marks this view as the matched transition source for a zoom navigation (iOS 18+).
    /// No-op when either parameter is nil or on macOS.
    @ViewBuilder
    func lumaMatchedTransitionSource(id: String?, in namespace: Namespace.ID?) -> some View {
        modifier(LumaMatchedTransitionSource(id: id, namespace: namespace))
    }

}

private struct LumaMatchedTransitionSource: ViewModifier {
    let id: String?
    let namespace: Namespace.ID?
    @StateObject private var token: AlbumZoomSourceToken

    init(id: String?, namespace: Namespace.ID?) {
        self.id = id
        self.namespace = namespace
        _token = StateObject(wrappedValue: AlbumZoomSourceToken(id: id, namespace: namespace))
    }

    func body(content: Content) -> some View {
        if let id, let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

private struct LumaZoomTransition: ViewModifier {
    let sourceID: String?
    let namespace: Namespace.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        if !reduceMotion, let sourceID, let namespace,
           Self.hasLiveSource(id: sourceID, namespace: namespace) {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }

    /// Zoom needs a mounted source. Opening the player from Siri, a notification or the
    /// iPad menu bar can happen with no mini player on screen; zooming from nothing
    /// leaves a stray snapshot, so those presentations use the standard transition.
    /// Read once per body without observing the registry: scrolling grids register
    /// and unregister sources constantly and must not re-render a presented page.
    private static func hasLiveSource(id: String, namespace: Namespace.ID) -> Bool {
        AlbumZoomSourceRegistry.shared.sourceCount(id: id, namespace: namespace) > 0
    }
}
