//
//  ExitView_iOS.swift
//  Arké
//
//  Created by Christoph on 1/7/26.
//

// MARK: - Outstanding Issues & TODOs

// NOTE: Exit Cost Estimation (replaced 2026-11-23, Features/Exit_Cost_Estimate.md)
// The cost card is bark's own estimate (estimateEmergencyExitFee via
// WalletManager.estimateExitCost): it resolves each VTXO's real exit chain,
// skips confirmed transactions and packages already in the mempool at the
// target rate (below it they are priced as RBF replacements), applies
// bark's fee margin to the broadcast leg and signs a claim draft for its weight. The
// app no longer prices the move itself. A thrown estimate is shown as
// "cost could not be estimated" and never blocks the start.

// NOTE: Fee Rates for progressExits()/drainExits()/estimateEmergencyExitFee()
// On mainnet, nil is passed and Bark resolves it internally from its chain
// source (the same Esplora backend this app configures, cached 30s):
// - progressExits: uses the FAST tier (1-block target) for CPFP fee bumping
// - drainExits: uses the REGULAR tier (3-block target) for the claim tx
// Do NOT replace nil with a hardcoded rate on mainnet — Bark's RBF guard rejects
// rates below the RBF minimum. Off mainnet the app-side fast rate is passed
// instead, because signet fee spam poisons the estimator with six-digit
// sat/vB values that make CPFP funding fail. The one rule for all three
// calls is ExitProgressionLogic.exitFeeRateOverride, so the estimate shown
// here and the rates the exit is paid at agree.

// TODO: Offline Claim Broadcast Fallback (LOW PRIORITY)
// Currently, drainExits() creates a signed PSBT and progressExits() broadcasts it
// via the Ark server. In the future, we may want a fallback option to manually
// broadcast the PSBT if the Ark server is unavailable.
// Location: ExitProgressionService.autoClaimExits() after wallet.drainExits()
// Enhancement: Add manual broadcast capability using Bitcoin Core/Esplora API

// NOTE: Exit Status State Machine
// The Bark SDK tracks exit status through its own state machine:
// Start → Processing → AwaitingDelta → Claimable → ClaimInProgress → Claimed
// We query this directly and no longer maintain app-level tracking.

import SwiftUI
import Bark
import ArkeUI
import UserNotifications

struct ExitView_iOS: View {
    var onNavigateToBalance: (() -> Void)? = nil
    var onNavigateToActivity: (() -> Void)? = nil

    @Environment(WalletManager.self) var manager

    @State private var isProcessing = false
    @State private var errorMessage: String?
    @State private var showingStartConfirmation = false
    @State private var showingError = false
    @State private var inFlightExits: [ExitVtxo] = []
    /// A refresh is actually running (interactive round, next-round
    /// delegation or a scheduled refresh whose height has arrived). Read from bark's
    /// round states, not from the pending-movement signal, which every
    /// server-held scheduled refresh keeps raised for weeks (Scheduled_Refresh.md §3.4,
    /// review 2026-11-29 F1).
    @State private var refreshInFlight = false
    /// Time until the earliest scheduled refresh the server holds, for the advisory.
    @State private var scheduledRefreshIn: String?
    @State private var uncoveredVtxos: [VTXOModel] = []
    /// Ids bark reported as non-standard while estimating (sub-dust
    /// outputs inside the exit chain, which the amount cannot see). Reset
    /// on every load; added to the dust partition for display and start.
    @State private var excludedByEstimate: Set<String> = []
    @State private var hasLoadedExitData = false
    /// nil until the first estimate has been attempted; `.unavailable` when
    /// bark threw, which leaves Start enabled (DECIDED 2026-10-19).
    @State private var costEstimate: ExitCostEstimateOutcome?
    @State private var isEstimatingCost = false
    /// Bumped per `estimateExitCost` run; only the newest run writes, so a
    /// pull-to-refresh estimate cannot overwrite the one a Start tap is
    /// showing in the confirmation alert (review F3 2026-11-23).
    @State private var estimateGeneration = 0

    @AppStorage(UserDefaults.notificationsEnabledKey)
    private var notificationsEnabled: Bool = false

