// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UIKit

struct AudioQualityLabelView: View {
    enum Style {
        /// Player scrubber: compact rounded-rectangle chip.
        case pill
        /// Full player scrubber: flat Dolby mark and wordmark.
        case scrubberAtmos
        /// Album header: Apple Music–style mark + title, no capsule.
        case album
    }

    let quality: AudioQualityKind
    var foreground: Color = .primary
    /// When false, renders plain label text (no glass capsule, padding, or detail sheet).
    var interactive: Bool = true
    var style: Style = .pill
    var compact: Bool = false
    /// Full-player reference uses the bare lossless mark on the scrubber row,
    /// while the label still opens the quality detail sheet.
    var showsChipBackground: Bool = true

    @State private var showDetail = false

    var body: some View {
        switch style {
        case .album:
            albumMark
                .foregroundStyle(foreground)
                .accessibilityLabel(quality.title)
        case .pill, .scrubberAtmos:
            if interactive {
                Button {
                    // Disable the system presentation slide-up; the card animates from center.
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        showDetail = true
                    }
                } label: {
                    if style == .scrubberAtmos {
                        atmosWordmark
                            .frame(minHeight: 22)
                            .contentShape(Rectangle())
                    } else {
                        pillContent
                            .foregroundStyle(foreground)
                            .padding(.horizontal, compact ? 7 : 10)
                            .padding(.vertical, compact ? 4 : 6)
                            .background {
                                if showsChipBackground {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(foreground.opacity(compact ? 0.16 : 0.22))
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
                .buttonStyle(.plain)
                .lumaFullScreenCover(isPresented: $showDetail) {
                    AudioQualityDetailOverlay(quality: quality, isPresented: $showDetail)
                        .presentationBackground(.clear)
                }
            } else if style == .scrubberAtmos {
                atmosWordmark
            } else {
                pillContent
                    .foregroundStyle(foreground)
            }
        }
    }

    private var atmosWordmark: some View {
        mark(height: 12, spacing: 3, font: .system(size: 16, weight: .medium))
            .foregroundStyle(foreground.opacity(0.78))
            .fixedSize(horizontal: true, vertical: false)
    }

    private var pillContent: some View {
        mark(height: 10, spacing: 6, font: .system(size: 12, weight: .semibold))
            .fixedSize(horizontal: true, vertical: false)
    }

    private var albumMark: some View {
        mark(height: 9, spacing: 4, font: .system(size: 13, weight: .medium))
    }

    private func mark(height: CGFloat, spacing: CGFloat, font: Font) -> some View {
        HStack(spacing: spacing) {
            AudioFormatSymbol(quality: quality, height: height)
            Text(quality.title)
                .font(font)
                .lineLimit(1)
        }
    }
}

/// Centered card — Apple alert–style scale + fade (not a bottom sheet).
private struct AudioQualityDetailOverlay: View {
    let quality: AudioQualityKind
    @Binding var isPresented: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appContainer) private var container
    @State private var showsSettings = false
    @State private var appeared = false
    @State private var dragOffset: CGFloat = 0

    private var betterAvailable: String? {
        return PlaybackQualityPresentation.betterAvailable(than: quality,
                                                          catalog: container?.playerState.currentTrack)
    }

    private var dismissAnimation: Animation {
        LumaAnimation.dismiss(reduceMotion: reduceMotion)
    }

    var body: some View {
        ZStack {
            // Slight dim only — the player stays visible behind the centered card
            // instead of being covered by a full-screen material blur.
            Color.black.opacity(0.3)
                .opacity(appeared ? 1 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { dismiss() }

            VStack(spacing: 0) {
                AudioFormatSymbol(quality: quality, height: 42)
                    .foregroundStyle(Color.white.opacity(0.62))
                    .padding(.top, LumaSpacing.s)
                    .padding(.bottom, 36)

                Text(quality.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, LumaSpacing.xs)

                Text(quality.detailLine)
                    .font(.body.weight(.regular))
                    .foregroundStyle(Color.white.opacity(0.48))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, betterAvailable == nil ? LumaSpacing.l : LumaSpacing.s)

                if let betterAvailable {
                    Text(betterAvailable)
                        .font(.body)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, LumaSpacing.l)
                }

                Button {
                    // Present from the current host. Dismissing both this cover
                    // and Now Playing before opening a root sheet races UIKit.
                    showsSettings = true
                } label: {
                    Text("Audio Quality Settings")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .lumaPlainCapsule(fill: Color.white.opacity(0.16))
                }
                .buttonStyle(.plain)
                .padding(.bottom, LumaSpacing.s)

                Button {
                    dismiss()
                } label: {
                    Text("OK")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.black.opacity(0.88))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .lumaPlainCapsule(fill: .white)
                }
                .buttonStyle(.plain)
            }
            .padding(LumaSpacing.xl)
            .frame(maxWidth: 320)
            .background {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.regularMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(Color.black.opacity(0.22))
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                    )
            }
            .shadow(color: .black.opacity(0.34), radius: 30, y: 14)
            .padding(.horizontal, 30)
            .offset(y: dragOffset)
            // Apple alert: start slightly large + faded, spring into place.
            .scaleEffect(appeared ? 1.0 : (reduceMotion ? 1.0 : 1.14))
            .opacity(appeared ? 1 : 0)
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        dragOffset = max(0, value.translation.height)
                    }
                    .onEnded { value in
                        if value.translation.height > 80 || value.predictedEndTranslation.height > 200 {
                            dismiss()
                        } else {
                            withAnimation(LumaAnimation.present(reduceMotion: reduceMotion)) {
                                dragOffset = 0
                            }
                        }
                    }
            )
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            withAnimation(LumaAnimation.present(reduceMotion: reduceMotion)) {
                appeared = true
            }
        }
        .sheet(isPresented: $showsSettings, onDismiss: dismiss) {
            if let settings = container?.streamingSettings {
                NavigationStack {
                    AudioQualitySettingsView(settings: settings)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                LumaToolbarCloseButton { showsSettings = false }
                                    .accessibilityIdentifier("player.audio-quality.close")
                            }
                        }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
            }
        }
    }

    private func dismiss() {
        withAnimation(dismissAnimation) {
            appeared = false
            dragOffset = 0
        }
        let delay = reduceMotion ? 0.15 : 0.22
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                isPresented = false
            }
        }
    }
}
