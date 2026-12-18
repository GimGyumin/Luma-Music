// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftSonic
import SwiftUI

/// Explains a failed connection test: a symbol, the headline, what to check, and a
/// copyable diagnostic code. The surrounding form decides the outer padding.
struct ConnectionErrorView: View {
    let error: ConnectionTestError

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: symbolName)
                .font(.title2)
                .foregroundStyle(LumaColors.accent)
                .accessibilityHidden(true)
                .padding(.bottom, LumaSpacing.s)

            Text(verbatim: presentation.title)
                .font(.headline)
                .foregroundStyle(LumaColors.SemanticLabel.primary)
                .padding(.bottom, LumaSpacing.xs)

            Text(verbatim: presentation.description)
                .font(.subheadline)
                .foregroundStyle(LumaColors.SemanticLabel.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, LumaSpacing.m)

            CopyableCodeLabel(code: presentation.technicalCode)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var presentation: ConnectionErrorPresentation {
        error.presentation
    }

    private var symbolName: String {
        error == .unauthorized ? "lock.fill" : "exclamationmark.triangle.fill"
    }
}

#Preview("DNS failure") {
    Form {
        Section {
            ConnectionErrorView(error: .dnsFailure)
        }
    }
}

#Preview("Unauthorized") {
    Form {
        Section {
            ConnectionErrorView(error: .unauthorized)
        }
    }
}

#Preview("Subsonic error") {
    Form {
        Section {
            ConnectionErrorView(error: .subsonicError(code: .notFound, message: "Not found"))
        }
    }
}

#Preview("Unknown error") {
    Form {
        Section {
            ConnectionErrorView(error: .unknown(domain: "NSURLErrorDomain", code: -1200))
        }
    }
    .preferredColorScheme(.dark)
}
