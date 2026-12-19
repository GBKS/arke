//
//  SendOverBudgetTests.swift
//  ArkéTests
//
//  The amount field flags an over-budget amount only against a balance that
//  was actually read. Before 2026-12-19 a zero balance was treated as
//  "unknown", so 5,000 sats typed into an empty wallet stayed grey
//  (code review 2026-10-21).
//

import Testing

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Send amount: over-budget signal")
struct SendOverBudgetTests {

    @Test("A known zero balance flags any positive amount")
    func knownZeroFlags() {
        #expect(SendAmountInput.exceedsBalance(sats: 5_000, maxSpendable: 0, balanceKnown: true))
    }

    @Test("An unknown balance flags nothing, whatever the amount")
    func unknownFlagsNothing() {
        #expect(!SendAmountInput.exceedsBalance(sats: 5_000, maxSpendable: 0, balanceKnown: false))
    }

    @Test("Within a known balance is not over budget; one sat above is")
    func boundary() {
        #expect(!SendAmountInput.exceedsBalance(sats: 10_000, maxSpendable: 10_000, balanceKnown: true))
        #expect(SendAmountInput.exceedsBalance(sats: 10_001, maxSpendable: 10_000, balanceKnown: true))
    }
}
