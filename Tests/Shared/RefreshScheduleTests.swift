//
//  RefreshScheduleTests.swift
//  ArkéTests
//
//  What the app still derives from bark's round states for the balance
//  card, and the height the refresh reminder is armed at. The height rule
//  and dust folding tests went with the policy on 2026-12-12
//  (Docs/Features/Refresh_Pass_Retirement.md §2.1; the old suite is in git
//  at 24c5875).
//

import Testing
import Foundation
import Bark

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Refresh Schedule Tests")
struct RefreshScheduleTests {

    private static let tip = 300_000

    private static func round(_ id: UInt32, state: RoundFlowKind, scheduledHeight: Int? = nil) -> RoundState {
        RoundState(
            id: id,
            ongoing: state == .ongoing,
            state: state,
            scheduledHeight: scheduledHeight.map { UInt32($0) }
        )
    }

    // MARK: - Card inputs

    @Test("Earliest future scheduled refresh is measured in blocks from the tip; past scheduled refreshes do not count")
    func earliestScheduledRefresh() {
        let rounds = [
            Self.round(1, state: .delegatedPending, scheduledHeight: Self.tip + 500),
            Self.round(2, state: .delegatedPending, scheduledHeight: Self.tip + 200),
            Self.round(3, state: .delegatedPending, scheduledHeight: Self.tip - 10),
        ]
        #expect(RefreshSchedule.blocksUntilEarliestScheduledRefresh(rounds, currentHeight: Self.tip) == 200)
    }

    @Test("Only future scheduled refreshes are 'scheduled'; everything else pending is 'refreshing'")
    func inFlightVersusScheduled() {
        let onlyFuture = [Self.round(1, state: .delegatedPending, scheduledHeight: Self.tip + 500)]
        #expect(RefreshSchedule.hasRefreshInFlight(onlyFuture, currentHeight: Self.tip) == false)

        let dueSchedule = [Self.round(1, state: .delegatedPending, scheduledHeight: Self.tip)]
        #expect(RefreshSchedule.hasRefreshInFlight(dueSchedule, currentHeight: Self.tip))

        let nextRound = [Self.round(1, state: .delegatedPending, scheduledHeight: nil)]
        #expect(RefreshSchedule.hasRefreshInFlight(nextRound, currentHeight: Self.tip))

        let interactive = [Self.round(1, state: .ongoing)]
        #expect(RefreshSchedule.hasRefreshInFlight(interactive, currentHeight: Self.tip))

        // Terminal rows linger until the next progression tick removes them.
        let terminal = [Self.round(1, state: .failed), Self.round(2, state: .canceled)]
        #expect(RefreshSchedule.hasRefreshInFlight(terminal, currentHeight: Self.tip) == false)
    }

    // MARK: - Reminder height

    @Test("The reminder anchors on bark's must-refresh height; a threshold beyond the coin's life reads as due now, never as later")
    func reminderHeightAnchorsOnTheMustWindow() {
        // Mainnet: a 4032-block coin, threshold 216.
        #expect(RefreshSchedule.reminderHeight(expiryHeight: 4_032, thresholdBlocks: 216) == 3_816)
        // A threshold at or beyond the coin's whole life anchors at the
        // chain's start (due now), not behind zero and never after the coin.
        #expect(RefreshSchedule.reminderHeight(expiryHeight: 100, thresholdBlocks: 100) == 0)
        #expect(RefreshSchedule.reminderHeight(expiryHeight: 100, thresholdBlocks: 500) == 0)
    }
}
