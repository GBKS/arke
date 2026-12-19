//
//  FeeRateServiceTests.swift
//  ArkéTests
//
//  Unit tests for FeeRateService's Esplora /fee-estimates parsing
//  Created by Christoph on 7/8/26.
//

import Testing
import Foundation
import ArkeUI

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Fee Rate Service Tests")
struct FeeRateServiceTests {

    // MARK: - Cache validity

    // The service outlives a network-config switch, so a fresh timestamp
    // alone is not a cache hit: the rates must also come from the Esplora
    // the config answers now (adversarial pass 2026-10-19, F4).

    @Test("A recent fetch from the same Esplora is a cache hit")
    func sameEsploraRecentHit() {
        let now = Date()
        #expect(FeeRateService.cacheIsFresh(lastUpdated: now.addingTimeInterval(-60), maxAge: 300,
                                            cachedBaseURL: "https://a", currentBaseURL: "https://a", now: now))
    }

    @Test("A recent fetch from another Esplora is a miss")
    func esploraSwitchMisses() {
        let now = Date()
        #expect(!FeeRateService.cacheIsFresh(lastUpdated: now.addingTimeInterval(-60), maxAge: 300,
                                             cachedBaseURL: "https://signet", currentBaseURL: "https://mainnet", now: now))
    }

    @Test("Nothing fetched yet, or a stale fetch, is a miss")
    func staleOrEmptyMisses() {
        let now = Date()
        #expect(!FeeRateService.cacheIsFresh(lastUpdated: nil, maxAge: 300, cachedBaseURL: nil, currentBaseURL: "https://a", now: now))
        #expect(!FeeRateService.cacheIsFresh(lastUpdated: now.addingTimeInterval(-301), maxAge: 300,
                                             cachedBaseURL: "https://a", currentBaseURL: "https://a", now: now))
    }

    // MARK: - Tier Mapping

    @Test("Exact targets 1/3/6 map to fast/medium/slow")
    func testExactTargets() {
        let estimates = ["1": 42.0, "3": 20.0, "6": 8.0, "144": 1.5]
        let rates = FeeRateService.parse(esploraEstimates: estimates)

        #expect(rates?.fast == 42)
        #expect(rates?.medium == 20)
        #expect(rates?.slow == 8)
    }

    @Test("Missing target falls back to largest smaller target")
    func testMissingTargetUsesSmallerTarget() {
        // No "3" and no "6": medium should use target 2, slow should use target 4
        let estimates = ["1": 50.0, "2": 30.0, "4": 10.0]
        let rates = FeeRateService.parse(esploraEstimates: estimates)

        #expect(rates?.fast == 50)
        #expect(rates?.medium == 30)
        #expect(rates?.slow == 10)
    }

    @Test("Targets all above desired fall back to smallest available")
    func testAllTargetsAboveDesired() {
        // Only far-out targets available: everything uses the smallest (10)
        let estimates = ["10": 5.0, "144": 1.2]
        let rates = FeeRateService.parse(esploraEstimates: estimates)

        #expect(rates?.fast == 5)
        #expect(rates?.medium == 5)
        #expect(rates?.slow == 5)
    }

    @Test("Non-monotonic estimator data clamps to fast >= medium >= slow")
    func testNonMonotonicDataClamped() {
        // Observed on signet: targets 1-3 sane, targets 4+ garbage (27k sat/vB)
        let estimates = ["1": 1.828, "2": 1.828, "3": 1.828, "4": 27145.273, "6": 27145.273, "144": 1.828]
        let rates = FeeRateService.parse(esploraEstimates: estimates)

        #expect(rates?.fast == 2)
        #expect(rates?.medium == 2)
        #expect(rates?.slow == 2)
    }

    // MARK: - Rounding & Clamping

    @Test("Fractional rates round up")
    func testFractionalRatesRoundUp() {
        let estimates = ["1": 12.1, "3": 5.9, "6": 2.5]
        let rates = FeeRateService.parse(esploraEstimates: estimates)

        #expect(rates?.fast == 13)
        #expect(rates?.medium == 6)
        #expect(rates?.slow == 3)
    }

    @Test("Sub-1 rates clamp to 1 sat/vB")
    func testSub1RatesClampTo1() {
        // Typical signet response: everything at ~1 sat/vB or below
        let estimates = ["1": 1.0, "3": 0.9, "6": 0.5]
        let rates = FeeRateService.parse(esploraEstimates: estimates)

        #expect(rates?.fast == 1)
        #expect(rates?.medium == 1)
        #expect(rates?.slow == 1)
    }

    // MARK: - Sanity Cap

    @Test("Cap clamps all tiers when every target is garbage")
    func testCapClampsAllTiers() {
        // Observed on signet under fee spam: even target 1 reports six digits
        let estimates = ["1": 314697.0, "3": 314697.0, "6": 250000.0]
        let rates = FeeRateService.parse(esploraEstimates: estimates, maxRate: 50)

        #expect(rates?.fast == 50)
        #expect(rates?.medium == 50)
        #expect(rates?.slow == 50)
    }

    @Test("Cap leaves sane rates untouched")
    func testCapLeavesSaneRatesUntouched() {
        let estimates = ["1": 42.0, "3": 20.0, "6": 8.0]
        let rates = FeeRateService.parse(esploraEstimates: estimates, maxRate: 50)

        #expect(rates?.fast == 42)
        #expect(rates?.medium == 20)
        #expect(rates?.slow == 8)
    }

    @Test("Cap applies per tier when only some targets are garbage")
    func testCapAppliesPerTier() {
        let estimates = ["1": 120000.0, "3": 30.0, "6": 8.0]
        let rates = FeeRateService.parse(esploraEstimates: estimates, maxRate: 50)

        #expect(rates?.fast == 50)
        #expect(rates?.medium == 30)
        #expect(rates?.slow == 8)
    }

    // MARK: - Mainnet Ceiling

    @Test("Mainnet ceiling passes a real fee spike through")
    func testMainnetCeilingPassesRealSpikesThrough() {
        // Well above anything seen on mainnet, well below the ceiling:
        // the ceiling must never hide a genuine spike
        let estimates = ["1": 800.0, "3": 500.0, "6": 300.0]
        let rates = FeeRateService.parse(esploraEstimates: estimates, maxRate: FeeRateService.mainnetMaxRateSatPerVb)

        #expect(rates?.fast == 800)
        #expect(rates?.medium == 500)
        #expect(rates?.slow == 300)
    }

    @Test("Mainnet ceiling clamps a poisoned estimator")
    func testMainnetCeilingClampsPoisonedEstimator() {
        // The 2026-10-08 harness payload that reached the ranker uncapped
        let estimates = ["1": 250_000.0, "3": 250_000.0, "6": 250_000.0]
        let rates = FeeRateService.parse(esploraEstimates: estimates, maxRate: FeeRateService.mainnetMaxRateSatPerVb)

        #expect(rates?.fast == FeeRateService.mainnetMaxRateSatPerVb)
        #expect(rates?.medium == FeeRateService.mainnetMaxRateSatPerVb)
        #expect(rates?.slow == FeeRateService.mainnetMaxRateSatPerVb)
    }

    @Test("There is no uncapped mode: the default cap is the mainnet ceiling")
    func testDefaultCapIsMainnetCeiling() {
        // A caller that forgets the cap must not get the pre-fix behaviour
        // (anything up to UInt64.max passed through)
        let rates = FeeRateService.parse(esploraEstimates: ["1": 6.7e16])

        #expect(rates?.fast == FeeRateService.mainnetMaxRateSatPerVb)
    }

    @Test("Ceiling keeps the destination ranker's fee arithmetic in range")
    @MainActor
    func testCeilingKeepsRankerArithmeticInRange() {
        // The one `Int(feeRate * vBytes)` in the app trapped above ~6.6e16
        // sat/vB; at the ceiling the product stays far below Int.max for
        // every destination format the rough estimate prices (one shared
        // size since 2026-10-27, so the two formats agree)
        let ceiling = FeeRateService.mainnetMaxRateSatPerVb
        let bitcoin = PaymentDestination(format: .bitcoin, network: nil, address: "bc1qexample")
        let silent = PaymentDestination(format: .silentPayments, network: nil, address: "sp1qexample")
        let atCeiling = Int(ceiling * PaymentDestinationSelector.roughOnchainSendVBytes)

        #expect(PaymentDestinationSelector.estimateOnchainFee(for: bitcoin, amount: nil, feeRate: ceiling) == atCeiling)
        #expect(PaymentDestinationSelector.estimateOnchainFee(for: silent, amount: nil, feeRate: ceiling) == atCeiling)
        #expect(atCeiling > 0 && atCeiling < Int.max / 1_000_000)
    }

    // MARK: - Invalid Input

    @Test("Empty map returns nil")
    func testEmptyMapReturnsNil() {
        #expect(FeeRateService.parse(esploraEstimates: [:]) == nil)
    }

    @Test("Garbage keys and values are ignored")
    func testGarbageEntriesIgnored() {
        let estimates = ["abc": 10.0, "-1": 20.0, "0": 30.0, "3": -5.0, "6": Double.nan]
        #expect(FeeRateService.parse(esploraEstimates: estimates) == nil)
    }

    @Test("Valid entries survive alongside garbage entries")
    func testValidEntriesSurviveGarbage() {
        let estimates = ["abc": 10.0, "1": 25.0, "6": -1.0]
        let rates = FeeRateService.parse(esploraEstimates: estimates)

        #expect(rates?.fast == 25)
        #expect(rates?.medium == 25)
        #expect(rates?.slow == 25)
    }

    @Test("A rate too large to represent is ignored, capped or not")
    func testUnrepresentableRateIgnored() {
        // Used to trap converting to UInt64, before the cap was applied
        #expect(FeeRateService.parse(esploraEstimates: ["1": 1e30]) == nil)
        #expect(FeeRateService.parse(esploraEstimates: ["1": 1e30], maxRate: 50) == nil)
        #expect(FeeRateService.parse(esploraEstimates: ["1": .infinity]) == nil)

        let rates = FeeRateService.parse(esploraEstimates: ["1": 1e30, "3": 12.0])

        #expect(rates?.fast == 12)
        #expect(rates?.medium == 12)
        #expect(rates?.slow == 12)
    }
}
