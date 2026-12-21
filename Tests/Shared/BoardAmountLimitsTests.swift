//
//  BoardAmountLimitsTests.swift
//  ArkéTests
//
//  The boarding form's client-side check against the server's limits
//  (`BoardAmountLimits`, built 2026-12-21).
//

import Testing
import Foundation
import ArkeUI

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Board amount limits")
struct BoardAmountLimitsTests {

    private func info(min: Int = 10_000, maxBoard: Int? = nil, maxVtxo: Int? = nil) -> ArkInfoModel {
        ArkInfoModel(
            network: "signet", serverPubkey: "02ab", roundInterval: "30s", nbRoundNonces: 1,
            vtxoExitDelta: 12, vtxoExpiryDelta: 144, htlcSendExpiryDelta: 72, htlcExpiryDelta: 144,
            maxVtxoAmount: maxVtxo, requiredBoardConfirmations: 1, maxUserInvoiceCltvDelta: 288,
            minBoardAmount: min, maxBoardAmount: maxBoard, maxVtxoExitDepth: 10,
            lnReceiveAntiDosRequired: false, feeSchedule: nil
        )
    }

    @Test("Only the minimum when the server sets no cap")
    func noCap() {
        let limits = BoardAmountLimits(arkInfo: info())
        #expect(limits.maximumSats == nil)
        #expect(!limits.boardsDisabled)
        #expect(limits.verdict(for: 9_999) == .belowMinimum(minimumSats: 10_000))
        #expect(limits.verdict(for: 10_000) == .ok)
        #expect(limits.verdict(for: 5_000_000_000) == .ok)
    }

    @Test("The tighter of the board cap and the VTXO cap applies")
    func tighterCap() {
        let boardTighter = BoardAmountLimits(arkInfo: info(maxBoard: 1_000_000, maxVtxo: 100_000_000))
        #expect(boardTighter.maximumSats == 1_000_000)
        #expect(boardTighter.verdict(for: 1_000_001) == .aboveMaximum(maximumSats: 1_000_000))
        #expect(boardTighter.verdict(for: 1_000_000) == .ok)

        let vtxoTighter = BoardAmountLimits(arkInfo: info(maxBoard: nil, maxVtxo: 100_000_000))
        #expect(vtxoTighter.maximumSats == 100_000_000)
    }

    @Test("A zero board cap means boards are disabled, whatever the amount")
    func disabled() {
        let limits = BoardAmountLimits(arkInfo: info(maxBoard: 0, maxVtxo: 100_000_000))
        #expect(limits.boardsDisabled)
        // Zero is not a cap, so the VTXO cap is the one that remains
        #expect(limits.maximumSats == 100_000_000)
        #expect(limits.verdict(for: 50_000) == .boardsDisabled)
    }

    @Test("Exports and caches without the new key still decode")
    func decodesWithoutMaxBoard() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(info(maxBoard: 5))) as! [String: Any]
        json.removeValue(forKey: "max_board_amount")
        let data = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(ArkInfoModel.self, from: data)
        #expect(decoded.maxBoardAmount == nil)
        #expect(decoded.minBoardAmount == 10_000)
    }
}
