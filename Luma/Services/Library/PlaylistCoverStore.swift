// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftData
import OSLog

/// Loads and saves this device's `PlaylistCoverChoice` records, one per `(playlistId, serverId)`. It works
/// on the container's `mainContext`, so `@Query` sees every save right away (the same approach as the pin
/// store); that is why it is `@MainActor`.
@MainActor
struct PlaylistCoverStore {
    private let modelContainer: ModelContainer

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    private static func match(_ playlistId: String, _ serverId: UUID) -> Predicate<PlaylistCoverChoice> {
        #Predicate<PlaylistCoverChoice> { record in
            record.playlistId == playlistId && record.serverId == serverId
        }
    }

    /// The stored gradient choice for this playlist, or `nil` if none / the stored form no longer exists.
    func choice(playlistId: String, serverId: UUID) -> PlaylistCoverChoice? {
        firstRecord(playlistId, serverId, in: modelContainer.mainContext)
    }

    /// Inserts or updates the choice. A system default (`isUserPicked == false`) is ignored when the user
    /// has already picked a cover, so applying a default later can't undo a real choice.
    func save(_ spec: PlaylistGradientSpec, playlistId: String, serverId: UUID, isUserPicked: Bool) {
        let context = modelContainer.mainContext
        if let record = firstRecord(playlistId, serverId, in: context) {
            guard isUserPicked || !record.isUserPicked else { return }
            Self.overwrite(record, with: spec, isUserPicked: isUserPicked)
        } else {
            let record = PlaylistCoverChoice(playlistId: playlistId, serverId: serverId, spec: spec, isUserPicked: isUserPicked)
            context.insert(record)
        }
        do {
            try context.save()
        } catch {
            Logger.playlist.warning("PlaylistCoverStore: save failed: \(error)")
        }
    }

    /// Deletes every choice stored for the playlist; used when the playlist itself is deleted.
    func remove(playlistId: String, serverId: UUID) {
        let context = modelContainer.mainContext
        let everyMatch = FetchDescriptor(predicate: Self.match(playlistId, serverId))
        guard let records = try? context.fetch(everyMatch), !records.isEmpty else { return }
        for record in records {
            context.delete(record)
        }
        do {
            try context.save()
        } catch {
            Logger.playlist.warning("PlaylistCoverStore: remove failed: \(error)")
        }
    }

    private func firstRecord(_ playlistId: String, _ serverId: UUID, in context: ModelContext) -> PlaylistCoverChoice? {
        var request = FetchDescriptor(predicate: Self.match(playlistId, serverId))
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }

    private static func overwrite(_ record: PlaylistCoverChoice, with spec: PlaylistGradientSpec, isUserPicked: Bool) {
        record.shapeRawValue = spec.shape.rawValue
        record.red = spec.red
        record.green = spec.green
        record.blue = spec.blue
        record.isUserPicked = isUserPicked
        record.updatedAt = Date()
    }
}
