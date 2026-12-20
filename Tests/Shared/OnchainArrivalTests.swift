//
//  OnchainArrivalTests.swift
//  Arke
//
//  The received-payment chime for onchain deposits has no event stream to
//  listen to: `OnchainTransactionService` compares each refreshed list with
//  the previous one and reports incoming txids it has not seen (Tier 3
//  "Onchain receives do not play the received-payment sound", 2026-11-07).
//

import Foundation
import Testing

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Onchain Arrival Detection Tests")
struct OnchainArrivalTests {

    private func tx(_ txid: String, received: UInt64, sent: UInt64 = 0, selfTransfer: Bool = false) -> OnchainTransactionModel {
        OnchainTransactionModel(txid: txid, received: received, sent: sent, fee: nil, confirmationTime: nil, isSelfTransfer: selfTransfer)
    }

    @Test("Only incoming txids absent from the previous list count as arrivals")
    func arrivalsAreNewIncomingOnly() {
        let list = [
            tx("old-in", received: 1_000),
            tx("new-in", received: 2_000),
            tx("new-out", received: 0, sent: 3_000),
            tx("new-change", received: 500, sent: 3_000),  // net negative: a send's change
            tx("new-self", received: 900, selfTransfer: true)  // the wallet paying itself
        ]
        let arrivals = OnchainTransactionService.newIncomingTxids(in: list, known: ["old-in"])
        #expect(arrivals == ["new-in"])
    }

    @Test("A confirmation of a known txid is not a second arrival")
    func confirmationIsNotAnArrival() {
        let list = [tx("dep", received: 1_000)]
        #expect(OnchainTransactionService.newIncomingTxids(in: list, known: ["dep"]).isEmpty)
    }

    @Test("The received chime plays once per onchain txid")
    @MainActor
    func chimeOncePerTxid() {
        let txid = "chime-\(UUID().uuidString)"
        #expect(PaymentFeedback.shared.paymentReceived(onchainTxid: txid))
        #expect(!PaymentFeedback.shared.paymentReceived(onchainTxid: txid))
        // Movement ids and txids are separate keys
        #expect(PaymentFeedback.shared.paymentReceived(movementId: UInt32.max))
        #expect(!PaymentFeedback.shared.paymentReceived(movementId: UInt32.max))
    }
}
