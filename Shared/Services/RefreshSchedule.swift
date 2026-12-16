//
//  RefreshSchedule.swift
//  Arke
//
//  What the app still derives from bark's round states now that bark plans
//  and submits every scheduled refresh itself (bark 0.9.1,
//  Features/Refresh_Pass_Retirement.md): the balance card's "scheduled in N"
//  and "refreshing" readings, and the height the reminder is armed at. The
//  height rule, the due-set routing and the dust folding that lived here
//  until 2026-12-12 are bark's planner now (`bark/src/refresh/planner.rs`);
//  the deleted policy is in git at 24c5875.
//

import Foundation
import Bark

nonisolated enum RefreshSchedule {

    /// Blocks from `currentHeight` to the earliest live scheduled refresh,
    /// for the balance card. Only future `delegatedPending` participations
    /// count; one whose height has passed is the server's to run and shows
    /// as refreshing instead.
    static func blocksUntilEarliestScheduledRefresh(
        _ rounds: [RoundState],
        currentHeight: Int
    ) -> Int? {
        let future = rounds.compactMap { round -> Int? in
            guard round.state == .delegatedPending,
                  let height = round.scheduledHeight,
                  Int(height) > currentHeight else { return nil }
            return Int(height) - currentHeight
        }
        return future.min()
    }

    /// Whether any pending round is something other than a future scheduled
    /// refresh: an interactive round, a next-round delegation, or a
    /// scheduled refresh whose height has arrived. Those are "refreshing";
    /// future ones are "scheduled".
    static func hasRefreshInFlight(
        _ rounds: [RoundState],
        currentHeight: Int
    ) -> Bool {
        rounds.contains { round in
            switch round.state {
            case .failed, .canceled:
                // Terminal rows linger until the next progression tick
                // removes them; nothing is in flight.
                return false
            case .delegatedPending:
                guard let height = round.scheduledHeight else { return true }
                return Int(height) <= currentHeight
            case .pending, .ongoing, .awaitingConfirmations:
                return true
            }
        }
    }

    /// The height a due coin should have been refreshed by: bark's
    /// must-refresh threshold before expiry, the point where bark's own
    /// planner pulls it into the next round. The reminder adds its grace on
    /// top of `max(anchor − tip, 0)`, so a threshold at or beyond the coin's
    /// whole life (a short-lived signet coin) anchors at the chain's start,
    /// which reads as "due now" and reminds one grace from now, never
    /// later than a coin with life left.
    static func reminderHeight(expiryHeight: Int, thresholdBlocks: Int) -> Int {
        max(expiryHeight - thresholdBlocks, 0)
    }
}
