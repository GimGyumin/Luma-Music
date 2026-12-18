// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
import SwiftSonic
import ImageIO
import UniformTypeIdentifiers

/// The New Playlist sheet: a cover carousel, title, description, visibility and an AI fill that drafts
/// the playlist from a prompt. The playlist is created on the server only when Create is tapped.
struct CreatePlaylistSheet: View {
    private enum Field: Hashable {
        case name, description, aiPrompt
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appContainer) private var container
    @State private var model: CreatePlaylistViewModel?
    /// Generated covers offered in the carousel. Starts with colourful defaults so a
    /// new playlist always has a cover; AI fill replaces them with colours from the
    /// matched songs' artwork.
    @State private var suggestedCovers = PlaylistCoverSuggestions.fallback
    /// Music selects a generated cover by default rather than leaving the playlist blank.
    @State private var chosenGradient: PlaylistGradientSpec? = PlaylistCoverSuggestions.fallback.first
    /// Whether the PHOTO is the chosen cover. Separate from "a photo is picked" (`pickedPhoto`) so a picked
    /// photo's preview survives switching to another cover and back.
    @State private var usesPhotoCover = false
    /// Cover carousel mounts after presentation — never with the keyboard (starves AudioStreaming).
    @State private var showCoverCarousel = false
    /// True while a text field is focused, and briefly after blur until the keyboard finishes dismissing.
    @State private var coverSuspendedForKeyboard = false
    /// Image-picker covers only register after the user asks for a photo (cheaper first paint).
    @State private var coverArtPickersEnabled = false
    /// Local fields so keystrokes don't invalidate `@Observable` ViewModel (toolbar `canCreate` used to
    /// rebuild the whole sheet — including the cover carousel — on every character).
    @State private var name = ""
    @State private var playlistDescription = ""
    @State private var isPublic = false
    @FocusState private var focusedField: Field?

    @State private var aiPrompt = ""
    @State private var isGeneratingAI = false
    @State private var aiProgress: PlaylistGenerationService.Progress = .preparing
    @State private var aiProgressValue: Double = 0
    @State private var aiError: String?
    @State private var aiMatchedCount: Int?

    /// Covers of songs the new playlist is being created for (Add to Playlist →
    /// New Playlist). Their colours become the first suggested covers.
    var seedCoverArtIds: [String] = []
    /// Called with the new playlist once it exists and its cover has been applied.
    var onCreated: ((PlaylistWithSongs) -> Void)?

    /// The photo picked for the cover, already cropped square.
    @State private var pickedPhoto: UIImage?
    @State private var isChoosingPhotoSource = false
    @State private var isShowingLibraryPicker = false
    @State private var isShowingCamera = false
    @State private var isShowingFileImporter = false
    @State private var photoToCrop: CroppableImage?

    /// Keyboard + cover carousel on screen together stalls the main thread and underruns AudioStreaming.
    private var showsLiveCoverCarousel: Bool {
        showCoverCarousel && !coverSuspendedForKeyboard
    }

