// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

@Observable
final class AccountSheetPresentation {
    enum Destination: String, Identifiable {
        case account, preferences, signIn
        var id: Self { self }

        static func profile(serverState: ServerState?, opensSettings: Bool = false) -> Self {
            guard serverState?.authenticatedAccountID != nil else { return .signIn }
            return opensSettings ? .preferences : .account
        }
    }
    var destination: Destination?
}

struct AccountSheetContent: View {
    @State private var destination: AccountSheetPresentation.Destination
    let container: AppContainer?

    init(destination: AccountSheetPresentation.Destination, container: AppContainer?) {
        self.container = container
        // Resolve once for this presentation so a successful login stays on the
        // sign-in sheet until that sheet finishes its own dismissal.
        _destination = State(initialValue: container?.serverState.authenticatedAccountID == nil ? .signIn : destination)
    }

    var body: some View {
        Group {
            switch destination {
            case .account: AccountSheetView()
            case .preferences: NavigationStack { SettingsView() }
            case .signIn:
                if let container { LumaServerSignInSheet(container: container) }
            }
        }
        .presentationDetents([.large])
        .modifier(AccountSheetSizing(isSignIn: destination == .signIn))
        .presentationDragIndicator(.hidden)
    }
}

private struct AccountSheetSizing: ViewModifier {
    let isSignIn: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isSignIn {
            content.presentationSizing(.page)
        } else {
            content.presentationSizing(.form)
        }
    }
}

/// Account popup presented from the root-tab profile button.
///
/// This is the account home on iOS: the signed-in identity, the server it
/// connects to, and the optional services tied to that account
/// (ListenBrainz, external release links). App configuration lives in
/// `SettingsView`, reached from the last row.
struct AccountSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            AccountSheetHome()
                .navigationDestination(for: AccountSheetDestination.self) { destination in
                    switch destination {
                    case .account: AccountSettingsView(onLoggedOut: { dismiss() })
                    case .server: AccountSheetServerDestination()
                    case .listenBrainz: ListenBrainzSettingsView()
                    case .externalProviders: ExternalProvidersSettingsView()
                    case .preferences: SettingsView()
                    case .help: HelpSettingsView()
                    }
                }
        }
    }
}

private struct AccountSheetServerDestination: View {
    @Environment(\.appContainer) private var container

    var body: some View {
        if let container, let server = container.serverState.activeServer {
            ServerSettingsView(server: server)
        } else {
            ContentUnavailableView(
                String(localized: "No Server", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale),
                systemImage: "server.rack",
                description: Text(String(localized: "Add a server to configure it here.", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
            )
        }
    }
}

/// Account and index refreshes only redraw the list, not the stack that owns
/// Settings and its pushed pages.
private struct AccountSheetHome: View {
    @Environment(\.appContainer) private var container
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showAccountVerification = false
    @State private var confirmsSignOut = false
    @State private var signOutError: String?

    private var server: ServerSnapshot? { container?.serverState.activeServer }

    private var displayName: String {
        server?.username ?? String(localized: "Not Signed In", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale)
    }

    private var serverHost: String {
        (server?.baseURL ?? "")
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
    }

    var body: some View {
        List {
            profileSection
            LibraryPreparationAccountSection()
            optionsSection
            if let server, let url = URL(string: server.baseURL), ["http", "https"].contains(url.scheme?.lowercased()) {
                webSection(url)
            }
            actionsSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text("Account"))
        .modifier(SettingsSubpageStyle())
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                LumaToolbarCloseButton { dismiss() }
                    .accessibilityIdentifier("luma.account.sheet.close")
            }
        }
        .modifier(AccountVerificationSignInSheet(isPresented: $showAccountVerification))
        .modifier(AccountSignOutAlert(isPresented: $confirmsSignOut, onLoggedOut: { dismiss() },
                                      onFailure: { signOutError = $0 }))
    }

    private var profileSection: some View {
        Section {
            NavigationLink(value: AccountSheetDestination.account) {
                HStack(spacing: LumaSpacing.m) {
                    LumaProfileAvatar(username: displayName, size: 60)
                    profileText(displayName, detail: String(localized: "Account Info and Password", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale))
                }
                .padding(.vertical, LumaSpacing.xs)
            }
            .accessibilityIdentifier("luma.account.details")
            if server != nil, container?.serverState.needsSubsonicVerification == true {
                AccountVerificationRow(isPresentingSignIn: $showAccountVerification)
            }
            if server != nil {
                NavigationLink(value: AccountSheetDestination.server) {
                    HStack(spacing: LumaSpacing.m) {
                        SettingsIcon(systemImage: "server.rack", color: .blue)
                            .frame(width: 60)
                        profileText(String(localized: "Server", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), detail: serverHost)
                    }
                    .padding(.vertical, LumaSpacing.xs)
                }
                .accessibilityIdentifier("luma.account.server")
            }
        } footer: {
            if let signOutError {
                Text(signOutError).foregroundStyle(.red)
            } else if server != nil {
                SettingsSectionFooter("Your sign-in is saved in the Keychain on this device.")
            }
        }
    }

    private func profileText(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var optionsSection: some View {
        Section {
            NavigationLink("Settings", value: AccountSheetDestination.preferences)
            NavigationLink("ListenBrainz", value: AccountSheetDestination.listenBrainz)
            NavigationLink("External Apps", value: AccountSheetDestination.externalProviders)
            NavigationLink("Privacy") { GuideView(guide: .privacy) }
        }
    }

    private func webSection(_ url: URL) -> some View {
        Section {
            Button("Open Server in Browser") { ExternalLinkOpener.open(url) }
        } footer: {
            SettingsSectionFooter("Manage music, users, and shares on your server’s web page.")
        }
    }

    /// Two actions side by side, stacked at accessibility text sizes.
    ///
    /// The tiles live in the section footer, not in a list row: a `NavigationLink`
    /// inside a row takes taps for the whole row, so the Help link used to answer
    /// taps on Sign Out. A footer is not a row, so each tile keeps its own taps.
    private var actionsSection: some View {
        Section {
        } footer: {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: LumaSpacing.s))
                : AnyLayout(HStackLayout(spacing: LumaSpacing.s))
            layout {
                NavigationLink(value: AccountSheetDestination.help) {
                    actionLabel(String(localized: "Help", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "questionmark.circle")
                }
                .foregroundStyle(LumaColors.controlAccent)
                if server != nil {
                    Button { confirmsSignOut = true } label: {
                        actionLabel(String(localized: "Sign Out", bundle: AppUILanguage.localizationBundle, locale: AppUILanguage.locale), systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .foregroundStyle(Color.red)
                    .disabled(container?.serverState.isSigningOut == true)
                }
            }
            .buttonStyle(.plain)
            .navigationLinkIndicatorVisibility(.hidden)
            .textCase(nil)
        }
    }

    private func actionLabel(_ title: String, systemImage: String) -> some View {
        VStack(spacing: LumaSpacing.xs) {
            Image(systemName: systemImage).font(.title3)
            Text(title).font(.subheadline)
        }
        .frame(maxWidth: .infinity, minHeight: 68)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .contentShape(Rectangle())
    }
}

private enum AccountSheetDestination: Hashable {
    case account
    case server
    case listenBrainz
    case externalProviders
    case preferences
    case help
}
