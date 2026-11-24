//
//  ExitCostEstimateTests.swift
//  ArkéTests
//
//  Pins the decisions behind the forced-move cost card
//  (Features/Exit_Cost_Estimate.md): which bark leg is compared against
//  which balance, that the deprecated `fundable` flag is ignored, that a
//  failed estimate never blocks the start, and the one fee-rate rule.
//

import Testing
import Foundation
import Bark
import ArkeUI

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Exit Cost Estimate")
struct ExitCostEstimateTests {

    private func barkEstimate(
        broadcast: UInt64,
        claim: UInt64 = 1_000,
        txs: UInt64 = 3,
        fundable: Bool = false
    ) -> EmergencyExitFeeEstimate {
        EmergencyExitFeeEstimate(
            exitBroadcastFeeSats: broadcast,
            claimFeeSats: claim,
            totalFeeSats: broadcast + claim,
            feeRateSatPerVb: 8,
            txsToBroadcast: txs,
            fundable: fundable
        )
    }

    // MARK: - Which leg, which balance

    @Test("Affordability compares the broadcast leg alone, not the total")
    func comparesBroadcastLegOnly() {
        // 12 000 confirmed covers the 10 000 broadcast leg but not the
        // 15 000 total; the claim fee is paid out of the moved amount.
        let estimate = ExitCostEstimate(
            bark: barkEstimate(broadcast: 10_000, claim: 5_000),
            confirmedOnchainBalanceSats: 12_000
        )
        #expect(estimate.canAfford)
        #expect(estimate.totalFeeSats == 15_000)
        #expect(estimate.shortfall == 0)
    }

    @Test("The compare is inclusive at the boundary")
    func boundaryIsInclusive() {
        let estimate = ExitCostEstimate(
            bark: barkEstimate(broadcast: 10_000),
            confirmedOnchainBalanceSats: 10_000
        )
        #expect(estimate.canAfford)
        #expect(estimate.shortfall == 0)
    }

    @Test("One sat short is unaffordable and the shortfall says by how much")
    func oneSatShort() {
        let estimate = ExitCostEstimate(
            bark: barkEstimate(broadcast: 10_000),
            confirmedOnchainBalanceSats: 9_999
        )
        #expect(!estimate.canAfford)
        #expect(estimate.shortfall == 1)
    }

    @Test("The deprecated fundable flag is ignored in both directions")
    func fundableIsIgnored() {
        let affordableDespiteFlag = ExitCostEstimate(
            bark: barkEstimate(broadcast: 10_000, fundable: false),
            confirmedOnchainBalanceSats: 20_000
        )
        #expect(affordableDespiteFlag.canAfford)

        let shortDespiteFlag = ExitCostEstimate(
            bark: barkEstimate(broadcast: 10_000, fundable: true),
            confirmedOnchainBalanceSats: 5_000
        )
        #expect(!shortDespiteFlag.canAfford)
    }

    @Test("Mapping carries the legs, the rate and the transaction count")
    func mappingCarriesFields() {
        let estimate = ExitCostEstimate(
            bark: barkEstimate(broadcast: 10_000, claim: 700, txs: 5),
            confirmedOnchainBalanceSats: 1
        )
        #expect(estimate.broadcastFeeSats == 10_000)
        #expect(estimate.claimFeeSats == 700)
        #expect(estimate.feeRateSatPerVb == 8)
        #expect(estimate.transactionsToBroadcast == 5)
        #expect(estimate.confirmedOnchainBalanceSats == 1)
    }

    // MARK: - Error rule

    @Test("A failed estimate never blocks the start; an unaffordable one does")
    func unavailableNeverBlocks() {
        #expect(ExitCostEstimateOutcome.unavailable.blocksStart == false)
        #expect(ExitCostEstimateOutcome.unavailable.estimate == nil)

        let short = ExitCostEstimate(
            bark: barkEstimate(broadcast: 10_000),
            confirmedOnchainBalanceSats: 0
        )
        #expect(ExitCostEstimateOutcome.estimated(short).blocksStart == true)

        let covered = ExitCostEstimate(
            bark: barkEstimate(broadcast: 10_000),
            confirmedOnchainBalanceSats: 10_000
        )
        #expect(ExitCostEstimateOutcome.estimated(covered).blocksStart == false)
    }

    // MARK: - Fee-rate rule

    @Test("Mainnet passes nil and never evaluates the app-side rate")
    func mainnetIsNil() async {
        var fetched = false
        let rate = await ExitProgressionLogic.exitFeeRateOverride(isMainnet: true) {
            fetched = true
            return 42
        }
        #expect(rate == nil)
        #expect(!fetched)
    }

    @Test("Off mainnet the app-side fast rate is passed")
    func offMainnetPassesFastRate() async {
        let rate = await ExitProgressionLogic.exitFeeRateOverride(isMainnet: false) { 42 }
        #expect(rate == 42)
    }
}
