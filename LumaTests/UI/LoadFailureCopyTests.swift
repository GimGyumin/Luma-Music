// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Testing
@testable import Luma

@MainActor
struct LoadFailureCopyTests {
    private func copy(_ error: UserFacingError?, online: Bool = true, reachable: Bool = true) -> LoadFailureCopy {
        LoadFailureCopy.resolve(error: error, isOnline: online, isServerReachable: reachable,
                                title: "Unable to Load Artist", message: nil)
    }

    /// A connection failure reads as it does on Home, whichever page it happened on.
    @Test func connectionFailuresUseTheHomeWording() {
        #expect(copy(.serverUnreachable) == .serverUnreachable)
        #expect(copy(.unexpected, reachable: false) == .serverUnreachable)
        #expect(copy(.noNetwork) == .offline)
        #expect(copy(.serverUnreachable, online: false) == .offline)
    }

    @Test func otherFailuresKeepThePageTitle() {
        let result = copy(.authenticationFailed)
        #expect(result.title == "Unable to Load Artist")
        #expect(result.message == UserFacingError.authenticationFailed.displayMessage)
        #expect(copy(nil).title == "Unable to Load Artist")
    }
}
