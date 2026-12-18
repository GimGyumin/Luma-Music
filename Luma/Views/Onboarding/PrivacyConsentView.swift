// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import SwiftUI

/// When the privacy notice is still to be answered.
nonisolated enum PrivacyConsent {
    /// Raise when what Luma sends changes enough to ask again.
    static let version = 1
    static let acceptedKey = "luma.privacy.acceptedVersion"

    static func needsPrompt(accountID: UUID?, acceptedVersion: Int) -> Bool {
        accountID != nil && acceptedVersion < version
    }

    /// UI automation drives the app without answering consent sheets.
    static var isSuppressed: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("--luma-ui-testing") && !arguments.contains("--luma-show-privacy-consent")
        #else
        return false
        #endif
    }
}

/// A consent card: a symbol, a left-aligned title and explanation, a link to
/// more, a small note, and the two choices at the bottom.
struct ConsentSheet: View {
    let symbol: String
    let title: LocalizedStringKey
    let paragraphs: [LocalizedStringKey]
    let footnote: LocalizedStringKey
    let acceptTitle: LocalizedStringKey
    var declineTitle: LocalizedStringKey = "Not Now"
    let onAccept: () -> Void
    let onDecline: () -> Void

    @State private var showsPrivacyGuide = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LumaSpacing.l) {
                Image(systemName: symbol)
                    .font(.system(size: 72))
                    .foregroundStyle(LumaColors.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.top, LumaSpacing.xxxl)
                    .padding(.bottom, LumaSpacing.l)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                ForEach(paragraphs.indices, id: \.self) { index in
                    Text(paragraphs[index])
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                Button {
                    showsPrivacyGuide = true
                } label: {
                    Label("Learn More", systemImage: "info.circle.fill")
                }
                .buttonStyle(.borderless)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, LumaSpacing.xxl)
            .padding(.bottom, LumaSpacing.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: LumaSpacing.m) {
                Text(footnote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onAccept) { Text(acceptTitle) }
                    .buttonStyle(SetupPrimaryButtonStyle(isCapsule: true))
                    .accessibilityIdentifier("consent.accept")
                Button(action: onDecline) {
                    Text(declineTitle)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("consent.decline")
            }
            .padding(.horizontal, LumaSpacing.xxl)
            .padding(.vertical, LumaSpacing.m)
            .background(.background)
        }
        .interactiveDismissDisabled()
        .sheet(isPresented: $showsPrivacyGuide) {
            NavigationStack {
                GuideView(guide: .privacy)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            LumaToolbarCloseButton { showsPrivacyGuide = false }
                        }
                    }
            }
        }
    }
}

extension ConsentSheet {
    /// Shown right after sign-in.
    static func privacy(onAccept: @escaping () -> Void, onDecline: @escaping () -> Void) -> ConsentSheet {
        ConsentSheet(
            symbol: "hand.raised.fill",
            title: "Your Data and Privacy",
            paragraphs: [
                "Luma keeps your server passwords, downloads, and listening history on this device.",
                "To find lyrics and information about music, Luma can send song, artist, and album names to LRCLIB, MusicBrainz, and Wikipedia.",
            ],
            footnote: "Apple Music lookup and diagnostics sharing stay off unless you turn them on. If you disagree, sign-in is canceled.",
            acceptTitle: "Agree",
            declineTitle: "Disagree",
            onAccept: onAccept, onDecline: onDecline)
    }

    /// Shown before diagnostics sharing is turned on.
    static func diagnostics(onAccept: @escaping () -> Void, onDecline: @escaping () -> Void) -> ConsentSheet {
        ConsentSheet(
            symbol: "waveform.path.ecg.rectangle",
            title: "Share Diagnostics",
            paragraphs: [
                "When sharing is on, crash and performance data are sent to Google Firebase to help fix problems.",
                "Song titles, lyrics, account details, and server addresses are not included in Luma’s reports.",
            ],
            footnote: "You can turn sharing off at any time. Firebase may need an app restart before queued data is no longer sent.",
            acceptTitle: "Agree and Turn On",
            onAccept: onAccept, onDecline: onDecline)
    }
}

/// Presents the privacy notice once an account is signed in and unanswered.
struct PrivacyConsentPresenter: ViewModifier {
    let accountID: UUID?
    var isActive = true
    let onDecline: (UUID) -> Void

    @AppStorage(PrivacyConsent.acceptedKey) private var acceptedVersion = 0

    private var isPresented: Bool {
        isActive && !PrivacyConsent.isSuppressed
            && PrivacyConsent.needsPrompt(accountID: accountID, acceptedVersion: acceptedVersion)
    }

    func body(content: Content) -> some View {
        // The answer dismisses the sheet; it cannot be swiped away.
        content.sheet(isPresented: .constant(isPresented)) {
            ConsentSheet.privacy(
                onAccept: { acceptedVersion = PrivacyConsent.version },
                onDecline: { if let accountID { onDecline(accountID) } })
        }
    }
}
