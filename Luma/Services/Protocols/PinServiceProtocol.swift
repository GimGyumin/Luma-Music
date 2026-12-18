// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

nonisolated enum PinError: Error, LocalizedError {
    case limitReached

    var errorDescription: String? {
        switch self {
        case .limitReached:
            return String(
                localized: "You can pin up to 6 items to Home.",
                bundle: AppUILanguage.localizationBundle,
                locale: AppUILanguage.locale
            )
        }
    }
}

@MainActor
protocol PinServiceProtocol: AnyObject {
    func pin(
        itemType: PinnedItemType,
        itemId: String,
        displayName: String,
        displaySubtitle: String,
        coverArtId: String?,
        serverId: UUID
    ) throws
    func unpin(itemType: PinnedItemType, itemId: String)
    func isPinned(itemType: PinnedItemType, itemId: String) -> Bool
    func isPinnedInBackground(itemType: PinnedItemType, itemId: String) async -> Bool
    func reorder(items: [PinnedItem])
    func currentPinnedCount() -> Int
}

extension PinServiceProtocol {
    func isPinnedInBackground(itemType: PinnedItemType, itemId: String) async -> Bool {
        isPinned(itemType: itemType, itemId: itemId)
    }
}
