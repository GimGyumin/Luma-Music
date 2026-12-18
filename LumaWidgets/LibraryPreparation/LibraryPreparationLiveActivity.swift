// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.

import WidgetKit
import SwiftUI

struct LibraryPreparationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LibraryPreparationActivityAttributes.self) { context in
            LockScreenPreparationView(context: context)
                .activitySystemActionForegroundColor(Color("LumaAccent"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PreparationSymbol(state: context.state, size: 40)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.phaseTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(context.attributes.serverName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    PercentText(state: context.state, size: 20)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        PreparationProgressBar(state: context.state)
                        PreparationFooter(state: context.state)
                    }
                    .padding(.top, 6)
                }
            } compactLeading: {
                Image(systemName: context.state.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(activityTint(context.state))
                    .accessibilityLabel(context.state.phaseTitle)
            } compactTrailing: {
                PercentText(state: context.state, size: 14)
            } minimal: {
                Image(systemName: context.state.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(activityTint(context.state))
                    .accessibilityLabel(context.state.phaseTitle)
            }
            .keylineTint(activityTint(context.state))
        }
    }
}

private struct LockScreenPreparationView: View {
    let context: ActivityViewContext<LibraryPreparationActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                PreparationSymbol(state: context.state, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.phaseTitle)
                        .font(.headline)
                        .lineLimit(1)
                    Text(context.attributes.serverName)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                PercentText(state: context.state, size: 28)
            }
            PreparationProgressBar(state: context.state)
            PreparationFooter(state: context.state)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .accessibilityElement(children: .combine)
    }
}

private struct PercentText: View {
    let state: LibraryPreparationActivityAttributes.ContentState
    let size: CGFloat

    var body: some View {
        Group {
            if state.isFinished {
                Image(systemName: state.failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: size * 0.9, weight: .semibold))
            } else if let fraction = state.fraction {
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
            } else {
                ProgressView().controlSize(size < 20 ? .mini : .small)
            }
        }
        .foregroundStyle(activityTint(state))
        .fixedSize()
    }
}

/// A thin capsule bar; while the total is unknown it waits rather than show 0 %.
private struct PreparationProgressBar: View {
    let state: LibraryPreparationActivityAttributes.ContentState

    var body: some View {
        if let fraction = state.fraction {
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
                .tint(activityTint(state))
                .accessibilityLabel(state.phaseTitle)
        }
    }
}

/// Count on the left, expected time on the right; nothing when there is neither.
private struct PreparationFooter: View {
    let state: LibraryPreparationActivityAttributes.ContentState

    var body: some View {
        let count = state.phase == .covers && state.coversTotal > 0 && !state.isFinished
        let eta = state.isFinished ? nil : state.estimatedCompletion
        if count || eta != nil {
            HStack(spacing: 8) {
                if count {
                    Text("\(min(max(0, state.coversCompleted), state.coversTotal).formatted()) / \(state.coversTotal.formatted())")
                        .monospacedDigit()
                }
                Spacer(minLength: 4)
                if let eta {
                    Text(state.etaTitle ?? "")
                    Text(eta, style: .time).monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }
}

/// The app shares a bounded 128px frame; the extension never fetches or decodes the original.
private struct PreparationSymbol: View {
    let state: LibraryPreparationActivityAttributes.ContentState
    let size: CGFloat

    var body: some View {
        Group {
            if let id = state.activeCoverArtId, let image = SharedWidgetData.image(forFilename: "\(id).jpg", maxPixels: 128) {
                Image(platformImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: state.symbol)
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(activityTint(state))
            }
        }
        .frame(width: size, height: size)
        .background(activityTint(state).opacity(0.13))
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
        .accessibilityHidden(true)
    }
}

private func activityTint(_ state: LibraryPreparationActivityAttributes.ContentState) -> Color {
    state.failed ? .orange : Color("LumaAccent")
}

