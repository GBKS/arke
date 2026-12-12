//
//  BalanceRefreshStatusViewModel.swift
//  Arke
//
//  Created by Assistant on 4/24/26.
//

import SwiftUI
import Observation
import ArkeUI
import Bark

/// Shared view model for the balance card's refresh row. Since the
/// scheduled-refresh change (Features/Scheduled_Refresh.md §3.5) the row
/// reports scheduled refreshes the server holds, not a countdown to a window the user
/// would have to be present for.
@Observable
@MainActor
class BalanceRefreshStatusViewModel {

    // MARK: - Dependencies

    private let walletManager: WalletManager

    // MARK: - State

    var vtxos: [VTXOModel] = []
    var latestBlockHeight: Int?
    var nextRoundStartTime: UInt64?
    var hasCompletedInitialLoad = false

    /// bark's pending round states: live scheduled refreshes (`delegatedPending` with a
    /// future height) and refreshes in flight.
    var pendingRounds: [RoundState] = []
    /// The last round-list read threw; the card then reads the pending
    /// movement signal conservatively and keeps Guard C's valve shut.
    var pendingRoundsReadFailed = false

    /// What the modal says instead of "not needed" when the card is in a
    /// state with nothing for the user to do: the server holds the schedule,
    /// a refresh is running, or the launch pass is still scheduling.
    var modalStatusNote: String? {
        switch cardState {
        case .scheduled(let blocks):
            return String(localized: "balance_refresh_modal_scheduled %@", defaultValue: "Your coins are scheduled for a refresh in \(formatBlocks(blocks)). The server runs it on its own, even while Arké is closed. Nothing to do.")
        case .refreshing:
            return String(localized: "balance_refresh_modal_refreshing", defaultValue: "A refresh is running right now. It completes on its own.")
        case .scheduling:
            return String(localized: "balance_refresh_modal_scheduling", defaultValue: "Arké is scheduling your coins for a refresh right now.")
        case .refreshNow, .refused, .tooSmall, .idle:
            return nil
        }
    }

    /// Unscheduled VTXOs the service would submit on a tap (updated during
    /// loadData): spendable VTXOs minus the exit, in-flight/scheduled and
    /// back-off exclusions the service itself applies.
    var vtxosNeedingRefresh: [VTXOModel] = []

    /// VTXOs the service holds back because the server rejected them as
    /// unusable within the last 24 h (Refresh_Deduplication.md §9, §10).
    /// The card shows them as its refused state rather than hiding them.
    var heldBackVtxos: [VTXOModel] = []

    /// One line for the modal when the plan pulls a real VTXO forward so
    /// small coins can refresh with it (Scheduled_Refresh.md §3.11); nil
    /// otherwise.
    var foldInNote: String?

    // MARK: - Initialization

    init(walletManager: WalletManager) {
        self.walletManager = walletManager
    }

    // MARK: - Computed Properties

    var activeVTXOs: [VTXOModel] {
        vtxos.filter { $0.state != .spent }
    }

    /// A refresh is in flight: a pending round that is not a future scheduled refresh,
    /// or a pending refresh movement with no round state behind it (the
    /// crash window between the two writes, or an unreadable round list) —
    /// the conservative reading.
    var hasActiveRefresh: Bool {
        if pendingRounds.isEmpty {
            return walletManager.hasActiveRefresh
        }
        guard let height = latestBlockHeight else {
            // Rounds exist but the height is unknown: cannot tell a future
            // scheduled refresh from a running round, so say refreshing rather than
            // nothing (simulator run 2026-11-29: the row went blank).
            return true
        }
        return RefreshSchedule.hasRefreshInFlight(pendingRounds, currentHeight: height)
    }

    /// Blocks until the earliest live scheduled refresh runs; nil when there is none.
    var blocksUntilScheduledRefresh: Int? {
        guard let height = latestBlockHeight else { return nil }
        return RefreshSchedule.blocksUntilEarliestScheduledRefresh(pendingRounds, currentHeight: height)
    }

    /// Whether the service has completed a scheduling pass this session.
    /// Before that, unscheduled VTXOs are about to be scheduled, not a CTA.
    var checkHasRun: Bool {
        walletManager.vtxoRefreshService?.lastCheckTime != nil
    }

    /// Smallest input total bark will build a refresh for.
    var minimumRefreshAmountSats: Int {
        walletManager.minimumRefreshAmountSats
    }

    /// The one decision behind the row (Refresh_Deduplication.md §10).
    var cardState: BalanceRefreshCardState {
        BalanceRefreshCardState.resolve(
            hasActiveRefresh: hasActiveRefresh,
            checkHasRun: checkHasRun,
            candidateAmountSats: totalAmountToRefresh,
            candidateCount: vtxosNeedingRefresh.count,
            heldBackAmountSats: totalHeldBackAmount,
            heldBackCount: heldBackVtxos.count,
            blocksUntilScheduledRefresh: blocksUntilScheduledRefresh,
            minimumSats: minimumRefreshAmountSats
        )
    }

