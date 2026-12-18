// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Sheet for a recommended artist the server doesn't have: a portrait, a short notice, and links out to
/// streaming providers and to the artist's ListenBrainz / MusicBrainz pages.
struct OutOfLibraryArtistSheet: View {
    let artist: SimilarArtistRecommendation
    let imageURL: URL?
    let providers: [ExternalReleaseProvider]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: LumaSpacing.l) {
                    portrait
                    nameAndStatus
                    outboundLinks
                }
                .padding(LumaSpacing.l)
            }
            .navigationTitle(artist.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    LumaToolbarCloseButton { dismiss() }
                }
            }
        }
    }

    // MARK: - Header

    private var portrait: some View {
        ExternalCoverView(url: imageURL) {
            ArtistPlaceholderView(name: artist.name, size: 120)
        }
        .frame(width: 120, height: 120)
        .clipShape(Circle())
        .padding(.top, LumaSpacing.l)
    }

    private var nameAndStatus: some View {
        VStack(spacing: LumaSpacing.xs) {
            Text(artist.name)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text("Not in your library")
                .font(.lumaCaption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Links

    private var outboundLinks: some View {
        VStack(spacing: LumaSpacing.s) {
            ForEach(providers) { provider in
                if let providerURL = provider.buildURL(artistName: artist.name, albumTitle: "") {
                    linkRow(title: "View on \(provider.name)", destination: providerURL, isSecondary: false)
                }
            }
            if let mbid = artist.mbid {
                metadataLinks(mbid: mbid)
            }
        }
        .padding(.horizontal, LumaSpacing.l)
    }

    /// ListenBrainz and MusicBrainz pages. They take the quieter style whenever a provider link is listed above.
    @ViewBuilder
    private func metadataLinks(mbid: String) -> some View {
        let isSecondary = !providers.isEmpty
        if let listenBrainzPage = URL(string: "https://listenbrainz.org/artist/\(mbid)/") {
            linkRow(title: "View on ListenBrainz", destination: listenBrainzPage, isSecondary: isSecondary)
        }
        if let musicBrainzPage = URL(string: "https://musicbrainz.org/artist/\(mbid)") {
            linkRow(title: "View on MusicBrainz", destination: musicBrainzPage, isSecondary: isSecondary)
        }
    }

    private func linkRow(title: String, destination: URL, isSecondary: Bool) -> some View {
        let ink = isSecondary ? Color.secondary : Color.lumaAccent
        return Button {
            ExternalLinkOpener.open(destination)
        } label: {
            HStack {
                Text(title)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
            }
            .font(.lumaCellTitle)
            .padding(LumaSpacing.m)
            .frame(maxWidth: .infinity)
            .background(ink.opacity(isSecondary ? 0.08 : 0.1))
            .clipShape(RoundedRectangle(cornerRadius: LumaCornerRadius.standard, style: .continuous))
            .foregroundStyle(ink)
        }
        .buttonStyle(.plain)
    }
}
