import Foundation
import XCTest
@testable import AudioStreaming

final class NetworkSessionDelegateTests: XCTestCase {
    func testResponseForRemovedStreamCompletesWithCancellation() throws {
        let url = try XCTUnwrap(URL(string: "https://example.test/audio"))
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let delegate = NetworkSessionDelegate()
        var dispositions: [URLSession.ResponseDisposition] = []

        delegate.urlSession(session, dataTask: task, didReceive: response) { dispositions.append($0) }

        XCTAssertEqual(dispositions, [.cancel])
    }
}
