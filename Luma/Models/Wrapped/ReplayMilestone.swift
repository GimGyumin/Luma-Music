// Luma — Music client for Subsonic/OpenSubsonic servers
// Licensed under the Mozilla Public License 2.0.

import Foundation

/// A listening threshold reached during a year, with the day it was reached.
nonisolated struct ReplayMilestone: Sendable, Identifiable, Hashable {
    enum Kind: String, CaseIterable, Sendable {
        case minutes, plays, artists

        var thresholds: [Int] {
            switch self {
            case .minutes: [1_000, 5_000, 10_000, 25_000, 50_000, 100_000]
            case .plays: [100, 500, 1_000, 2_500, 5_000, 10_000, 25_000]
            case .artists: [25, 50, 100, 250, 500, 1_000]
            }
        }
    }

    let kind: Kind
    let threshold: Int
    let achieved: Date

    var id: String { "\(kind.rawValue)-\(threshold)" }

    /// One listen as milestone counting sees it, in time order.
    struct Listen: Sendable {
        let date: Date
        let seconds: TimeInterval
        let artistID: String?
    }

    /// Newest achievement first.
    static func reached(by listens: [Listen]) -> [ReplayMilestone] {
        var seconds = 0.0
        var plays = 0
        var artists = Set<String>()
        var pending = Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, $0.thresholds[...]) })
        var result: [ReplayMilestone] = []
        for listen in listens.sorted(by: { $0.date < $1.date }) {
            seconds += listen.seconds
            plays += 1
            if let artist = listen.artistID { artists.insert(artist) }
            for kind in Kind.allCases {
                let value = switch kind {
                case .minutes: Int(seconds / 60)
                case .plays: plays
                case .artists: artists.count
                }
                while let next = pending[kind]?.first, value >= next {
                    result.append(ReplayMilestone(kind: kind, threshold: next, achieved: listen.date))
                    pending[kind]?.removeFirst()
                }
            }
        }
        return result.sorted { $0.achieved != $1.achieved ? $0.achieved > $1.achieved : $0.id < $1.id }
    }
}
