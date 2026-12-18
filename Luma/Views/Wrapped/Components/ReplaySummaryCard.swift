// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// Compact Discover Replay teaser — listening summary instead of yearly widget cards.
struct ReplaySummaryCard: View {
    let data: WrappedData?
    var isLoading: Bool = false

    private var year: Int {
        data?.period.calendarYear ?? Calendar.current.component(.year, from: Date())
    }

    var body: some View {
        let palette = WrappedYearPalette.colors(for: year)
        ZStack(alignment: .leading) {
            MeshGradientBackground(palette: palette, animated: false)
            LinearGradient(
                colors: [.clear, .black.opacity(0.5)],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )

            Group {
                if isLoading && data == nil {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else if let data, data.totalTracksPlayed > 0 {
                    summaryContent(data)
                } else {
                    emptyContent
                }
            }
            .padding(LumaSpacing.l)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 120)
        .clipShape(RoundedRectangle(cornerRadius: LumaCornerRadius.hero, style: .continuous))
    }

    private func summaryContent(_ data: WrappedData) -> some View {
        VStack(alignment: .leading, spacing: LumaSpacing.xs) {
            Text(ReplayFormat.periodName(data.period))
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))

            Text(ReplayFormat.amount(seconds: data.totalSecondsListened, plays: data.totalTracksPlayed))
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text([
                LumaCountLabel.plays(data.totalTracksPlayed),
                LumaCountLabel.artists(data.totalUniqueArtists),
                LumaCountLabel.albums(data.totalUniqueAlbums)
            ].joined(separator: " · "))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyContent: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.xs) {
            Text(String(localized: "Replay", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
            Text(String(localized: "Listen up — Replay will keep track of your activity.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
