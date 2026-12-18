// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

struct AlbumIPadHeaderLayout: Layout {
    let coverSize: CGSize

    private struct Frames {
        let size: CGSize
        let artwork: CGRect
        let title: CGRect
        let controls: CGRect
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let minimumWidth = coverSize.width + LumaSpacing.xxxl + LumaAlbumLayout.wideMinimumInfoWidth
        let proposedWidth = proposal.width ?? minimumWidth
        let width = proposedWidth.isFinite ? proposedWidth : minimumWidth
        return frames(for: width, subviews: subviews)?.size ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let frames = frames(for: bounds.width, subviews: subviews) else { return }
        for (subview, frame) in zip(subviews, [frames.artwork, frames.title, frames.controls]) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func frames(for width: CGFloat, subviews: Subviews) -> Frames? {
        guard subviews.count == 3 else { return nil }
        let infoLeading = coverSize.width + LumaSpacing.xxxl
        let sideBySide = width >= infoLeading + LumaAlbumLayout.wideMinimumInfoWidth
        let infoWidth = sideBySide ? width - infoLeading : width
        let textProposal = ProposedViewSize(width: infoWidth, height: nil)
        let titleHeight = subviews[1].sizeThatFits(textProposal).height
        let controlsHeight = subviews[2].sizeThatFits(textProposal).height
        let infoHeight = titleHeight + LumaSpacing.l + controlsHeight
        let height = sideBySide ? max(coverSize.height, infoHeight) : coverSize.height + LumaSpacing.l + infoHeight
        let titleTop = sideBySide ? (height - infoHeight) / 2 : coverSize.height + LumaSpacing.l
        let leading = sideBySide ? infoLeading : 0
        return Frames(
            size: CGSize(width: width, height: height),
            artwork: CGRect(origin: .zero, size: coverSize),
            title: CGRect(x: leading, y: titleTop, width: infoWidth, height: titleHeight),
            controls: CGRect(x: leading, y: height - controlsHeight, width: infoWidth, height: controlsHeight)
        )
    }
}
