// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftData

/// Replay: the year or a month of listening. Top artists, songs, albums and
/// genres; for a year also the months, last year, milestones and the playlist.
struct WrappedView: View {
    @Environment(\.appContainer) private var container
    @AppStorage(ReplayHistorySync.enabledKey) private var replayEnabled = true
    @State private var model: ReplayModel
    @State private var mirrorRevision: String?
    @State private var refreshDebounceTask: Task<Void, Never>?
    @State private var showsInlineTitle = false

    init(initialPeriod: WrappedPeriod = .currentYear()) {
        _model = State(initialValue: ReplayModel(period: initialPeriod))
    }

    private var screenTitle: String { ReplayFormat.text("Replay") }

    /// What the share button sends: the recap summary, or just the screen title.
    private var shareText: String { model.data.map(ReplayFormat.shareSummary) ?? screenTitle }

    /// Gap above the loading spinner and the empty-period message.
    private static let statusTopInset = LumaSpacing.xxxxl
    /// Font of the year picker label and the period strip.
    private static let periodFont = Font.title3.weight(.semibold)
    /// Smallest tappable height of a period in the strip.
    private static let periodTapHeight: CGFloat = 44

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LumaSpacing.xxxl) {
                heroHeader
                if model.isLoading {
                    ProgressView()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                        .padding(.top, Self.statusTopInset)
                } else if let data = model.data, data.totalTracksPlayed > 0 {
                    sections(data)
                } else if !model.failed {
                    noListensPlaceholder
                }
                footnote
            }
            .padding(.bottom, LumaSpacing.xl)
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 56
        } action: { _, scrolled in
            showsInlineTitle = scrolled
        }
        .refreshable { await synchronize(force: true) }
        .miniPlayerBottomMargin()
        .overlay {
            if model.failed {
                LoadFailureView(
                    title: String(localized: "Unable to Load Recap", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                    message: String(localized: "Something went wrong. Pull to refresh.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) { await reload() }
                    .background { PlatformColors.systemBackground.ignoresSafeArea() }
            }
        }
        .navigationTitle(screenTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { replayToolbar }
        .task(id: "\(container?.serverState.activeServer?.localReplayID ?? "")|\(model.period)|\(replayEnabled)") {
            await reload()
        }
        .task(id: "\(container?.serverState.activeServer?.replayProfile ?? "")|\(AppForeground.shared.isVisible)|\(replayEnabled)") {
            guard AppForeground.shared.isVisible else { return }
            await runPeriodicSync()
        }
        .background {
            if let container, let serverId = container.serverState.activeServer?.localReplayID {
                ReplayPlaybackObserver(serverId: serverId) { scheduleQuietRefresh() }
                    .modelContainer(container.listeningModelContainer)
            }
        }
        .onChange(of: container?.libraryIndexService.lastIndexedAt) { _, _ in scheduleQuietRefresh() }
        .onDisappear { cancelQuietRefresh() }
    }

    // MARK: - Chrome

    @ToolbarContentBuilder
    private var replayToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Text(screenTitle).font(.headline)
                .opacity(showsInlineTitle ? 1 : 0)
                .accessibilityHidden(!showsInlineTitle)
        }
        ToolbarItem(placement: .primaryAction) {
            ShareLink(item: shareText) { Image(systemName: "square.and.arrow.up") }
            .disabled(model.data == nil)
            .accessibilityLabel(Text("Share"))
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Toggle("Navidrome Replay sync", isOn: $replayEnabled)
                Button("Sync now") { Task { await synchronize(force: true) } }.disabled(!replayEnabled)
                Button("Check past history") { Task { await synchronize(force: true, rescan: true) } }.disabled(!replayEnabled)
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("Replay sync options")
        }
    }

    private var heroHeader: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.l) {
            HStack(alignment: .center) {
                Text(screenTitle)
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits([.isHeader])
                Spacer(minLength: LumaSpacing.m)
                Menu {
                    Picker("Year", selection: Binding(get: { model.year }, set: { model.selectYear($0) })) {
                        ForEach(model.years, id: \.self) { Text(verbatim: String($0)).tag($0) }
                    }
                } label: {
                    HStack(spacing: LumaSpacing.s) {
                        Text(verbatim: String(model.year))
                        Image(systemName: "chevron.down").font(.subheadline.weight(.semibold))
                    }
                    .font(Self.periodFont)
                }
                .lumaReplayCapsuleButton()
                .accessibilityLabel(Text("Year"))
            }
            .padding(.horizontal, ReplayLayout.margin)

            periodStrip
        }
        .background(alignment: .top) {
            ReplayGlow()
                .frame(height: 460)
                .offset(y: -160) // grid: ok the glow starts above the navigation bar
        }
    }

    private var periodStrip: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: LumaSpacing.xxxl) {
                    ForEach(model.periods, id: \.self) { option in
                        periodButton(option)
                    }
                }
            }
            .contentMargins(.horizontal, ReplayLayout.margin, for: .scrollContent)
            .onAppear { scroller.scrollTo(model.period, anchor: .center) }
        }
    }

    /// One period of the strip; the selected one is drawn at full strength.
    private func periodButton(_ option: WrappedPeriod) -> some View {
        let isCurrent = option == model.period
        return Button {
            HapticFeedback.light.trigger()
            model.period = option
        } label: {
            Text(ReplayFormat.periodName(option))
                .font(Self.periodFont)
                .foregroundStyle(isCurrent ? Color.primary : Color.primary.opacity(0.35))
                .frame(minHeight: Self.periodTapHeight)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .id(option)
    }

    // MARK: - Sections

    @ViewBuilder
    private func sections(_ data: WrappedData) -> some View {
        let period = data.period
        let share = ReplayFormat.shareSummary(data)
        headline(data)

        if !data.topArtists.isEmpty {
            section {
                let heading = ReplayFormat.sectionTitle(.artists, period: period)
                ReplayHeader(title: heading) {
                    ReplayArtistListPage(title: heading, artists: data.topArtists, shareText: share)
                }
                ReplayShelf {
                    ForEach(data.topArtists) { ReplayArtistCard(artist: $0) }
                }
            }
        }

        if !data.topTracks.isEmpty {
            section {
                let heading = ReplayFormat.sectionTitle(.songs, period: period)
                let items = songItems(data.topTracks)
                ReplayHeader(title: heading) {
                    ReplaySongListPage(title: heading, items: items, shareText: share)
                }
                ReplaySongPages(items: items, rowsPerPage: 4) { index in
                    ReplayPlayback.play(items.map(\.song), at: index, container: container)
                }
            }
        }

        if !data.topAlbums.isEmpty {
            section {
                let heading = ReplayFormat.sectionTitle(.albums, period: period)
                let items = data.topAlbums.map {
                    ReplayAlbumGridPage.Item(id: $0.albumId, album: $0, coverID: model.coverID(forAlbum: $0.albumId),
                                             eyebrow: "\($0.rank)")
                }
                ReplayHeader(title: heading) {
                    ReplayAlbumGridPage(title: heading, items: items, shareText: share)
                }
                albumShelf(items, showsAmount: true)
            }
        }

        if let genres = data.topGenres, !genres.isEmpty {
            section {
                sectionHeading(Text(ReplayFormat.sectionTitle(.genres, period: period)))
                ReplayGenreCard(genres: genres, shareText: genres.joined(separator: ", "))
            }
        }

        if case .year(let year) = period {
            monthlySections(year: year, share: share)
            comparison(data, year: year)
            milestoneSection
            playlistSection(data, year: year)
        } else if !model.milestones.isEmpty {
            milestoneSection
        }
    }

    private func headline(_ data: WrappedData) -> some View {
        let minutes = Int(data.totalSecondsListened / 60)
        let value = minutes > 0 ? ReplayFormat.text("\(ReplayFormat.number(minutes)) minutes")
            : ReplayFormat.text("\(ReplayFormat.number(data.totalTracksPlayed)) songs")
        return VStack(alignment: .leading, spacing: 0) {
            Text(ReplayFormat.text("In \(ReplayFormat.periodName(data.period)), you listened to"))
                .foregroundStyle(.secondary)
            Text("\(Text(value).foregroundStyle(.primary)) \(Text(ReplayFormat.text("of music.")).foregroundStyle(.secondary))")
        }
        .font(.largeTitle.bold())
        .padding(.horizontal, ReplayLayout.margin)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func monthlySections(year: Int, share: String) -> some View {
        let months = model.months
        if !months.isEmpty {
            section {
                ReplayHeader(title: ReplayFormat.text("Monthly Top Artists")) {
                    ReplayMonthArtistsPage(months: months, year: year)
                }
                ReplayShelf {
                    ForEach(months) { month in
                        if let artist = month.data.topArtists.first {
                            ReplayMonthArtist(month: ReplayFormat.monthName(month.month, year: year), artist: artist)
                                .frame(width: 110)
                        }
                    }
                }
            }

            let monthlySongs = months.compactMap { month -> ReplaySongPages.Item? in
                guard let track = month.data.topTracks.first else { return nil }
                return ReplaySongPages.Item(id: "\(month.month)-\(track.trackId)", song: model.song(for: track),
                    eyebrow: ReplayFormat.monthName(month.month, year: year), detail: LocalizedTitles.shared.artist(track.artistName))
            }
            if !monthlySongs.isEmpty {
                section {
                    let heading = ReplayFormat.text("Monthly Top Songs")
                    ReplayHeader(title: heading) {
                        ReplaySongListPage(title: heading, items: monthlySongs, shareText: share)
                    }
                    ReplaySongPages(items: monthlySongs, rowsPerPage: 3) { index in
                        ReplayPlayback.play(monthlySongs.map(\.song), at: index, container: container)
                    }
                }
            }

            let monthlyAlbums = months.compactMap { month -> ReplayAlbumGridPage.Item? in
                guard let album = month.data.topAlbums.first else { return nil }
                return ReplayAlbumGridPage.Item(id: "\(month.month)-\(album.albumId)", album: album,
                    coverID: model.coverID(forAlbum: album.albumId),
                    eyebrow: ReplayFormat.monthName(month.month, year: year))
            }
            if !monthlyAlbums.isEmpty {
                section {
                    let heading = ReplayFormat.text("Monthly Top Albums")
                    ReplayHeader(title: heading) {
                        ReplayAlbumGridPage(title: heading, items: monthlyAlbums, showsAmount: false, shareText: share)
                    }
                    albumShelf(monthlyAlbums, showsAmount: false)
                }
            }
        }
    }

    @ViewBuilder
    private func comparison(_ data: WrappedData, year: Int) -> some View {
        if let previous = model.previousYear {
            let artists = data.topArtists.first.flatMap { now in previous.topArtists.first.map { (now, $0) } }
            let tracks = data.topTracks.first.flatMap { now in previous.topTracks.first.map { (now, $0) } }
            if artists != nil || tracks != nil {
                section {
                    sectionHeading(Text("Compared with Last Year"))
                    ReplayShelf {
                        if let artists {
                            ReplayComparisonCard(title: ReplayFormat.text("Most-Played Artist"),
                                current: side(artists.0, year: year), previous: side(artists.1, year: year - 1))
                        }
                        if let tracks {
                            ReplayComparisonCard(title: ReplayFormat.text("Most-Played Song"),
                                current: side(tracks.0, year: year), previous: side(tracks.1, year: year - 1),
                                roundArtwork: false)
                        }
                    }
                }
            }
        }
    }

    private func side(_ artist: TopArtistEntry, year: Int) -> ReplayComparisonCard.Side {
        .init(year: year, name: artist.name,
              value: ReplayFormat.amount(seconds: artist.totalSecondsListened, plays: artist.playCount),
              coverID: artist.artistId)
    }

    private func side(_ track: TopTrackEntry, year: Int) -> ReplayComparisonCard.Side {
        let song = model.song(for: track)
        return .init(year: year, name: track.title, value: ReplayFormat.playCount(track.playCount),
                     coverID: song.coverArtId ?? song.id)
    }

    @ViewBuilder
    private var milestoneSection: some View {
        if case .year = model.period, !model.milestones.isEmpty {
            section {
                ReplayHeader(title: ReplayFormat.text("Milestones")) {
                    ReplayMilestoneListPage(milestones: model.milestones)
                }
                ReplayShelf {
                    ForEach(model.milestones) { milestone in
                        ReplayMilestoneCard(milestone: milestone)
                            .containerRelativeFrame(.horizontal) { width, _ in width * 0.7 }
                    }
                }
            }
        }
    }

    private func playlistSection(_ data: WrappedData, year: Int) -> some View {
        section {
            sectionHeading(Text(ReplayFormat.text("Replay your most-played songs of \(ReplayFormat.yearName(year)).")))
            Group {
                if let playlistID = model.playlistID {
                    NavigationLink {
                        PlaylistDetailView(playlistId: playlistID, name: "Luma Wrapped \(year)")
                    } label: { playlistCard(data, year: year) }
                } else {
                    // Without a generated playlist the card plays the ranked songs.
                    Button {
                        ReplayPlayback.play(data.topTracks.map { model.song(for: $0) }, at: 0, container: container)
                    } label: { playlistCard(data, year: year) }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, ReplayLayout.margin)
        }
    }

    private func playlistCard(_ data: WrappedData, year: Int) -> some View {
        let names = data.topArtists.prefix(5).map(\.name).joined(separator: ", ")
        return ReplayYearArtwork(year: year)
            .aspectRatio(4 / 5, contentMode: .fit)
            .overlay(alignment: .bottom) { playlistCaption(names, hasMore: data.topArtists.count > 5) }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(verbatim: "Replay \(year). \(names)"))
    }

    /// The leading artist names printed over the bottom of the playlist artwork.
    private func playlistCaption(_ names: String, hasMore: Bool) -> some View {
        Text(hasMore ? ReplayFormat.text("\(names), and more") : names)
            .font(.body)
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.all, LumaSpacing.xl)
            .frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom))
    }

    /// A section title: bold, inset to the page margin and exposed as a heading.
    private func sectionHeading(_ label: Text) -> some View {
        label
            .font(.title2.bold())
            .padding(.horizontal, ReplayLayout.margin)
            .accessibilityAddTraits([.isHeader])
    }

    private func albumShelf(_ items: [ReplayAlbumGridPage.Item], showsAmount: Bool) -> some View {
        ReplayShelf {
            ForEach(items) { item in
                ReplayAlbumCard(album: item.album, coverID: item.coverID, eyebrow: item.eyebrow, showsAmount: showsAmount)
                    .containerRelativeFrame(.horizontal) { width, _ in (width - ReplayLayout.gap * 2) / 2 }
            }
        }
    }

    private func songItems(_ tracks: [TopTrackEntry]) -> [ReplaySongPages.Item] {
        tracks.map {
            ReplaySongPages.Item(id: $0.trackId, song: model.song(for: $0), rank: $0.rank,
                                 detail: "\($0.artistName) · \(ReplayFormat.playCount($0.playCount))")
        }
    }

    private func section<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: LumaSpacing.m) { content() }
    }

    // MARK: - Footnote and empty state

    private var footnote: some View {
        VStack(alignment: .leading, spacing: LumaSpacing.s) {
            if let data = model.data, let date = data.serverSyncedAt {
                Text("Plays from Navidrome · listening time measured by Luma. Last synced \(date.formatted()).")
                if let unlinked = data.unlinkedLocalListens, unlinked > 0 {
                    Text("\(unlinked) local listens without a confirmed match are preserved in local history.")
                }
            }
            if !model.syncStatus.isEmpty { Text(model.syncStatus) }
            ContextualGuideNote(
                guide: .replay,
                message: String(localized: "Replay uses local listening events; Navidrome history is only used when Replay sync is enabled. A recap appears after enough plays are recorded.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            )
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, ReplayLayout.margin)
    }

    private var noListensPlaceholder: some View {
        VStack(spacing: LumaSpacing.s) {
            Image(systemName: "waveform").font(.largeTitle).foregroundStyle(Color.lumaAccent.opacity(0.5))
            Text(String(localized: "No listens for this period.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                .font(.lumaCellTitle)
            Text(String(localized: "Listen up — Replay will keep track of your activity.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                .font(.lumaCaption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Self.statusTopInset)
    }

    // MARK: - Loading

    private func reload(quiet: Bool = false) async {
        guard let container else { return }
        await model.load(container: container, quiet: quiet)
    }

    /// Resets the sync state, then syncs now and once a minute until the task is cancelled.
    /// In Low Power Mode a pass only runs while no sync status is shown yet.
    private func runPeriodicSync() async {
        model.syncStatus = ""
        mirrorRevision = nil
        while true {
            if Task.isCancelled { return }
            let savingPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            if !savingPower || model.syncStatus.isEmpty {
                await synchronize(force: false)
            }
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
        }
    }

    private func cancelQuietRefresh() {
        refreshDebounceTask?.cancel()
        refreshDebounceTask = nil
    }

    /// Debounce live playback inserts so each scrobble doesn't rebuild the whole page.
    private func scheduleQuietRefresh() {
        refreshDebounceTask?.cancel()
        refreshDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            await reload(quiet: true)
        }
    }

    private func synchronize(force: Bool, rescan: Bool = false) async {
        guard let container, let account = container.serverState.activeServer else { return }
        let status = await container.replayHistory.sync(force: force, rescan: rescan)
        guard !Task.isCancelled, account == container.serverState.activeServer else { return }
        model.syncStatus = status
        let revision = try? await container.replayHistory.revision(for: account)
        if !force && mirrorRevision == revision && model.data != nil { return }
        guard !Task.isCancelled, account == container.serverState.activeServer else { return }
        let changed = mirrorRevision != nil || force
        mirrorRevision = revision
        // The first pass races the initial load, which already reads the same data.
        if changed { await reload(quiet: true) }
    }
}

extension View {
    /// The year selector: the system's glass button where available.
    @ViewBuilder
    fileprivate func lumaReplayCapsuleButton() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
    }
}

// MARK: - Server-scoped playback event watcher

/// Calls back whenever the newest playback event of one server changes.
private struct ReplayPlaybackObserver: View {
    let onNewEvent: () -> Void
    @Query private var newestEvent: [PlaybackEvent]

    init(serverId: String, onNewEvent handler: @escaping () -> Void) {
        onNewEvent = handler
        let scopedServer = serverId
        // Only the newest event is needed to notice a play. Fetching the server's
        // whole listening history (often tens of thousands of rows) on every insert
        // just to read `.count` was the expensive part of this watcher.
        var newestOnly = FetchDescriptor<PlaybackEvent>(predicate: #Predicate<PlaybackEvent> { event in event.serverId == scopedServer })
        newestOnly.sortBy = [SortDescriptor(\PlaybackEvent.timestamp, order: .reverse)]
        newestOnly.fetchLimit = 1
        _newestEvent = Query(newestOnly)
    }

    var body: some View {
        Color.clear
            .onChange(of: newestEvent.first?.id) { _, _ in onNewEvent() }
    }
}
