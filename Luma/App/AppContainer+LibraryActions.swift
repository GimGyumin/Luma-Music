// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import OSLog

/// What Home stores about a pinned item, so it can draw the tile before any request completes.
struct HomePin {
    let kind: PinnedItemType
    let id: String
    let title: String
    var subtitle = ""
    let coverID: String?
}

/// Menu actions that every page, row and context menu offers for a library item. The feedback
/// (haptic, toast, rollback message) belongs to the action, so it is the same wherever it starts.
extension AppContainer {
    enum HomePinOutcome {
        case pinned
        /// The pin list is full; the caller presents `homePinLimitAlert`.
        case listFull
        case unavailable
    }

    @discardableResult
    func pinToHome(_ item: HomePin) -> HomePinOutcome {
        guard let serverID = serverState.activeServer?.id else { return .unavailable }
        do {
            try pinService.pin(itemType: item.kind, itemId: item.id, displayName: item.title,
                               displaySubtitle: item.subtitle, coverArtId: item.coverID, serverId: serverID)
        } catch PinError.limitReached {
            HapticFeedback.warning.trigger()
            return .listFull
        } catch {
            Logger.pin.error("Pinning to Home failed: \(error.logSummary, privacy: .public)")
            return .unavailable
        }
        HapticFeedback.success.trigger()
        toastService.showConfirmation(
            String(localized: "Pinned to Home", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
        )
        return .pinned
    }

    func unpinFromHome(_ kind: PinnedItemType, id: String) {
        HapticFeedback.light.trigger()
        pinService.unpin(itemType: kind, itemId: id)
    }

    /// Flips the star from the state shown when it was tapped. The shared store changes at once and
    /// rolls back if the server refuses, which a toast then explains.
    func toggleFavorite(_ type: FavoriteType, id: String, isFavorite: Bool) {
        HapticFeedback.light.trigger()
        Task {
            do {
                if isFavorite {
                    try await favoritesService.unstar(itemType: type, itemId: id)
                } else {
                    try await favoritesService.star(itemType: type, itemId: id)
                }
            } catch {
                toastService.showError(error.localizedDescription)
            }
        }
    }
}
