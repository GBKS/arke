//
//  BalanceRefreshCardState.swift
//  Arke
//
//  The one decision behind the balance card's refresh row: which state to
//  show and whether to offer a CTA. Pure so it can be unit-tested without a
//  WalletManager (Refresh_Deduplication.md §10, Scheduled_Refresh.md §3.5).
//

import Foundation

/// What the balance card's refresh row shows.
///
/// Precedence, highest first: a refresh in flight; unscheduled VTXOs the launch
/// pass has not reached yet; a submittable unscheduled set at or above the
/// floor (the only state with a CTA — after the launch pass this means a
/// scheduled refresh failed); VTXOs the server refused while nothing can be scheduled;
/// a live scheduled refresh with the server; an unscheduled set under the floor on its
/// own; nothing to do.
nonisolated enum BalanceRefreshCardState: Equatable {
    /// A refresh is in flight: an interactive round, a next-round
    /// delegation, or a scheduled refresh whose height has arrived.
    case refreshing
    /// Unscheduled VTXOs exist and the launch pass has not run yet; it will
    /// schedule them in a moment.
    case scheduling
    /// `amountSats` is unscheduled after a pass; the CTA is shown.
    case refreshNow(amountSats: Int)
    /// Every candidate was refused by the server within the back-off window
    /// (or is otherwise held back); nothing can be submitted from this device.
    /// Never "expired" or "lost": the app cannot tell a sweep from a divergence.
    case refused(amountSats: Int)
    /// The server holds a scheduled refresh that runs in `blocks` blocks.
    case scheduled(blocks: Int)
    /// Unscheduled VTXOs exist but their total is under bark's dust floor, so a
    /// refresh would be refused before anything is written.
    case tooSmall(amountSats: Int, minimumSats: Int)
    /// No VTXOs, or nothing that will ever need a refresh.
    case idle

    /// Whether the row offers the refresh action.
    var showsAction: Bool {
        if case .refreshNow = self { return true }
        return false
    }

    /// Resolve the state.
    ///
    /// - Parameters:
    ///   - hasActiveRefresh: a refresh is in flight (not a future scheduled refresh).
    ///   - checkHasRun: the service has completed at least one scheduling pass
    ///     this session; before that, unscheduled VTXOs are about to be scheduled.
    ///   - candidateAmountSats: total of unscheduled VTXOs the service would
    ///     submit (after the exit, in-flight and back-off exclusions).
    ///   - candidateCount: how many such VTXOs.
    ///   - heldBackAmountSats: total of VTXOs the back-off holds.
    ///   - heldBackCount: how many such VTXOs.
    ///   - blocksUntilScheduledRefresh: blocks until the earliest live scheduled refresh runs;
    ///     nil when there is none.
    ///   - minimumSats: the dust floor.
    static func resolve(
        hasActiveRefresh: Bool,
        checkHasRun: Bool,
        candidateAmountSats: Int,
        candidateCount: Int,
        heldBackAmountSats: Int,
        heldBackCount: Int,
        blocksUntilScheduledRefresh: Int?,
        minimumSats: Int
    ) -> BalanceRefreshCardState {
        if hasActiveRefresh {
            return .refreshing
        }
        if candidateCount > 0 && !checkHasRun {
            return .scheduling
        }
        if candidateCount > 0 && candidateAmountSats >= minimumSats {
            return .refreshNow(amountSats: candidateAmountSats)
        }
        // Nothing can be scheduled from here on. If the server holds
        // anything back, that is the thing to say (adversarial pass
        // 2026-10-11, finding 1: a 200-sat dust sibling otherwise turned
        // 19,995 refused sats into "Too small to refresh").
        if heldBackCount > 0 {
            return .refused(amountSats: heldBackAmountSats)
        }
        // A live scheduled refresh outranks unscheduled dust: the funds that matter are
        // taken care of.
        if let blocks = blocksUntilScheduledRefresh, blocks > 0 {
            return .scheduled(blocks: blocks)
        }
        if candidateCount > 0 {
            return .tooSmall(amountSats: candidateAmountSats, minimumSats: minimumSats)
        }
        return .idle
    }
}
