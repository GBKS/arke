//
//  TransactionVisibilityTests.swift
//  ArkéTests
//
//  Which refresh rows Activity hides (Docs/Features/Scheduled_Refresh.md §3.6).
//

import Testing
import ArkeUI

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Transaction Visibility Tests")
struct TransactionVisibilityTests {

    @Test("Failed and cancelled refreshes are hidden")
    func failedRefreshHidden() {
        #expect(TransactionVisibility.isHiddenFromActivity(category: .refresh, status: .failed, fees: nil))
        #expect(TransactionVisibility.isHiddenFromActivity(category: .refresh, status: .cancelled, fees: 0))
    }

    @Test("A completed refresh is hidden only when it cost nothing")
    func completedRefreshDependsOnFee() {
        #expect(TransactionVisibility.isHiddenFromActivity(category: .refresh, status: .confirmed, fees: 0))
        #expect(TransactionVisibility.isHiddenFromActivity(category: .refresh, status: .confirmed, fees: nil))
        #expect(!TransactionVisibility.isHiddenFromActivity(category: .refresh, status: .confirmed, fees: 12))
    }

    @Test("A pending refresh is hidden: one scheduled refresh per VTXO would sit in Activity for weeks; the card carries the state")
    func pendingRefreshHidden() {
        #expect(TransactionVisibility.isHiddenFromActivity(category: .refresh, status: .pending, fees: nil))
    }

    @Test("The only refresh row Activity shows is a completed one that cost a fee")
    func onlyPaidCompletedRefreshShown() {
        for status in [TransactionStatusEnum.pending, .failed, .cancelled] {
            #expect(TransactionVisibility.isHiddenFromActivity(category: .refresh, status: status, fees: 12))
        }
        #expect(!TransactionVisibility.isHiddenFromActivity(category: .refresh, status: .confirmed, fees: 12))
    }

    @Test("Nothing but refreshes is affected")
    func otherCategoriesUntouched() {
        #expect(!TransactionVisibility.isHiddenFromActivity(category: .lightningSend, status: .failed, fees: nil))
        #expect(!TransactionVisibility.isHiddenFromActivity(category: nil, status: .confirmed, fees: 0))
    }
}
