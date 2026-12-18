// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import SwiftData
import ImageIO
import OSLog
import UniformTypeIdentifiers

/// Editor copy, resolved in the app's chosen UI language.
private func editorLocalized(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
}

extension PlaylistDetailView {
    // MARK: - Edit sheet

    /// Music's playlist editor: X / ✓ at the top, the cover carousel, title,
    /// description and visibility, then the tracks in edit mode with trash and
    /// + at the bottom. Edits are local until ✓; X or a swipe discards them.
    var playlistEditorSheet: some View {
        NavigationStack {
            editorList
                .toolbar { editorToolbar }
                .task(id: coverSuggestionSeedIDs) { await refreshEditCoverSuggestions() }
        }
        .interactiveDismissDisabled(isSaving)
        .modifier(PlaylistEditorOverlays(view: self))
        // The page forces its cover's colour scheme; the editor sheet keeps the system's own.
        .environment(\.colorScheme, colorScheme)
    }

    private var editorList: some View {
        List(selection: $selectedSongIds) {
            editHeader
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            editableSongRows
        }
        .listStyle(.plain)
        .environment(\.editMode, .constant(.active))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The first tracks' ids; the cover suggestions are recoloured when they change.
    private var coverSuggestionSeedIDs: [String] {
        editSongs.prefix(24).map(\.id)
    }

    private var canSaveEdit: Bool {
        !editName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func saveEdit() {
        Task {
            isSaving = true
            await commitEdit()
            isSaving = false
        }
    }

    @ToolbarContentBuilder
    private var editorToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            LumaToolbarCancelButton { cancelEdit() }
                .disabled(isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
            if isSaving {
                ProgressView().controlSize(.small)
            } else {
                LumaToolbarConfirmButton(title: "Save", isEnabled: canSaveEdit) { saveEdit() }
            }
        }
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .bottomBar) { removeSongsButton }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { editorAddMusicButton }
        } else {
            ToolbarItemGroup(placement: .bottomBar) {
                removeSongsButton
                Spacer()
                editorAddMusicButton
            }
        }
    }

    private var removeSongsButton: some View {
        Button(role: .destructive) {
            showRemoveSongsConfirm = true
        } label: {
            Label(editorLocalized("Remove Songs"), systemImage: "trash")
        }
        .disabled(isSaving || selectedSongIds.isEmpty)
    }

    private var editorAddMusicButton: some View {
        let isOnline = container?.serverState.isOnline == true
        return Button {
            showEditorAddMusic = true
        } label: {
            Label(editorLocalized("Add Music"), systemImage: "plus")
        }
        .disabled(isSaving || !isOnline)
    }

    var editHeader: some View {
        VStack(spacing: 0) {
            editCoverCarousel
                .padding(.top, LumaSpacing.s)
                .padding(.bottom, LumaSpacing.xl)
            editDetailFields
                .padding(.horizontal, LumaSpacing.l)
        }
    }

    private var editDetailFields: some View {
        VStack(spacing: 0) {
            TextField(editorLocalized("Playlist Title"), text: $editName)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
                .padding(.bottom, LumaSpacing.l)
            Divider()
            TextField(editorLocalized("Description"), text: $editComment, axis: .vertical)
                .lineLimit(1...4)
                .padding(.vertical, LumaSpacing.l)
            Divider()
            Toggle(isOn: $editIsPublic) { Text("Public Playlist") }
                .padding(.vertical, LumaSpacing.m)
            Divider()
        }
    }

    // MARK: - Cover choice

    private var editCoverCarousel: some View {
        PlaylistCoverCarousel(
            title: editName,
            gradientOptions: editGradientOptions,
            selectedGradient: highlightedGradient,
            isPhotoSelected: photoIsCover,
            photoPreview: pendingImage,
            showsPhotoOption: true,
            currentCoverArtId: currentCoverCardID,
            isCurrentSelected: currentCoverSelected,
            onSelectCurrent: { keepCurrentCover() },
            onSelectPhoto: { usePhotoCover() },
            onRequestPhotoPicker: {
                usePhotoCover()
                showImageOptions = true
            },
            onSelectGradient: { spec in useGradientCover(spec) }
        )
    }

    /// No gradient card is highlighted while the photo or the existing cover is chosen.
    private var highlightedGradient: PlaylistGradientSpec? {
        if photoIsCover || currentCoverSelected { return nil }
        return selectedGradient
    }

    /// The existing cover gets its own card only when it isn't a stored generated cover.
    private var currentCoverCardID: String? {
        guard editStoredSpec == nil else { return nil }
        return effectiveCoverArtId
    }

    private func keepCurrentCover() {
        currentCoverSelected = true
        selectedGradient = nil
        photoIsCover = false
        coverDirty = false
    }

    private func usePhotoCover() {
        currentCoverSelected = false
        photoIsCover = true
        coverDirty = true
    }

    private func useGradientCover(_ spec: PlaylistGradientSpec) {
        currentCoverSelected = false
        photoIsCover = false
        selectedGradient = spec
        coverDirty = spec != editStoredSpec
    }

    /// Snapshot the playlist into the editor's working state and present it.
    func enterEdit() {
        let detail = viewModel?.playlistDetail
        let storedSpec = storedGradientChoice()
        editName = viewModel?.name ?? initialName
        editComment = detail?.comment ?? ""
        editIsPublic = detail?.isPublic == true
        editSongs = resolvedSongs(viewModel)
        selectedSongIds = []
        pendingImage = nil
        photoIsCover = false
        coverDirty = false
        editStoredSpec = storedSpec
        selectedGradient = storedSpec
        currentCoverSelected = storedSpec == nil
        editGradientOptions = coverOptions(PlaylistCoverSuggestions.fallback, leadingWith: storedSpec)
        isEditing = true
    }

    func cancelEdit() {
        isEditing = false
    }

    /// A stored generated cover heads the options so it can still be picked.
    private func coverOptions(
        _ suggestions: [PlaylistGradientSpec],
        leadingWith stored: PlaylistGradientSpec?
    ) -> [PlaylistGradientSpec] {
        guard let stored else { return suggestions }
        var options = [stored]
        options.append(contentsOf: suggestions.filter { $0 != stored }.prefix(PlaylistCoverSuggestions.optionCount - 1))
        return options
    }

    private func refreshEditCoverSuggestions() async {
        guard let container else { return }
        let fresh = await PlaylistCoverSuggestions.suggest(
            coverArtIds: editSongs.compactMap(\.coverArtId),
            artworkImageCache: container.artworkImageCache,
            colorExtractor: colorExtractor,
            serverID: container.serverState.activeServer?.id
        )
        if Task.isCancelled { return }
        let options = coverOptions(fresh, leadingWith: editStoredSpec)
        // An untouched default moves to the first new option; an explicit pick stays.
        let defaultWasDropped = selectedGradient.map { !options.contains($0) } ?? false
        if defaultWasDropped, !photoIsCover, !currentCoverSelected {
            selectedGradient = options.first
        }
        editGradientOptions = options
    }

    private func storedGradientChoice() -> PlaylistGradientSpec? {
        guard let c = container, let serverId = c.serverState.activeServer?.id else { return nil }
        let choice = PlaylistCoverStore(modelContainer: c.modelContainer).choice(playlistId: playlistId, serverId: serverId)
        return choice?.isUserPicked == true ? choice?.spec : nil
    }

    // MARK: - Saving

    /// Persist the editor: rename, visibility, the atomic full-list replace (reorder,
    /// removals and additions), the description guard, then the cover.
    func commitEdit() async {
        guard let c = container, let serverId = c.serverState.activeServer?.id else {
            isEditing = false
            return
        }
        let service = c.playlistService
        let detail = viewModel?.playlistDetail
        let savedName = viewModel?.name ?? initialName
        let savedComment = (detail?.comment ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let newName = editName.trimmingCharacters(in: .whitespacesAndNewlines)
        let newComment = editComment.trimmingCharacters(in: .whitespacesAndNewlines)
        let songsBefore = resolvedSongs(viewModel)

        let renames = !newName.isEmpty && newName != savedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let visibilityChanges = editIsPublic != (detail?.isPublic == true)
        let tracksChange = editSongs.map(\.id) != songsBefore.map(\.id)
        let commentChanges = newComment != savedComment

        if renames {
            try? await service.renamePlaylist(id: playlistId, newName: newName)
        }
        if visibilityChanges {
            try? await service.updateVisibility(id: playlistId, isPublic: editIsPublic)
        }
        if tracksChange {
            try? await service.reorderTracks(playlistId: playlistId, orderedSongIds: editSongs.map(\.id))
        }
        // The full-list replace drops the description: write a non-empty one back,
        // and always write one the user changed.
        if commentChanges || (tracksChange && !newComment.isEmpty) {
            try? await service.updateDescription(id: playlistId, description: newComment)
        }

        let coverTitle = newName.isEmpty ? savedName : newName
        if coverDirty {
            await persistEditedCover(container: c, serverId: serverId, title: coverTitle)
        } else if renames, let editStoredSpec {
            // A generated cover shows the title, so draw it again with the new name.
            await makeCoverManager(c).applyGradientCover(editStoredSpec, playlistId: playlistId, title: coverTitle)
        }
        await AddMusicCommitter.deriveFirstTrackCoverIfNeeded(
            wasEmpty: songsBefore.isEmpty,
            firstSong: editSongs.first,
            playlistId: playlistId,
            serverId: serverId,
            title: coverTitle,
            container: c,
            colorExtractor: colorExtractor
        )
        await viewModel?.load()
        coverRefreshID = UUID()
        isEditing = false
    }

    private func makeCoverManager(_ c: AppContainer) -> PlaylistCoverManager {
        PlaylistCoverManager(
            serverState: c.serverState,
            serverService: c.serverService,
            downloadService: c.downloadService,
            artworkImageCache: c.artworkImageCache,
            colorExtractor: colorExtractor
        )
    }

    private func persistEditedCover(container c: AppContainer, serverId: UUID, title: String) async {
        let manager = makeCoverManager(c)
        let coverStore = PlaylistCoverStore(modelContainer: c.modelContainer)
        if photoIsCover {
            guard let photo = pendingImage, let jpeg = photo.jpegData(compressionQuality: 0.85) else { return }
            await manager.applyImageCover(jpeg, playlistId: playlistId)
            // A photo replaces any generated cover.
            coverStore.remove(playlistId: playlistId, serverId: serverId)
        } else if let spec = selectedGradient {
            await manager.applyGradientCover(spec, playlistId: playlistId, title: title)
            coverStore.save(spec, playlistId: playlistId, serverId: serverId, isUserPicked: true)
        }
    }

    // MARK: - Editable track list

    @ViewBuilder
    var editableSongRows: some View {
        ForEach(editSongs) { song in
            editableTrackRow(song).tag(song.id)
        }
        .onMove { offsets, target in
            editSongs.move(fromOffsets: offsets, toOffset: target)
        }
        .onDelete { offsets in
            editSongs.remove(atOffsets: offsets)
        }
    }

    private func editableTrackRow(_ song: DisplayableSong) -> some View {
        HStack(spacing: LumaSpacing.m) {
            CoverArtView(id: song.coverArtId ?? song.id, size: 96, cornerRadius: 5)
                .frame(width: 48, height: 48)
            editableTrackLabels(song)
        }
    }

    private func editableTrackLabels(_ song: DisplayableSong) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(song.shownTitle).font(.body).lineLimit(1)
            if let artist = song.shownArtist {
                Text(artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    /// Drop the selected tracks from the working list; ✓ replaces the server list once.
    func removeSelectedTracks() {
        let chosenIDs = selectedSongIds
        editSongs = editSongs.filter { !chosenIDs.contains($0.id) }
        selectedSongIds = []
    }

    func deletePlaylistInPlace(purgeDownloads: Bool) async {
        guard let c = container else { return }
        do {
            try await c.playlistService.deletePlaylist(id: playlistId, purgeDownloads: purgeDownloads)
        } catch {
            Logger.playlist.error("PlaylistDetailView: in-place delete failed: \(error.logSummary, privacy: .public)")
            c.toastService.showError("Couldn’t delete the playlist.")
            return
        }
        postPlaylistDeleted()
        dismiss()
    }

    /// Waits for the picker to finish closing before the crop screen is shown, since
    /// two full-screen covers can't animate at once.
    func presentCrop(_ image: UIImage) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(400)) {
            imageToCrop = CroppableImage(image: image)
        }
    }
}

