//
//  TransactionAmountStrikethroughTests.swift
//  ArkeMobileTests
//
//  Created by Assistant on 12/19/26.
//

import Testing
import Foundation
import ArkeUI

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

/// `TransactionModel.isAmountStruckThrough` is the one rule behind the
/// struck-through, secondary-coloured amount in the list row, the swipe
/// card and the detail view. It used to live in each view separately.
struct TransactionAmountStrikethroughTests {

    private func tx(_ status: TransactionStatusEnum, type: TransactionTypeEnum = .sent, exited: [String] = []) -> TransactionModel {
        TransactionModel(
            txid: "tx-\(status)", movementId: nil, type: type, amount: 1000,
            date: Date(timeIntervalSince1970: 1_800_000_000),
            status: status, address: nil, exitedVtxoIds: exited
        )
    }

    @Test("Failed and cancelled movements are struck through; the money did not move")
    func terminalFailuresAreStruck() {
        #expect(tx(.failed).isAmountStruckThrough)
        #expect(tx(.cancelled).isAmountStruckThrough)
    }

    @Test("Confirmed and pending movements are not struck through, including a received one")
    func liveMovementsAreNotStruck() {
        #expect(!tx(.confirmed).isAmountStruckThrough)
        #expect(!tx(.pending).isAmountStruckThrough)
        #expect(!tx(.pending, type: .received).isAmountStruckThrough)
    }

    @Test("A cancelled forced move is struck through even though it carries exited VTXOs")
    func cancelledExitWinsOverExitProgress() {
        // The views check the struck-through rule before the exit-progress
        // colour, which would otherwise show a never-completing pending state.
        #expect(tx(.cancelled, exited: ["vtxo-1"]).isAmountStruckThrough)
        #expect(!tx(.pending, exited: ["vtxo-1"]).isAmountStruckThrough)
    }
}