    /// Whether the row offers the refresh action. Only the `refreshNow`
    /// state does: below the floor or with every candidate refused, a tap
    /// could not schedule anything.
    var hasVtxosToRefresh: Bool {
        cardState.showsAction
    }

    /// Status line per card state. The refused copy is the modal's title,
    /// verbatim; it never says expired or lost (§10 design 5).
    var statusMessage: String {
        switch cardState {
        case .refreshing:
            return String(localized: "balance_refreshing", defaultValue: "Refreshing")
        case .scheduling:
            return String(localized: "balance_refresh_scheduling", defaultValue: "Scheduling refresh…")
        case .refreshNow:
            return L10n.balanceRefreshNow
        case .refused:
            return String(localized: "status_refresh_refused", defaultValue: "Can't refresh from this device")
        case .scheduled(let blocks):
            return String(localized: "balance_refresh_scheduled_in %@", defaultValue: "Refresh scheduled in \(formatBlocks(blocks))")
        case .tooSmall:
            return String(localized: "status_refresh_too_small", defaultValue: "Too small to refresh")
        case .idle:
            return ""
        }
    }

    /// One explanatory line under the status row for the states that need
    /// one; nil otherwise.
    var detailMessage: String? {
        switch cardState {
        case .refused:
            return String(localized: "balance_refresh_refused_card", defaultValue: "The server refused these coins, so they can't be refreshed from this device. Recovering the wallet from your recovery phrase may restore them — contact support first.")
        case .tooSmall(_, let minimumSats):
            return String(localized: "balance_refresh_too_small_detail %@", defaultValue: "A refresh needs at least \(BitcoinFormatter.shared.formatAmount(minimumSats)) in total.")
        case .scheduled:
            return String(localized: "balance_refresh_scheduled_detail", defaultValue: "The server runs it on its own, even while Arké is closed.")
        case .refreshing, .scheduling, .refreshNow, .idle:
            return nil
        }
    }

    /// Returns the total amount (in satoshis) of VTXOs that should be refreshed
    var totalAmountToRefresh: Int {
        return vtxosNeedingRefresh.reduce(0) { $0 + $1.amountSat }
    }

    /// Total amount (in satoshis) of VTXOs the back-off holds.
    var totalHeldBackAmount: Int {
        heldBackVtxos.reduce(0) { $0 + $1.amountSat }
    }

    // MARK: - Data Loading

