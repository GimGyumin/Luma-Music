import CoreSpotlight
import Testing
@testable import Luma

@MainActor
@Suite("Spotlight item building")
struct SpotlightItemTests {
    @Test(arguments: SpotlightRecord.Kind.allCases)
    func itemIsScopedToItsAccountAndKeyedByKind(_ kind: SpotlightRecord.Kind) {
        guard #available(iOS 27.0, *) else { return }
        let record = SpotlightRecord(kind: kind, serverID: UUID(), localID: "1", title: "Title")
        let item = NativeSpotlightWriter(indexName: "Luma.Test").item(for: record, scope: "account-a")
        #expect(item.uniqueIdentifier == record.key)
        #expect(item.domainIdentifier == "account-a")
        #expect(item.attributeSet.title == "Title")
    }
}