    private let forceMoveIntroSubtitles: [VideoSubtitle] = [
        VideoSubtitle(startTime: 0.001, endTime: 1.840, text: "Let's talk about the forced move."),
        VideoSubtitle(startTime: 1.840, endTime: 3.440, text: "This is your safety net."),
        VideoSubtitle(startTime: 3.440, endTime: 6.320, text: "Normally, moving bitcoin to savings is quick."),
        VideoSubtitle(startTime: 6.320, endTime: 8.800, text: "The server helps, fees are small."),
        VideoSubtitle(startTime: 8.740, endTime: 10.500, text: "Do that first if you can."),
        VideoSubtitle(startTime: 10.500, endTime: 12.260, text: "But you're not dependent on it."),
        VideoSubtitle(startTime: 12.260, endTime: 15.620, text: "If the server ever stops responding, you don't lose anything."),
        VideoSubtitle(startTime: 15.620, endTime: 18.420, text: "A forced move gets your bitcoin out on your own."),
        VideoSubtitle(startTime: 18.420, endTime: 20.020, text: "No one's permission needed."),
        VideoSubtitle(startTime: 20.060, endTime: 21.340, text: "It's not free."),
        VideoSubtitle(startTime: 21.340, endTime: 23.020, text: "Expect 10 hours or more."),
        VideoSubtitle(startTime: 23.020, endTime: 26.619, text: "Fees can run high, and it can't be undone once it starts."),
        VideoSubtitle(startTime: 26.619, endTime: 30.220, text: "And you'll need to check back about once an hour until it's done."),
        VideoSubtitle(startTime: 30.039, endTime: 34.040, text: "We'll remind you. Keep it for emergencies, but know it's here."),
        VideoSubtitle(startTime: 34.040, endTime: 36.600, text: "This is what makes the bitcoin truly yours.")
    ]
    
    // Computed properties

    /// Uncovered VTXOs a forced move can take: above the dust limit and not
    /// reported as non-standard by the estimate. This is the set the card
    /// prices and the set `startExit` passes, so they are one number.
    private var movableVtxos: [VTXOModel] {
        ExitEligibility.partition(uncoveredVtxos).movable
            .filter { !excludedByEstimate.contains($0.id) }
    }

    /// Uncovered VTXOs a forced move leaves behind (DECIDED 2026-11-23:
    /// shown, not silently skipped; a refresh is their way out).
    private var unmovableVtxos: [VTXOModel] {
        let partition = ExitEligibility.partition(uncoveredVtxos)
        return partition.unmovable + partition.movable.filter { excludedByEstimate.contains($0.id) }
    }

    /// Sum of the movable VTXOs: the amount a new forced move would move.
    private var movableBalance: UInt64 {
        UInt64(movableVtxos.reduce(0) { $0 + $1.amountSat })
    }

    private var unmovableSummary: ExitUnmovableVtxos? {
        guard !unmovableVtxos.isEmpty else { return nil }
        return ExitUnmovableVtxos(
            count: unmovableVtxos.count,
            totalSats: UInt64(unmovableVtxos.reduce(0) { $0 + $1.amountSat })
        )
    }

