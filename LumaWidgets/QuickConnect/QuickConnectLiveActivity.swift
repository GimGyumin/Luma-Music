// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.

import Foundation
import WidgetKit
import SwiftUI
import ActivityKit

/// Follows the shape of the system's own Live Activities: a small symbol and
/// title, the code as the one large element, and a single status line.
struct QuickConnectLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: QuickConnectActivityAttributes.self) { context in
            QuickConnectLockScreenView(context: context)
                .activitySystemActionForegroundColor(.lumaAccent)
                .widgetURL(QuickConnectActivityAttributes.deepLink)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text("Quick Connect")
                    } icon: {
                        QuickConnectSymbol(phase: context.state.phase)
                    }
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.serverName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        QuickConnectCode(context: context, size: 40)
                        QuickConnectStatus(context: context)
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                QuickConnectSymbol(phase: context.state.phase)
            } compactTrailing: {
                // Fixed size: a six-digit code must never be shortened.
                Text(context.state.code)
                    .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.lumaAccent)
                    .fixedSize()
                    .accessibilityLabel(Text(context.state.codeAccessibilityLabel ?? "Quick Connect code"))
                    .accessibilityValue(context.state.code)
            } minimal: {
                QuickConnectSymbol(phase: context.state.phase)
            }
            .keylineTint(.lumaAccent)
            .widgetURL(QuickConnectActivityAttributes.deepLink)
        }
    }
}

private struct QuickConnectLockScreenView: View {
    let context: ActivityViewContext<QuickConnectActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                QuickConnectSymbol(phase: context.state.phase)
                Text("Quick Connect")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                Text(context.attributes.serverName)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            QuickConnectCode(context: context, size: 46)
            QuickConnectStatus(context: context)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }
}

/// "482 193": grouped like the system's verification codes. The text scales
/// down instead of being cut, and VoiceOver reads the digits without the gap.
private struct QuickConnectCode: View {
    let context: ActivityViewContext<QuickConnectActivityAttributes>
    let size: CGFloat

    private var grouped: String {
        let code = context.state.code
        guard code.count == 6, code.allSatisfy(\.isNumber) else { return code }
        return String(code.prefix(3)) + " " + String(code.suffix(3))
    }

    var body: some View {
        Text(grouped)
            .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .contentTransition(.numericText())
            .opacity(context.state.isTerminal ? 0.45 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(Text(context.state.codeAccessibilityLabel ?? "Quick Connect code"))
            .accessibilityValue(context.state.code)
    }
}

private struct QuickConnectStatus: View {
    let context: ActivityViewContext<QuickConnectActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(context.state.status)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(context.state.phase == .failed ? .orange : .primary)
            if let detail = context.visibleDetail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private extension ActivityViewContext where Attributes == QuickConnectActivityAttributes {
    var visibleDetail: String? {
        guard !state.isTerminal else { return nil }
        return isStale ? (state.staleDetail ?? state.detail) : state.detail
    }
}

private struct QuickConnectSymbol: View {
    let phase: QuickConnectActivityPhase

    private var name: String {
        switch phase {
        case .signedIn: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle.fill"
        case .expired: "clock.badge.xmark.fill"
        case .waiting, .verifying, .signingIn: "key.horizontal.fill"
        }
    }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(phase == .signedIn ? .green : phase == .failed ? .orange : .lumaAccent)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }
}
