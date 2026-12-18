// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright holders: see COPYRIGHT and NOTICE in the project root.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Luma

@Suite("Performance budget store")
struct PerformanceBudgetStoreTests {
    @Test func allPolicyCombinationsRoundTrip() {
        for thermal in ThermalPressure.allCases {
            for flags in 0..<64 {
                let budget = PerformanceBudget.make(thermalPressure: thermal,
                    isLowPowerMode: flags & 1 != 0, isAppActive: flags & 2 != 0,
                    reduceMotion: flags & 4 != 0, isMemoryPressured: flags & 8 != 0,
                    isLibraryPreparing: flags & 32 != 0,
                    liquidGlassOverride: flags & 16 != 0)
                #expect(PerformanceBudgetStore(budget).load() == budget)
            }
        }
    }

    @Test func concurrentReadersNeverObserveMixedPolicyInputs() async {
        let cool = PerformanceBudget.placeholder
        let hot = PerformanceBudget.make(thermalPressure: .critical, isLowPowerMode: true,
            isAppActive: false, reduceMotion: true, isMemoryPressured: true, liquidGlassOverride: true)
        let store = PerformanceBudgetStore(cool)
        await withTaskGroup(of: Bool.self) { group in
            for worker in 0..<8 {
                group.addTask {
                    for index in 0..<1000 {
                        store.store((worker + index).isMultiple(of: 2) ? cool : hot)
                        let snapshot = store.load()
                        if snapshot != cool && snapshot != hot { return false }
                    }
                    return true
                }
            }
            for await consistent in group { #expect(consistent) }
        }
    }
}