/// Decodes a picked file into an image no larger than 2048 px on its long side;
/// a camera-roll HEIC can be 48 MP. Falls back to a full decode when ImageIO can't
/// build a thumbnail.
private enum CoverImageDecoder {
    nonisolated static func boundedImage(from data: Data) -> UIImage? {
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2_048,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
              let bounded = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbnailOptions as CFDictionary)
        else { return UIImage(data: data) }
        return UIImage(cgImage: bounded)
    }
}

/// Alerts, pickers and the Add Music sheet that belong to the editor. They hang
/// off the edit sheet itself, because a presenter covered by a sheet can't show them.
private struct PlaylistEditorOverlays: ViewModifier {
    let view: PlaylistDetailView

    /// A moment for the source dialog to close before the next presentation starts.
    private var dialogHandoff: DispatchTime { .now() + .milliseconds(300) }

    func body(content: Content) -> some View {
        content
            .lumaDestructiveAlert(
                LumaCountLabel.removeSongsConfirm(view.selectedSongIds.count),
                isPresented: view.$showRemoveSongsConfirm,
                message: editorLocalized("They'll be removed from the playlist when you save.")
            ) {
                view.removeSelectedTracks()
            }
            .sheet(isPresented: view.$showEditorAddMusic) {
                editorAddMusicSheet
            }
            .confirmationDialog(editorLocalized("Cover Art"), isPresented: view.$showImageOptions, titleVisibility: .visible) {
                coverSourceButtons
            }
            .fullScreenCover(isPresented: view.$showImagePicker) {
                systemImagePicker(.photoLibrary)
            }
            .fullScreenCover(isPresented: view.$showCamera) {
                systemImagePicker(.camera)
            }
            .fullScreenCover(item: view.$imageToCrop) { pending in
                SquareCropView(
                    image: pending.image,
                    onCrop: { cropped in
                        view.pendingImage = cropped
                        view.imageToCrop = nil
                    },
                    onCancel: { view.imageToCrop = nil }
                )
            }
            .fileImporter(
                isPresented: view.$showFilePicker,
                allowedContentTypes: [.jpeg, .png, .heic, .webP],
                allowsMultipleSelection: false
            ) { result in
                importCoverFile(result)
            }
    }

