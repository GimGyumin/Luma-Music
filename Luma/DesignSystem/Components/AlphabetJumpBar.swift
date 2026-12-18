// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

extension View {
    @ViewBuilder func lumaSectionIndexLabel(_ label: String?) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            sectionIndexLabel(label)
        } else {
            self
        }
    }

    /// On iOS 26 the system list index handles layout, scrubbing and VoiceOver by itself.
    /// Earlier systems and macOS have no such control, so they get the hand-drawn bar.
    @ViewBuilder func lumaListIndex(letters: Set<String>, isVisible: Bool,
                                       onSelect: @escaping (String) -> Void) -> some View {
        if #available(iOS 26.0, *) {
            listSectionIndexVisibility(isVisible ? .visible : .hidden)
        } else {
            jumpBarInset(letters: letters, isVisible: isVisible, onSelect: onSelect)
        }
    }

    /// Docks the fallback jump bar along the trailing edge without overlapping the rows.
    private func jumpBarInset(letters: Set<String>, isVisible: Bool,
                              onSelect: @escaping (String) -> Void) -> some View {
        safeAreaInset(edge: .trailing, spacing: 0) {
            if isVisible {
                AlphabetJumpBar(availableLetters: letters, onLetterTap: onSelect)
                    .padding(.trailing, 4)
            }
        }
    }
}

/// Vertical A–Z (+ "#") scrubber for systems without a native list section index.
/// Letters with no matching section are drawn faded and are skipped while scrubbing.
struct AlphabetJumpBar: View {
    let availableLetters: Set<String>
    let onLetterTap: (String) -> Void

    @State private var voiceOverLetter: String?
    @State private var scrubbedLetter: String?
    @State private var previousHapticAt: Date = .distantPast

    private static let indexLetters: [String] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ#".map { String($0) }

    /// Each row is 16 pt tall with 2 pt between rows; the column starts below 8 pt of padding.
    private static let rowPitch: CGFloat = 18
    private static let columnInset: CGFloat = 8
    /// Shortest gap between two selection haptics while scrubbing.
    private static let hapticSpacing: TimeInterval = 0.04

    var body: some View {
        letterColumn
            .modifier(
                AlphabetIndexAccessibility(
                    availableLetters: availableLetters,
                    letters: Self.indexLetters,
                    focusedLetter: $voiceOverLetter,
                    onLetterTap: onLetterTap
                )
            )
    }

    private var letterColumn: some View {
        VStack(spacing: 2) {
            ForEach(Self.indexLetters, id: \.self) { glyph in
                Text(glyph)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 14, height: 16)
                    .foregroundStyle(tint(for: glyph))
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .gesture(scrubGesture)
    }

    private var scrubGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                scrub(to: Self.letter(atY: drag.location.y), at: Date())
            }
            .onEnded { _ in
                scrubbedLetter = nil
            }
    }

    private func tint(for glyph: String) -> Color {
        availableLetters.contains(glyph) ? Color.lumaAccent : Color.secondary.opacity(0.3)
    }

    /// Maps a vertical touch position to the row under it, pinned to the first and last rows.
    private static func letter(atY y: CGFloat) -> String {
        let row = Int((y - columnInset) / rowPitch)
        let lastRow = indexLetters.count - 1
        return indexLetters[min(max(row, 0), lastRow)]
    }

    /// Reports a newly reached letter once, with a throttled selection haptic.
    private func scrub(to glyph: String, at moment: Date) {
        let isNewLetter = glyph != scrubbedLetter
        let hasSection = availableLetters.contains(glyph)
        let hapticReady = moment.timeIntervalSince(previousHapticAt) > Self.hapticSpacing
        guard isNewLetter && hasSection && hapticReady else { return }

        scrubbedLetter = glyph
        previousHapticAt = moment
        voiceOverLetter = glyph
        HapticFeedback.selection.trigger()
        onLetterTap(glyph)
    }
}

/// Presents the whole bar to VoiceOver as one adjustable element that steps through the
/// letters that actually have a section.
private struct AlphabetIndexAccessibility: ViewModifier {
    let availableLetters: Set<String>
    let letters: [String]
    @Binding var focusedLetter: String?
    let onLetterTap: (String) -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "Alphabet index", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            .accessibilityValue(focusedLetter ?? "")
            .accessibilityAdjustableAction { direction in
                step(direction)
            }
    }

    private func step(_ direction: AccessibilityAdjustmentDirection) {
        let reachable = letters.filter { availableLetters.contains($0) }
        guard let lastPosition = reachable.indices.last else { return }

        let position = focusedLetter.flatMap { reachable.firstIndex(of: $0) }
        let target: Int
        switch direction {
        case .increment:
            if let position {
                target = min(position + 1, lastPosition)
            } else {
                target = 0
            }
        case .decrement:
            if let position {
                target = max(position - 1, 0)
            } else {
                target = lastPosition
            }
        @unknown default:
            return
        }

        let chosen = reachable[target]
        focusedLetter = chosen
        onLetterTap(chosen)
    }
}

// MARK: - Helpers

/// The uppercased initial of `name`, or "#" when the name is empty or does not start with a letter.
func alphabetFirstLetter(of name: String) -> String {
    guard let initial = name.first.map({ String($0).uppercased() }),
          initial.first?.isLetter == true
    else { return "#" }
    return initial
}

extension Collection {
    /// Every index letter used by the elements' names at `keyPath`.
    func availableAlphabetLetters(keyPath: KeyPath<Element, String>) -> Set<String> {
        reduce(into: Set<String>()) { letters, element in
            letters.insert(alphabetFirstLetter(of: element[keyPath: keyPath]))
        }
    }
}

/// The identifier of the first item filed under `letter`, if any.
func firstAlphabetItemID<T: Identifiable>(
    forLetter letter: String,
    in items: [T],
    keyPath: KeyPath<T, String>
) -> T.ID? {
    guard let match = items.first(where: { alphabetFirstLetter(of: $0[keyPath: keyPath]) == letter }) else {
        return nil
    }
    return match.id
}