    func loadData() async {
        // Before launch has opened the wallet every read below throws
        // walletNotInitialized. Stay in the loading state instead of
        // completing with empty data; the containers reload when
        // isInitialized flips (launch contract rule 7b).
        guard walletManager.isInitialized else { return }

        do {
            vtxos = try await walletManager.getVTXOs()
            latestBlockHeight = await walletManager.getEstimatedBlockHeight()
            nextRoundStartTime = try? await walletManager.nextRoundStartTime()
            // An unreadable round list means "treat pending movements as in
            // flight and keep the valve shut", never a crash.
            let roundsRead = try? await walletManager.pendingRoundStates()
            pendingRoundsReadFailed = roundsRead == nil
            pendingRounds = roundsRead ?? []

            // The unscheduled set, with the same exclusions the service applies,
            // in the same order, so the card's list, amount and state match
            // what a tap would schedule (Refresh_Deduplication.md §10,
            // Scheduled_Refresh.md §3.5):
            // - Guard B: mid-exit VTXOs (fail-open like the service path);
            // - Guard C: VTXOs in a scheduled refresh or an in-flight refresh. The
            //   near-expiry valve is off while a live scheduled refresh exists, as it
            //   is in the service (§3.4);
            // - the 24 h server-rejection back-off, which yields the
            //   held-back set the refused state is built from.
            let beingRefreshed = await walletManager.vtxoIdsBeingRefreshed()
            let exitingIds = await walletManager.exitingVtxoIds()
            let threshold = (try? await walletManager.getConfig().vtxoRefreshThresholdBlocks)
                .map(Int.init) ?? RefreshExclusion.hardExpiryThresholdBlocks
            // Same valve rule as the service: shut while bark holds any
            // round state, or while the round list is unreadable (§3.4).
            let valveEnabled = pendingRoundsReadFailed ? false : pendingRounds.isEmpty
            let guarded = vtxos.filter { $0.state == .spendable }.filter {
                !RefreshExclusion.isExcluded(
                    id: $0.id,
                    expiryHeight: $0.expiryHeight,
                    exitingIds: exitingIds,
                    beingRefreshedIds: beingRefreshed,
                    currentBlockHeight: latestBlockHeight,
                    valveEnabled: valveEnabled,
                    thresholdBlocks: threshold
                )
            }
            let heldBackIds = walletManager.heldBackVtxoIds(
                among: guarded,
                currentBlockHeight: latestBlockHeight,
                thresholdBlocks: threshold
            )
            heldBackVtxos = guarded.filter { heldBackIds.contains($0.id) }
            let unscheduled = guarded.filter { !heldBackIds.contains($0.id) }

            // The same plan the service would submit (Scheduled_Refresh.md
            // §3.11): small coins fold into a real VTXO's refresh, so the
            // card offers that instead of "too small". Only coins the plan
            // cannot place count as too small.
            let dueIds = Set((try? await walletManager.getVTXOsNeedingRefresh())?.map(\.id) ?? [])
            let refreshFees = walletManager.arkInfo?.feeSchedule?.refresh
            let currentHeight = latestBlockHeight ?? 0
            // Scheduled real coins the pad may pull into the next round, the
            // same set the service builds: alone in their pending refresh
            // movement (resubmitting replaces the whole participation, F9),
            // not a candidate (F8), not locked, not exiting, not held back
            // (F14). Fail-closed on the locked read.
            let lockedIds: Set<String>? = await {
                guard let wallet = walletManager.wallet,
                      let locked = try? await wallet.pendingRoundInputVtxos() else { return nil }
                return Set(locked.map(\.id))
            }()
            let aloneInTheirRefresh = Set(walletManager.transactions
                .filter { $0.category == .refresh && $0.status == .pending && $0.inputVtxoIds.count == 1 }
                .flatMap { $0.inputVtxoIds })
            let unscheduledIds = Set(unscheduled.map(\.id))
            let hostCandidates: [VTXOModel] = lockedIds.map { locked in
                vtxos.filter {
                    $0.state == .spendable
                        && $0.amountSat >= minimumRefreshAmountSats
                        && aloneInTheirRefresh.contains($0.id)
                        && !unscheduledIds.contains($0.id)
                        && !locked.contains($0.id)
                        && !exitingIds.contains($0.id)
                }
            } ?? []
            let heldBackHostIds = walletManager.heldBackVtxoIds(
                among: hostCandidates,
                currentBlockHeight: latestBlockHeight,
                thresholdBlocks: threshold
            )
            let hosts = hostCandidates.filter { !heldBackHostIds.contains($0.id) }
            let toCandidate: (VTXOModel) -> RefreshSchedule.Candidate = {
                RefreshSchedule.Candidate(id: $0.id, amountSats: UInt64(max($0.amountSat, 0)), expiryHeight: $0.expiryHeight)
            }
            let plan = RefreshSchedule.plan(
                unscheduled.map(toCandidate),
                mustRefreshNow: dueIds,
                currentHeight: currentHeight,
                freeRefreshBlocks: refreshFees?.freeRefreshBlocks,
                expiryThresholdBlocks: threshold,
                floorSats: UInt64(minimumRefreshAmountSats),
                hosts: hosts.map(toCandidate),
                feeSatsNow: { candidate in
                    guard let refreshFees else { return .max }   // unknown fee: never pad
                    return UInt64(max(0, refreshFees.calculateFee(
                        amountSats: Int(candidate.amountSats),
                        blocksUntilExpiry: candidate.expiryHeight - currentHeight
                    )))
                }
            )
            // Hosts and candidates are disjoint by construction; keep the
            // first on a clash anyway rather than trapping (F8).
            let byId = Dictionary((unscheduled + hosts).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            if plan.isEmpty {
                vtxosNeedingRefresh = plan.unscheduled.compactMap { byId[$0.id] }
                foldInNote = nil
            } else {
                vtxosNeedingRefresh = plan.submittable.compactMap { byId[$0.id] }
                if let pad = plan.paddedWith {
                    let smallCount = plan.nextRound.count - 1
                    let amount = BitcoinFormatter.shared.formatAmount(Int(pad.amountSats))
                    foldInNote = plan.padWasAlreadyScheduled
                        ? String(
                            localized: "balance_refresh_fold_in_rescheduled %@ %lld",
                            defaultValue: "Includes a \(amount) coin that was scheduled for later. It pays a small fee now so that ^[\(smallCount) small coin](inflect: true) can be refreshed with it."
                        )
                        : String(
                            localized: "balance_refresh_fold_in %@ %lld",
                            defaultValue: "Includes a \(amount) coin, which pays a small fee now, so that ^[\(smallCount) small coin](inflect: true) can be refreshed with it."
                        )
                } else {
                    foldInNote = nil
                }
            }
        } catch {
            print("BalanceRefreshStatusViewModel: \(error)")
        }
        hasCompletedInitialLoad = true
    }

    // MARK: - Helper Methods

    /// Format blocks into human-readable time, assuming 10-minute blocks
    /// on all networks.
    func formatBlocks(_ blocks: Int) -> String {
        BlockTimeFormatter.duration(forBlocks: blocks)
    }
}
