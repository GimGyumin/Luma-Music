// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AuthenticationServices
import UIKit

@MainActor
enum PasswordAutoFillOffer {
    static func saveAfterSuccessfulLogin(serverURL: URL, username: String, password: String) async {
        guard #available(iOS 26.2, *), !username.isEmpty, !password.isEmpty,
              let scope = ASAutoFillURLScope(url: serverURL),
              let window = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .filter({ $0.activationState == .foregroundActive })
                .compactMap(\.keyWindow).first else { return }

        let credential = ASPasswordCredential(user: username, password: password)
        // iOS checks the webcredentials association. If it declines the request, keep the
        // native AutoFill fields intact through dismissal and let the sign-in complete.
        try? await ASCredentialDataManager().save(password: credential, for: scope, anchor: window)
    }
}