    @ViewBuilder
    private var editorAddMusicSheet: some View {
        if let c = view.container {
            AddMusicSheet(playlistName: view.editName, existingTrackIds: view.editSongs.map(\.id)) { added in
                // New songs join the working list; ✓ writes them with everything else.
                view.editSongs.append(contentsOf: added)
            }
            .environment(view.colorExtractor)
            .environment(c.artworkImageCache)
            .environment(\.appContainer, c)
            .environment(\.colorScheme, view.colorScheme)
        }
    }

    @ViewBuilder
    private var coverSourceButtons: some View {
        Button(editorLocalized("Choose from Library")) {
            DispatchQueue.main.asyncAfter(deadline: dialogHandoff) { view.showImagePicker = true }
        }
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button(editorLocalized("Take a Photo")) {
                DispatchQueue.main.asyncAfter(deadline: dialogHandoff) { view.showCamera = true }
            }
        }
        Button(editorLocalized("Browse Files")) {
            DispatchQueue.main.asyncAfter(deadline: dialogHandoff) { view.showFilePicker = true }
        }
        Button(editorLocalized("Cancel"), role: .cancel) {}
    }

    private func systemImagePicker(_ source: UIImagePickerController.SourceType) -> some View {
        ImagePickerController(sourceType: source, allowsEditing: false, onPick: { view.presentCrop($0) }, onCancel: {})
            .ignoresSafeArea()
    }

    private func importCoverFile(_ result: Result<[URL], any Error>) {
        guard let picked = try? result.get(), let url = picked.first else { return }
        let hasScopedAccess = url.startAccessingSecurityScopedResource()
        defer {
            if hasScopedAccess { url.stopAccessingSecurityScopedResource() }
        }
        guard let fileData = try? Data(contentsOf: url) else { return }
        // Decode off the main thread; the original file may be very large.
        Task {
            let decoded = await Task.detached(priority: .userInitiated) {
                CoverImageDecoder.boundedImage(from: fileData)
            }.value
            if let decoded { view.presentCrop(decoded) }
        }
    }
}
