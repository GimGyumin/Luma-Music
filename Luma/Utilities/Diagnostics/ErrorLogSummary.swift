// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

nonisolated extension Error {
    /// What a public log line may say about an error.
    ///
    /// Printing a `URLError` directly includes the failing URL, and a Subsonic URL carries the user
    /// name, token and salt. Foundation errors are cut down to domain and code (their descriptions
    /// can also name the host), and any URL left in another error's text is removed.
    var logSummary: String { ErrorLogSummary.summarize(String(describing: self)) }
}

nonisolated enum ErrorLogSummary {
    static func summarize(_ text: String) -> String {
        var output = text
        if let foundationError = output.range(of: #"Error Domain=\S+ Code=-?\d+"#, options: .regularExpression) {
            output = String(output[..<foundationError.upperBound])
        }
        return output.replacingOccurrences(of: #"[A-Za-z][A-Za-z0-9+.-]*://[^\s"'<>)]+"#, with: "<url>",
                                           options: .regularExpression)
    }
}