    /// Confirmed Savings only: bark funds the exit's CPFP children from
    /// confirmed coins, so unconfirmed funds would pass a check here and
    /// then stall the broadcast. `totalSat` was the earlier, wrong compare.
    private var confirmedOnchainBalance: UInt64 {
        UInt64(clamping: manager.onchainBalance?.confirmedSat ?? 0)
    }
    
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if !hasLoadedExitData {
                    ProgressView()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 120)
                } else if movableVtxos.isEmpty && !inFlightExits.isEmpty {
                    // Everything a forced move can take is already part of an
                    // in-flight one — nothing new to start (dust left behind
                    // does not count). Progress lives in the activity view.
                    ForcedMoveUnderwayView(onGoToActivity: onNavigateToActivity) {
                        GeometryReader { geometry in
                            LoopingVideoPlayer_iOS.aspectFill(
                                videoName: "force-move-progress-square",
                                videoExtension: "mp4"
                            )
                            .frame(width: geometry.size.width, height: 300)
                        }
                        .frame(height: 300)
                    }
                } else {
                    // Start flow, scoped to the VTXOs no exit covers yet.
                    // With no exits in flight that is simply everything
                    // spendable; NoExitView also renders the zero-balance
                    // empty state.
                    NoExitView(
                        spendableBalance: movableBalance,
                        isProcessing: isProcessing || isEstimatingCost,
                        onStartExit: {
                            Task {
                                // Only this run's own result may open the
                                // alert; a superseded run would confirm a
                                // set another estimate is still revising.
                                if await estimateExitCost() {
                                    showingStartConfirmation = true
                                }
                            }
                        },
                        costEstimate: costEstimate,
                        unmovable: unmovableSummary,
                        isConnectedToServer: manager.connectionStatus.isConnected,
                        hasOngoingRefresh: refreshInFlight,
                        scheduledRefreshIn: scheduledRefreshIn,
                        onGoToBalance: onNavigateToBalance
                    ) {
                        IntroVideoPlayer_iOS(
                            videoName: "force-move-intro",
                            subtitles: forceMoveIntroSubtitles,
                            autoPlay: false,
                            subtitleBottomPadding: 16
                        )
                        .frame(height: 300)
                    }
                }
            }
            .padding()
        }
        .task {
            await loadExitData()
            if !movableVtxos.isEmpty {
                await estimateExitCost()
            }
        }
        .refreshable {
            await loadExitData()
            if !movableVtxos.isEmpty {
                await estimateExitCost()
            }
        }
        .alert(String(localized: "action_start_forced_move", defaultValue: "Start a forced move"), isPresented: $showingStartConfirmation) {
            Button(L10n.buttonCancel, role: .cancel) { }
            if costEstimate?.blocksStart == true {
                Button(String(localized: "settings_board_funds", defaultValue: "Board Funds")) {
                    // TODO: Navigate to board flow
                }
            } else {
                Button(L10n.buttonStart) {
                    Task {
                        await startExit()
                    }
                }
            }
        } message: {
            switch costEstimate {
            case .estimated(let estimate) where !estimate.canAfford:
                // Only the broadcast leg is paid from Savings; the claim fee
                // comes out of the moved amount, so it is not in the compare.
                Text(String(
                    localized: "settings_forced_move_insufficient_savings",
                    defaultValue: "Not enough confirmed Savings to start.\n\nFee to start: \(BitcoinFormatter.shared.formatAmount(Int(estimate.broadcastFeeSats)))\nConfirmed Savings: \(BitcoinFormatter.shared.formatAmount(Int(estimate.confirmedOnchainBalanceSats)))\nMissing: \(BitcoinFormatter.shared.formatAmount(Int(estimate.shortfall)))\n\nAdd to your Savings balance before starting."
                ))
            case .estimated:
                Text(String(localized: "settings_forced_move_duration_warning", defaultValue: "This takes 10+ hours and cannot be cancelled."))
            case .unavailable:
                Text(String(localized: "settings_forced_move_cost_unknown_warning", defaultValue: "The cost could not be estimated; fees are paid from your Savings balance as the move runs. It takes 10+ hours and cannot be cancelled."))
            case nil:
                Text(String(localized: "balance_confirm_recover", defaultValue: "Move \(BitcoinFormatter.shared.formatAmount(Int(movableBalance))) to Savings? It takes 10+ hours and cannot be cancelled."))
            }
        }
        .tint(Color.Arke.gold4)
        .alert(L10n.errorTitle, isPresented: $showingError) {
            Button(L10n.buttonOk) { }
        } message: {
            Text(errorMessage ?? "An error occurred")
        }
        .overlay {
            if isProcessing {
                ZStack {
                    Color.black.opacity(0.3)
                        .ignoresSafeArea()
                    
                    ProgressView()
                        .controlSize(.large)
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }
    
    // MARK: - Actions

    /// Ask bark to price a forced move of exactly the uncovered VTXOs (the
    /// set `startExit` confirms; an in-flight exit's VTXOs can still read as
    /// spendable, so the explicit list is what keeps preview and action in
    /// step). A throw becomes `.unavailable`: the move stays startable.
    /// Returns true when this run's result landed in `costEstimate`, false
    /// when nothing was movable or a newer run superseded it.
    @discardableResult
    private func estimateExitCost() async -> Bool {
        guard !movableVtxos.isEmpty else { return false }

        estimateGeneration += 1
        let generation = estimateGeneration
        isEstimatingCost = true
        defer {
            if generation == estimateGeneration { isEstimatingCost = false }
        }

        let vtxoIds = movableVtxos.map(\.id)
        print("💰 Estimating exit cost for \(vtxoIds.count) VTXO(s), \(unmovableVtxos.count) ineligible left out...")

        // Both sides of the compare from bark, at the same moment: the
        // confirmed balance is read from bark's BDK wallet directly (a local
        // read, the number progressExits' own funding check sees) rather
        // than the cached model, which only the last refresh wrote (review
        // F2 2026-11-23). The cached model is the fallback if the read fails.
        let confirmed = (try? await manager.getOnchainBalance())
            .map { UInt64(clamping: $0.confirmedSat) } ?? confirmedOnchainBalance

        // bark rejects the whole estimate at the first VTXO whose exit chain
        // is not relayable; the amount partition catches sub-dust outputs,
        // this loop catches the rest by excluding what bark names and
        // retrying (DECIDED 2026-11-23, Features/Exit_Cost_Estimate.md §8).
        var outcome: ExitCostEstimateOutcome?
        var newlyExcluded: [String] = []
        do {
            let result = try await ExitEligibility.performExcludingIneligible(ids: vtxoIds) { ids in
                try await manager.estimateExitCost(vtxoIds: ids)
            }
            newlyExcluded = result.excludedIds
            if !newlyExcluded.isEmpty {
                print("⚠️ Exit cost estimate excluded \(newlyExcluded.count) non-standard VTXO(s): \(newlyExcluded)")
            }
            if let barkEstimate = result.value {
                let estimate = ExitCostEstimate(bark: barkEstimate, confirmedOnchainBalanceSats: confirmed)
                print("💰 Exit cost estimate for \(result.acceptedIds.count) VTXO(s): broadcast \(estimate.broadcastFeeSats) sats over \(estimate.transactionsToBroadcast) tx at \(estimate.feeRateSatPerVb) sat/vB (margin included), claim \(estimate.claimFeeSats) sats, confirmed Savings \(estimate.confirmedOnchainBalanceSats) sats, can afford: \(estimate.canAfford)")
                outcome = .estimated(estimate)
            } else {
                // Every candidate was excluded: nothing to price, nothing to
                // start. The view shows the dust-only state, not a failure.
                print("⚠️ Exit cost estimate: nothing left to price, all candidates non-standard")
                outcome = nil
            }
        } catch {
            // DECIDED 2026-10-19: a forced move is a recovery action; an
            // estimate that cannot be made is reported, not enforced.
            print("⚠️ Exit cost could not be estimated: \(error)")
            outcome = .unavailable
        }

        // A newer run (pull-to-refresh, or a Start tap during one) owns the
        // state now; this result would overwrite what an open alert shows.
        guard generation == estimateGeneration else { return false }
        excludedByEstimate.formUnion(newlyExcluded)
        costEstimate = outcome
        return true
    }
    
    private func loadExitData() async {
        do {
            // In-flight exits (not claimed, not cancelled) — cancelled exits
            // stay in bark's exit list forever and must not count here, or a
            // wallet with only a cancelled exit could never start a new move
            let allExits = try await manager.getExitVtxos()
            inFlightExits = allExits.filter { $0.isInFlight }

            // Spendable VTXOs no exit covers yet. Exiting VTXOs can still
            // report as spendable during the early exit phase, so membership
            // in the in-flight exit set is what decides coverage, not state.
            let inFlightIds = Set(inFlightExits.map(\.vtxoId))
            let vtxos = try await manager.getVTXOs()
            uncoveredVtxos = vtxos.filter {
                $0.state == .spendable && !inFlightIds.contains($0.id)
            }
            // Fresh load, fresh eligibility: a VTXO excluded last time is
            // tested again by the next estimate.
            excludedByEstimate = []

            let partition = ExitEligibility.partition(uncoveredVtxos)
            print("📊 Exit data loaded: \(inFlightExits.count) in-flight exit(s), \(uncoveredVtxos.count) uncovered VTXO(s), \(partition.unmovable.count) below the dust limit")

            // Refresh state for the two advisories. Fail-open to the
            // movement signal when the round list cannot be read: the exit
            // must never be blocked by this (Exit_Refresh_Coordination.md).
            let rounds = (try? await manager.pendingRoundStates()) ?? []
            if let height = await manager.getEstimatedBlockHeight() {
                refreshInFlight = RefreshSchedule.hasRefreshInFlight(rounds, currentHeight: height)
                    || (rounds.isEmpty && manager.hasActiveRefresh)
                // Only when the refresh is close enough to matter for an exit
                // that still has to confirm: within a day. A refresh weeks out
                // is noise next to the other notes on this screen.
                scheduledRefreshIn = RefreshSchedule.blocksUntilEarliestScheduledRefresh(rounds, currentHeight: height)
                    .flatMap { $0 <= 144 ? BlockTimeFormatter.duration(forBlocks: $0) : nil }
            } else {
                refreshInFlight = manager.hasActiveRefresh
                scheduledRefreshIn = nil
            }

            // Sync exit state
            try await manager.syncExits()

        } catch {
            print("⚠️ Failed to load exit data: \(error)")
            // Don't show error to user for background refresh failures
        }
        hasLoadedExitData = true
    }
    
    private func startExit() async {
        isProcessing = true
        defer { isProcessing = false }
        
        do {
            print("🚪 Starting unilateral exit...")

            // Always by explicit ids, always the movable set the card priced
            // (DECIDED 2026-11-23): bark's entire-wallet start skips
            // non-standard VTXOs silently and reports success even when it
            // started nothing, while the explicit-ids start throws at the
            // first sub-dust VTXO. Passing exactly what the user confirmed
            // avoids both, and keeps in-flight VTXOs (which can still read
            // as spendable early on) out of the call.
            // Re-read the VTXO set at start time, as bark's entire-wallet
            // start did: a refresh between load and tap may have consumed a
            // confirmed VTXO, and bark would start an exit that later ends
            // "already spent". Only a subset of what was confirmed can go.
            let confirmedIds = movableVtxos.map(\.id)
            let stillSpendable = Set(try await manager.getVTXOs().filter { $0.state == .spendable }.map(\.id))
            let ids = confirmedIds.filter { stillSpendable.contains($0) }
            if ids.count < confirmedIds.count {
                print("⚠️ Exit start: \(confirmedIds.count - ids.count) confirmed VTXO(s) no longer spendable, left out")
            }
            guard !ids.isEmpty else {
                print("⚠️ Exit not started: nothing a forced move can take")
                await loadExitData()
                return
            }

            // bark's explicit-ids start persists each exit before checking
            // the next id, so an ineligible VTXO the estimate did not see
            // (estimate unavailable, cap hit, superseded run) would leave the
            // ids before it started and the rest not. The same exclude-and-
            // retry loop as the estimate completes the set: bark skips ids
            // already in the exit process on the retry.
            let start = try await ExitEligibility.performExcludingIneligible(ids: ids) { ids in
                try await manager.startExitForVTXOs(vtxo_ids: ids)
            }
            if !start.excludedIds.isEmpty {
                print("⚠️ Exit start excluded \(start.excludedIds.count) ineligible VTXO(s): \(start.excludedIds)")
                excludedByEstimate.formUnion(start.excludedIds)
            }
            guard let result = start.value else {
                print("⚠️ Exit not started: every candidate was ineligible")
                await loadExitData()
                return
            }
            print("✅ Exit started for \(start.acceptedIds.count) VTXO(s), \(unmovableVtxos.count) left behind: \(result)")

            // Ask for notification permission at the moment of commitment so
            // the hourly check-in reminders can actually fire. Granting a
            // fresh prompt is an opt-in, so it also flips the global setting;
            // an explicit "off" in app settings stays respected.
            let statusBefore = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            let granted = await ExitProgressionNotifications.shared.requestPermissionIfNeeded()
            if granted && statusBefore == .notDetermined {
                notificationsEnabled = true
                await MainActor.run {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }

            // Start Live Activity monitoring for this exit
            if let exitVtxos = try? await manager.getExitVtxos() {
                await manager.exitProgressionService?.startExitMonitoring(for: exitVtxos)
            }
            
            // Refresh wallet state and exit data
            await manager.refresh()
            await loadExitData()
            
        } catch {
            print("❌ Failed to start exit: \(error)")
            errorMessage = "Failed to start exit: \(error.localizedDescription)"
            showingError = true
            // A failure after a partial start must not leave started exits
            // unmonitored and the screen showing the old amount.
            if let exitVtxos = try? await manager.getExitVtxos(), exitVtxos.contains(where: \.isInFlight) {
                await manager.exitProgressionService?.startExitMonitoring(for: exitVtxos)
            }
            await loadExitData()
        }
    }
    
}
