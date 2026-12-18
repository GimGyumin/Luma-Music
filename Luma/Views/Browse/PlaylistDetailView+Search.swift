// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

/// Music's playlist search: pulling the list down past its top reveals a search
/// field under the toolbar. It filters the songs on the page and hides again
/// when the field is empty and the list scrolls back down.
///
/// The playlist list draws under the navigation bar for the cover hero, so the
/// system search drawer cannot start hidden there; this is a plain `TextField`.
///
/// Revealing must not re-evaluate the playlist page: only the field and the
/// title's offset read `isPresented`, and both animate as transforms over views
/// that are already mounted. Typing is what updates the rows.
@MainActor
@Observable
final class PlaylistSearchModel {
    var text = ""
    private(set) var isPresented = false
    @ObservationIgnored var isFocused = false

    var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isFiltering: Bool { !query.isEmpty }

    /// Where the list is, as three zones, so the scroll callback fires only on a
    /// change instead of every frame.
    enum Zone: Equatable { case pulled, top, scrolled }

    nonisolated static func zone(offset: CGFloat) -> Zone {
        offset < -64 ? .pulled : (offset > 120 ? .scrolled : .top)
    }

    func scroll(to zone: Zone) {
        if zone == .pulled, !isPresented {
            HapticFeedback.light.trigger()
            isPresented = true
        } else if zone == .scrolled, isPresented, text.isEmpty, !isFocused {
            isPresented = false
        }
    }

    func dismiss() {
        text = ""
        isPresented = false
    }

    func filter(_ songs: [DisplayableSong]) -> [DisplayableSong] {
        let query = query
        guard !query.isEmpty else { return songs }
        return songs.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || ($0.artist?.localizedCaseInsensitiveContains(query) == true)
                || ($0.albumName?.localizedCaseInsensitiveContains(query) == true)
                || LocalizedTitleIndex.matches(query, song: $0.id, $0.title)
                || LocalizedTitleIndex.matches(query, album: $0.albumId, $0.albumName)
                || LocalizedTitleIndex.matches(query, artist: $0.artist)
        }
    }
}

/// Always mounted: building a text field while the list is rubber-banding was
/// part of the dropped frames.
struct PlaylistSearchField: View {
    @Bindable var search: PlaylistSearchModel
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 52

    var body: some View {
        HStack(spacing: LumaSpacing.s) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(String(localized: "Find in Playlist", bundle: AppUILanguage.localizationBundle,
                             locale: AppUILanguage.locale),
                      text: $search.text)
                .textFieldStyle(.plain)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
            Button {
                if search.text.isEmpty {
                    focused = false
                    search.dismiss()
                } else {
                    search.text = ""
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .opacity(search.text.isEmpty && !focused ? 0 : 1)
            .accessibilityLabel(Text("Clear"))
        }
        .padding(.horizontal, LumaSpacing.l)
        .frame(height: 44)
        .background(background)
        .padding(.horizontal, LumaSpacing.l)
        .padding(.vertical, LumaSpacing.xs)
        .opacity(search.isPresented ? 1 : 0)
        .offset(y: search.isPresented || reduceMotion ? 0 : -12) // grid: ok transient reveal motion
        .animation(.easeOut(duration: 0.2), value: search.isPresented)
        .allowsHitTesting(search.isPresented)
        .accessibilityHidden(!search.isPresented)
        .onChange(of: focused) { _, value in search.isFocused = value }
        .onChange(of: search.isPresented) { _, presented in
            if !presented { focused = false }
        }
    }

    @ViewBuilder
    private var background: some View {
        if #available(iOS 26.0, macOS 26.0, *), !LumaPerformance.preferCheapChrome {
            Capsule().fill(.clear).glassEffect(.regular, in: Capsule())
        } else {
            Capsule().fill(.regularMaterial)
        }
    }
}

/// Moves the cover title out of the search field's way without relaying out the header.
struct PlaylistSearchTitleOffset: ViewModifier {
    let search: PlaylistSearchModel

    func body(content: Content) -> some View {
        content
            .offset(y: search.isPresented ? PlaylistSearchField.height : 0)
            .animation(.easeOut(duration: 0.2), value: search.isPresented)
    }
}