    private var isCreating: Bool { model?.isCreating == true }

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isCreating
            && !isGeneratingAI
    }

    private var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    editor(model)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(String(localized: "New Playlist", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .navigationBarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    LumaToolbarCancelButton { dismiss() }
                        .disabled(isCreating || isGeneratingAI)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isCreating {
                        ProgressView().controlSize(.small)
                    } else {
                        LumaToolbarConfirmButton(title: "Create", isEnabled: canCreate) { createTapped() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(isGeneratingAI || isCreating)
        .confirmationDialog(String(localized: "Add Cover Art", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), isPresented: $isChoosingPhotoSource, titleVisibility: .visible) {
            photoSourceButtons
        }
        .modifier(PhotoPickerPresentations(
            isActive: coverArtPickersEnabled,
            showsLibrary: $isShowingLibraryPicker,
            showsCamera: $isShowingCamera,
            cropTarget: $photoToCrop,
            showsFileImporter: $isShowingFileImporter,
            pickedPhoto: $pickedPhoto
        ))
        .task { await prepare() }
        .onChange(of: focusedField) { _, field in focusChanged(to: field) }
    }

    /// The photo-source choices. Each picker opens a moment after the dialog closes, so the two
    /// presentations don't collide.
    @ViewBuilder
    private var photoSourceButtons: some View {
        Button(String(localized: "Choose from Library", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { isShowingLibraryPicker = true }
        }
        if cameraAvailable {
            Button(String(localized: "Take a Photo", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { isShowingCamera = true }
            }
        }
        Button(String(localized: "Browse Files", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { isShowingFileImporter = true }
        }
        if pickedPhoto != nil {
            Button(String(localized: "Remove Image", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), role: .destructive) { pickedPhoto = nil }
        }
        Button(String(localized: "Cancel", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), role: .cancel) {}
    }

    // MARK: - Lifecycle

    /// Copies the typed fields into the view model, creates the playlist, then applies the chosen cover
    /// before handing the playlist back and closing.
    private func createTapped() {
        guard let model, let container else { return }
        focusedField = nil
        model.name = name
        model.description = playlistDescription
        model.isPublic = isPublic
        Task {
            guard let playlist = await model.create() else { return }
            await applyChosenCover(to: playlist.id, in: container)
            onCreated?(playlist)
            dismiss()
        }
    }

    /// First-appearance work: build the view model, colour the covers from the seed songs, then mount
    /// the carousel once the presentation has settled.
    private func prepare() async {
        guard let container else { return }
        if model == nil {
            model = CreatePlaylistViewModel(playlistService: container.playlistService, toastService: container.toastService)
        }
        if !seedCoverArtIds.isEmpty {
            let seeded = await coverSuggestions(for: seedCoverArtIds, in: container)
            if !Task.isCancelled, !usesPhotoCover {
                suggestedCovers = seeded
                chosenGradient = seeded.first
            }
        }
        // Never auto-focus; mount the carousel only after presentation settles, and only
        // while the keyboard is down (see `coverSuspendedForKeyboard`).
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        showCoverCarousel = true
    }

    private func focusChanged(to field: Field?) {
        guard field == nil else {
            coverSuspendedForKeyboard = true
            return
        }
        // Remount only after the keyboard animation finishes — stacking both hitching audio.
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard focusedField == nil else { return }
            coverSuspendedForKeyboard = false
        }
    }

    // MARK: - Form

    private func editor(_ model: CreatePlaylistViewModel) -> some View {
        ScrollView {
            VStack(spacing: LumaSpacing.xl) {
                coverArea
                    .padding(.top, LumaSpacing.s)

                VStack(spacing: LumaSpacing.s) {
                    TextField(String(localized: "Playlist Title", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), text: $name)
                        .font(.system(.title2, design: .rounded, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .focused($focusedField, equals: .name)
                        .submitLabel(.done)
                        .onSubmit { focusedField = nil }
                        .padding(.vertical, LumaSpacing.s)
                        .disabled(isGeneratingAI)

                    TextField(String(localized: "Description", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), text: $playlistDescription, axis: .vertical)
                        .multilineTextAlignment(.center)
                        .lineLimit(1...4)
                        .focused($focusedField, equals: .description)
                        .disabled(isGeneratingAI)
                }
                .padding(.horizontal, LumaSpacing.l)

                Toggle(isOn: $isPublic) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Public Playlist")
                            Text(isPublic ? "Other server users can open this playlist." : "Only you can open this playlist.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: isPublic ? "globe" : "lock.fill")
                    }
                }
                .tint(.lumaAccent)
                .padding(.horizontal, LumaSpacing.l)
                .disabled(isGeneratingAI)

                aiAssistSection(model)
                    .padding(.horizontal, LumaSpacing.l)
            }
            .padding(.top, LumaSpacing.m)
            .padding(.bottom, LumaSpacing.xl)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// Live carousel only when the keyboard is down. While typing, keep a cheap spacer so we don't
    /// pay Mesh/gradient + scroll-snap layout on every keystroke (that underruns audio).
    @ViewBuilder
    private var coverArea: some View {
        if showsLiveCoverCarousel {
            liveCarousel
        } else {
            coverPlaceholder
        }
    }

    /// Stand-in the size of the carousel's card, with a hint glyph while the keyboard is up.
    private var coverPlaceholder: some View {
        let tile = RoundedRectangle(cornerRadius: LumaCornerRadius.large, style: .continuous)
        return tile
            .fill(Color.secondary.opacity(0.10))
            .frame(maxWidth: 280)
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                if coverSuspendedForKeyboard {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func aiAssistSection(_ vm: CreatePlaylistViewModel) -> some View {
        VStack(alignment: .leading, spacing: LumaSpacing.m) {
            Label(String(localized: "Apple Intelligence", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "sparkles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            TextField(
                String(localized: "Describe the playlist you want…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                text: $aiPrompt,
                axis: .vertical
            )
            .lineLimit(2...5)
            .focused($focusedField, equals: .aiPrompt)
            .padding(LumaSpacing.m)
            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .disabled(isGeneratingAI)

            if isGeneratingAI {
                VStack(alignment: .leading, spacing: LumaSpacing.s) {
                    ProgressView(value: aiProgressValue, total: 1.0)
                                    Text(aiProgressLabel)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if let aiError {
                Text(aiError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            if let aiMatchedCount {
                Text(
                    String(
                        localized: "AI filled title, description, cover, and \(aiMatchedCount) matching songs from your library. Review, then Create.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale
                    )
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }

            Button {
                focusedField = nil
                Task { await runAIAssist(vm) }
            } label: {
                HStack {
                    if isGeneratingAI {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "sparkles")
                    }
                    Text(String(localized: "Fill with AI", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
                .disabled(
                aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || isGeneratingAI
                    || vm.isCreating
            )

            Text(
                PlaylistGenerationService.isAvailable
                    ? String(localized: "Scans songs in your library, drafts several versions, and fills title, description, cover style, and tracks.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
                    : String(localized: "Apple Intelligence isn’t available — Luma will still scan your library and keyword-match your description.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
            )
            .font(.caption)
            .foregroundStyle(.tertiary)
        }
        .padding(LumaSpacing.m)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var aiProgressLabel: String {
        switch aiProgress {
        case .preparing:
            return String(localized: "Preparing…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .scanning:
            return String(localized: "Scanning your library…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .drafting(let version, let total):
            return String(localized: "Drafting playlist \(version) of \(total)…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .matching(let version, let total):
            return String(localized: "Matching draft \(version) of \(total) to your library…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .comparing:
            return String(localized: "Comparing versions for the most natural mix…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .resolving:
            return String(localized: "Gathering selected songs…", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        case .finished:
            return String(localized: "Done", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        }
    }

    private func updateAIProgress(_ next: PlaylistGenerationService.Progress) {
        aiProgress = next
        // Avoid withAnimation here — it re-layouts the sheet (and remounts covers) on every tick.
        aiProgressValue = Self.fraction(for: next)
    }

    private static func fraction(for progress: PlaylistGenerationService.Progress) -> Double {
        switch progress {
        case .preparing: return 0.05
        case .scanning: return 0.18
        case .drafting(let version, let total):
            return 0.25 + 0.4 * (Double(version) / Double(max(total, 1)))
        case .matching(let version, let total):
            return 0.65 + 0.15 * (Double(version) / Double(max(total, 1)))
        case .comparing: return 0.82
        case .resolving: return 0.92
        case .finished: return 1.0
        }
    }

    private func runAIAssist(_ vm: CreatePlaylistViewModel) async {
        guard let app = container else { return }
        let prompt = aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        isGeneratingAI = true
        aiError = nil
        aiMatchedCount = nil
        updateAIProgress(.preparing)
        defer { isGeneratingAI = false }

        do {
            let draft = try await PlaylistGenerationService.generate(
                prompt: prompt,
                libraryService: app.libraryService,
                libraryIndex: app.libraryIndexService
            ) { updateAIProgress($0) }

            name = draft.name
            if let blurb = draft.description?.trimmingCharacters(in: .whitespacesAndNewlines),
               !blurb.isEmpty {
                playlistDescription = blurb
            } else {
                playlistDescription = prompt
            }

            let matched: [Song]
            if !draft.songs.isEmpty {
                matched = draft.songs
                updateAIProgress(.finished)
            } else {
                matched = await PlaylistGenerationService.resolveTracks(
                    from: draft,
                    libraryService: app.libraryService
                ) { updateAIProgress($0) }
            }

            vm.pendingSongs = matched
            aiMatchedCount = matched.count
            await suggestCovers(from: matched, preferredShape: draft.coverShape.flatMap(PlaylistGradientShape.init(rawValue:)))
            guard matched.isEmpty else { return }
            aiError = String(localized: "Couldn’t match songs in your library. Title, description, and cover were still filled — edit and Create, or try another prompt.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        } catch {
            aiError = error.localizedDescription
        }
    }

    // MARK: - Cover

    /// Artwork-coloured cover suggestions for `coverArtIds`, read from local artwork only.
    private func coverSuggestions(for coverArtIds: [String], in app: AppContainer) async -> [PlaylistGradientSpec] {
        await PlaylistCoverSuggestions.suggest(
            coverArtIds: coverArtIds,
            artworkImageCache: app.artworkImageCache,
            colorExtractor: app.dominantColorExtractor,
            serverID: app.serverState.activeServer?.id
        )
    }

    /// Recolours the suggested covers from the matched songs' artwork and selects
    /// the first (or the AI's preferred form). A photo the listener chose is kept.
    private func suggestCovers(from songs: [Song], preferredShape: PlaylistGradientShape?) async {
        guard let container else { return }
        let recoloured = await coverSuggestions(for: songs.compactMap(\.coverArt), in: container)
        guard !Task.isCancelled else { return }
        suggestedCovers = recoloured
        guard !usesPhotoCover else { return }
        chosenGradient = recoloured.first { $0.shape == preferredShape } ?? recoloured.first
    }

    /// Create-flow cover carousel. It shows the typed title. The carousel is not
    /// mounted while the keyboard is up (`showsLiveCoverCarousel`), so typing
    /// does not rebuild the cards on every keystroke.
    private var liveCarousel: some View {
        PlaylistCoverCarousel(
            title: name,
            gradientOptions: suggestedCovers,
            selectedGradient: chosenGradient,
            isPhotoSelected: usesPhotoCover,
            photoPreview: pickedPhoto,
            showsPhotoOption: true,
            onSelectPhoto: { selectPhotoCover() },
            onRequestPhotoPicker: { requestPhoto() },
            onSelectGradient: { spec in
                chosenGradient = spec
                usesPhotoCover = false
            }
        )
    }

    private func selectPhotoCover() {
        chosenGradient = nil
        usesPhotoCover = true
    }

    /// Makes the photo the cover and opens the photo-source dialog, registering the pickers first.
    private func requestPhoto() {
        selectPhotoCover()
        coverArtPickersEnabled = true
        isChoosingPhotoSource = true
    }

    /// Uploads the chosen cover for the new playlist: the picked photo as a JPEG, or the generated
    /// gradient (which is also remembered locally as the user's pick).
    private func applyChosenCover(to playlistId: String, in app: AppContainer) async {
        let covers = PlaylistCoverManager(
            serverState: app.serverState,
            serverService: app.serverService,
            downloadService: app.downloadService,
            artworkImageCache: app.artworkImageCache,
            colorExtractor: app.dominantColorExtractor
        )
        if usesPhotoCover {
            guard let photo = pickedPhoto, let jpeg = photo.jpegData(compressionQuality: 0.85) else { return }
            await covers.applyImageCover(jpeg, playlistId: playlistId)
            return
        }
        guard let spec = chosenGradient else { return }
        let coverTitle = name.trimmingCharacters(in: .whitespacesAndNewlines)
        await covers.applyGradientCover(spec, playlistId: playlistId, title: coverTitle)
        guard let serverId = app.serverState.activeServer?.id else { return }
        let store = PlaylistCoverStore(modelContainer: app.modelContainer)
        store.save(spec, playlistId: playlistId, serverId: serverId, isUserPicked: true)
    }
}

/// Lazily attaches image-picker covers so opening New Playlist does not pay for them up front.
private struct PhotoPickerPresentations: ViewModifier {
    let isActive: Bool
    @Binding var showsLibrary: Bool
    @Binding var showsCamera: Bool
    @Binding var cropTarget: CroppableImage?
    @Binding var showsFileImporter: Bool
    @Binding var pickedPhoto: UIImage?

    func body(content: Content) -> some View {
        if isActive {
            content
                .fullScreenCover(isPresented: $showsLibrary) { picker(.photoLibrary) }
                .fullScreenCover(isPresented: $showsCamera) { picker(.camera) }
                .fullScreenCover(item: $cropTarget) { pending in
                    SquareCropView(image: pending.image, onCrop: { accept($0) }, onCancel: { cropTarget = nil })
                }
                .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: Self.importableTypes,
                              allowsMultipleSelection: false) { result in importFile(result) }
        } else {
            content
        }
    }

    /// Still images the file importer offers.
    private static let importableTypes: [UTType] = [.jpeg, .png, .heic, .webP]

    private func accept(_ cropped: UIImage) {
        pickedPhoto = cropped
        cropTarget = nil
    }

    private func picker(_ source: UIImagePickerController.SourceType) -> some View {
        ImagePickerController(
            sourceType: source,
            allowsEditing: false,
            onPick: { queueCrop(of: $0) },
            onCancel: {}
        )
        .ignoresSafeArea()
    }

    private func importFile(_ result: Result<[URL], any Error>) {
        guard let url = try? result.get().first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        guard let encoded = try? Data(contentsOf: url) else { return }
        // A camera-roll HEIC can be 48 MP. Decode a bounded thumbnail off the main thread
        // so dismissing the picker does not drop a frame and the crop view does not hold
        // a ~190 MB full-resolution bitmap (the same treatment as the in-place editors).
        Task {
            let decoded = await Task.detached(priority: .userInitiated) {
                Self.boundedImage(from: encoded)
            }.value
            if let decoded { queueCrop(of: decoded) }
        }
    }

    /// A thumbnail no larger than 2048 px on its long side, oriented upright; the full decode when
    /// ImageIO cannot read the data.
    nonisolated private static func boundedImage(from encoded: Data) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2_048,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let source = CGImageSourceCreateWithData(encoded as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return UIImage(data: encoded) }
        return UIImage(cgImage: thumbnail)
    }

    /// Opens the crop view once the picker has finished dismissing.
    private func queueCrop(of image: UIImage) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            cropTarget = CroppableImage(image: image)
        }
    }
}
