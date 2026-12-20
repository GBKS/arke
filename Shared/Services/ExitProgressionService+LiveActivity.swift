//
//  ExitProgressionService+LiveActivity.swift
//  Arké
//
//  Live Activity management extension for ExitProgressionService
//  Created by Claude on 5/12/26.
//

#if canImport(ActivityKit) && os(iOS)
import Foundation
import ActivityKit
import Bark
import OSLog

extension ExitProgressionService {

    // MARK: - Live Activity Management

    /// The single Live Activity tracking all concurrent exit movements.
    private static var activeActivity: Activity<ExitProgressActivityAttributes>?

    // MARK: - Start Exit Monitoring

    /// Start the Live Activity and schedule check-in notifications when an exit begins.
    func startExitMonitoring(for exitVtxos: [ExitVtxo]) async {
        Self.logger.info("🚀 [LiveActivity] Starting exit monitoring for \(exitVtxos.count) VTXO(s)")
        await startLiveActivity(for: exitVtxos)
        await ExitProgressionNotifications.shared.scheduleCheckInSequence()
    }

    /// Re-arm the check-in reminder backstop while exits are in flight, or
    /// clear leftovers when none are. Interim fix for the known gap in
    /// Background_Execution.md: reminders used to be scheduled only at exit
    /// start and cancelled on every launch, so any relaunch mid-exit
    /// permanently disarmed them. Called on launch (from `start()`) and on
    /// scenePhase → background; Phase 4's deadline + grace model replaces this.
    func rescheduleCheckInRemindersIfNeeded() async {
        do {
            let inFlight = try await wallet.getExitVtxos().filter { $0.isInFlight }
            if inFlight.isEmpty {
                await ExitProgressionNotifications.shared.cancelAllCheckInReminders()
            } else {
                Self.logger.notice("🔁 Re-arming check-in reminders for \(inFlight.count) in-flight exit(s)")
                await ExitProgressionNotifications.shared.scheduleCheckInSequence()
            }
        } catch {
            Self.logger.warning("⚠️ Could not evaluate exits for reminder rescheduling: \(error.localizedDescription)")
        }
    }

    // MARK: - Live Activity Lifecycle

    /// Ensure one Live Activity exists for the current exit batch. If an activity
    /// is already running, refreshes it instead of creating a duplicate.
    func startLiveActivity(for exitVtxos: [ExitVtxo]) async {
        guard !exitVtxos.isEmpty else {
            Self.logger.warning("⚠️ [LiveActivity] No VTXOs provided, skipping start")
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            Self.logger.info("⚠️ [LiveActivity] Live Activities not enabled by user")
            return
        }

        if Self.activeActivity != nil {
            Self.logger.info("ℹ️ [LiveActivity] Activity already running — refreshing instead")
            await updateAllLiveActivities()
            return
        }

        let exitCount = exitVtxos.count
        let attributes = ExitProgressActivityAttributes(
            exitId: UUID().uuidString,
            exitCount: exitCount,
            startTime: Date()
        )

        // Initial estimate: each exit starts at step 1 of ~5 steps.
        // Will be updated immediately by the next updateAllLiveActivities call.
        let estimatedTotal = max(1, exitCount * 5)
        let initialState = ExitProgressActivityAttributes.ContentState(
            currentStep: exitCount,
            totalSteps: estimatedTotal,
            stepDescription: exitCount > 1 ? "Moving \(exitCount) outputs to savings" : "Moving to savings",
            transactionsConfirmed: 0,
            totalTransactions: exitCount,
            exitState: .start,
            lastUpdated: Date(),
            needsCheckIn: false,
            isWaitingForBlocks: false,
            isClaimable: false,
            isClaimed: false,
            hasError: false
        )

        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: .init(state: initialState, staleDate: nil)
            )
            Self.activeActivity = activity
            Self.logger.info("✅ [LiveActivity] Started activity for \(exitCount) VTXO(s)")
        } catch {
            Self.logger.error("❌ [LiveActivity] Failed to start activity: \(error)")
        }
    }

    /// End the Live Activity with a final summary state. `statuses`, when
    /// provided, supplies the definitive step totals: the last pushed update
    /// can predate the transaction chain becoming known (e.g. right after a
    /// fresh-import replay), leaving a shorter step estimate than the exit
    /// detail views show.
    func endLiveActivity(success: Bool, statuses: [ExitTransactionStatus] = []) async {
        guard let activity = Self.activeActivity else {
            Self.logger.debug("⚠️ [LiveActivity] No active activity to end")
            return
        }

        let current = activity.content.state
        let aggregate = statuses.isEmpty ? nil : ExitProgress(statuses: statuses)
        let totalSteps = (aggregate?.totalSteps).flatMap { $0 > 0 ? $0 : nil } ?? current.totalSteps
        let totalTransactions = statuses.isEmpty
            ? current.totalTransactions
            : statuses.reduce(0) { $0 + max(1, Int($1.transactionCount)) }
        let finalState = ExitProgressActivityAttributes.ContentState(
            currentStep: success ? totalSteps : current.currentStep,
            totalSteps: totalSteps,
            stepDescription: success ? "Move complete!" : "Move stopped",
            transactionsConfirmed: totalTransactions,
            totalTransactions: totalTransactions,
            exitState: success ? .claimed : .start,
            lastUpdated: Date(),
            needsCheckIn: false,
            isWaitingForBlocks: false,
            isClaimable: false,
            isClaimed: success,
            hasError: !success
        )

        await activity.end(
            ActivityContent(state: finalState, staleDate: nil),
            dismissalPolicy: .after(.now + 3600)
        )

        Self.activeActivity = nil
        Self.logger.info("✅ [LiveActivity] Ended activity (success: \(success))")

        await ExitProgressionNotifications.shared.cancelAllCheckInReminders()
    }

    /// End the Live Activity immediately, with no summary banner. Used on
    /// wallet deletion, where the standard end (an hour-long "Move complete!"
    /// summary) would advertise an exit of a wallet that no longer exists.
    /// Sweeps all activities of our type, not just the tracked one, to catch
    /// orphans from a previous launch that were never reattached.
    func endLiveActivityImmediately() async {
        for activity in Activity<ExitProgressActivityAttributes>.activities {
            await activity.end(activity.content, dismissalPolicy: .immediate)
        }
        Self.activeActivity = nil
        Self.logger.info("🗑️ [LiveActivity] Ended all activities immediately")
    }

    // MARK: - Relaunch Reattachment

    /// Reattach to any surviving Live Activity on app launch and bring it up
    /// to date. Deliberately does NOT recreate a missing activity — see
    /// recreateMissingActivities(), which runs only after the first
    /// progression pass.
    func reattachToExistingActivities() async {
        guard let existing = Activity<ExitProgressActivityAttributes>.activities.first else { return }
        Self.activeActivity = existing
        Self.logger.info("✅ [LiveActivity] Reattached to existing activity")
        await updateAllLiveActivities()
    }

    /// Create a Live Activity if exits are in flight but no activity is running
    /// (e.g. after an app rebuild or a crash mid-exit). Must filter with
    /// `isInFlight`, not `isActive`: claimed and cancelled exits stay in bark's
    /// exit list forever, so an already-finished batch would otherwise respawn
    /// a "complete" activity on every launch. Must also run only AFTER the
    /// launch progression pass: a fresh seed import replays already-completed
    /// exits through the state machine, so they read as in-flight for the
    /// first few seconds until that pass settles them.
    func recreateMissingActivities() async {
        guard Self.activeActivity == nil else { return }
        do {
            let exitVtxos = try await wallet.getExitVtxos().filter { $0.isInFlight }
            guard !exitVtxos.isEmpty else { return }
            Self.logger.info("🆕 [LiveActivity] Recreating missing activity for \(exitVtxos.count) exit(s)")
            await startLiveActivity(for: exitVtxos)
            // Replace the placeholder step estimate with real chain data
            await updateAllLiveActivities()
        } catch {
            Self.logger.warning("⚠️ [LiveActivity] Failed to recreate missing activity: \(error)")
        }
    }

    // MARK: - Aggregate Update

    /// Fetch all exit statuses, build an aggregate progress, and push one update
    /// to the single Live Activity. Ends the activity when all exits are terminal.
    func updateAllLiveActivities() async {
        guard Self.activeActivity != nil else { return }

        do {
            let exitVtxos = try await wallet.getExitVtxos()

            var statuses: [ExitTransactionStatus] = []
            for vtxo in exitVtxos {
                // History is required: once an exit moves past Processing,
                // ExitProgress reconstructs the transaction chain from history
                // (transactionChain), so without it every exit collapses to a
                // single-transaction 5-step estimate and the step count
                // disagrees with the transaction detail views.
                guard let status = try await wallet.getExitStatus(
                    vtxoId: vtxo.vtxoId,
                    includeHistory: true,
                    includeTransactions: true
                ) else { continue }
                statuses.append(status)
            }

            let aggregate = ExitProgress(statuses: statuses)

            switch aggregate.phase {
            case .complete:
                await endLiveActivity(success: true, statuses: statuses)
            case .cancelled where exitVtxos.isEmpty:
                // All VTXOs gone from exit list — treat as complete
                await endLiveActivity(success: true)
            case .cancelled:
                // All remaining exits cancelled (vtxoAlreadySpent/canceled)
                await endLiveActivity(success: false)
            default:
                let activeCount = statuses.filter { status in
                    let parsed = status.parsedState
                    if case .vtxoAlreadySpent = parsed { return false }
                    if case .canceled = parsed { return false }
                    return true
                }.count

                var contentState = buildContentState(
                    from: statuses,
                    exitCount: activeCount,
                    needsCheckIn: false
                )

                // Override description if any movement is fee-blocked
                if let blocked = statuses.compactMap({ walletManager?.getExitBlockedInfo(for: $0.vtxoId) }).first {
                    contentState.stepDescription = Self.pausedDescription(for: blocked.reason)
                }

                await Self.activeActivity?.update(
                    ActivityContent(
                        state: contentState,
                        staleDate: Date().addingTimeInterval(120 * 60)
                    )
                )
                Self.logger.debug("✅ [LiveActivity] Updated (step \(aggregate.currentStep)/\(aggregate.totalSteps), phase: \(String(describing: aggregate.phase)))")
            }

            await cleanupDismissedActivities()

        } catch {
            Self.logger.error("❌ [LiveActivity] Failed to update activity: \(error)")
        }
    }

    // MARK: - User Check-In Handler

    /// Called when the user taps a check-in notification or opens the app.
    func userCheckedIn() async {
        Self.logger.info("👤 [LiveActivity] User checked in")
        await checkAndProgressExits()
        await walletManager?.refreshAfterVTXOChange()
        await updateAllLiveActivities()
        // Re-arm only while exits are still in flight; the pass above may
        // have claimed the last one (contract rule 13).
        await rescheduleCheckInRemindersIfNeeded()
    }

    // MARK: - Cleanup

    /// Remove the activity reference if the user dismissed it from the lock screen.
    func cleanupDismissedActivities() async {
        guard let current = Self.activeActivity else { return }
        let stillActive = Activity<ExitProgressActivityAttributes>.activities
        if !stillActive.contains(where: { $0.id == current.id }) {
            Self.activeActivity = nil
            Self.logger.info("🗑️ [LiveActivity] Activity dismissed by user")
        }
    }

    /// Whether a foreground check-in has anything to do: an exit is in
    /// flight in the manager's exit cache, or a Live Activity is still up
    /// (its final update after the last claim is also check-in work).
    /// The cache keeps this off the FFI on every foreground with no exits;
    /// the Live Activity alone missed exits on devices with activities
    /// turned off (contract rule 13, audit 2026-11-12 A.6).
    func hasActiveExits() async -> Bool {
        if Self.activeActivity != nil { return true }
        return walletManager?.hasActiveUnilateralExits ?? false
    }

    // MARK: - Content State Building

    private func buildContentState(
        from statuses: [ExitTransactionStatus],
        exitCount: Int,
        needsCheckIn: Bool
    ) -> ExitProgressActivityAttributes.ContentState {
        let aggregate = ExitProgress(statuses: statuses)

        let totalTransactions = statuses.reduce(0) { $0 + max(1, Int($1.transactionCount)) }
        let transactionsConfirmed = statuses.reduce(0) { $0 + countConfirmedTransactions($1) }

        let currentBlockHeight = statuses.compactMap { extractCurrentBlockHeight($0.parsedState) }.max()
        let targetBlockHeight = aggregate.claimableHeight
        let blocksRemaining: Int? = {
            guard let target = targetBlockHeight, let current = currentBlockHeight else { return nil }
            return max(0, Int(target) - Int(current))
        }()

        return ExitProgressActivityAttributes.ContentState(
            currentStep: aggregate.currentStep,
            totalSteps: max(1, aggregate.totalSteps),
            stepDescription: stepDescription(for: aggregate, exitCount: exitCount),
            transactionsConfirmed: transactionsConfirmed,
            totalTransactions: totalTransactions,
            exitState: Self.exitState(for: aggregate.phase),
            lastUpdated: Date(),
            needsCheckIn: needsCheckIn,
            currentBlockHeight: currentBlockHeight,
            targetBlockHeight: targetBlockHeight,
            blocksRemaining: blocksRemaining,
            isWaitingForBlocks: aggregate.phase == .waiting,
            isClaimable: aggregate.phase == .waiting,
            isClaimed: aggregate.phase == .complete,
            hasError: false
        )
    }

    private func stepDescription(for progress: ExitProgress, exitCount: Int) -> String {
        switch progress.phase {
        case .preparing:
            return exitCount > 1 ? "Moving \(exitCount) outputs to savings" : "Moving to savings"
        case .confirming:
            return "Confirming transactions"
        case .waiting:
            return "Waiting for timelock"
        case .claiming:
            return "Claiming automatically"
        case .complete:
            return exitCount > 1 ? "Moves complete" : "Move complete"
        case .cancelled:
            return "Move stopped"
        }
    }

    private static func exitState(for phase: ExitProgress.Phase) -> ExitState {
        switch phase {
        case .preparing:  return .start
        case .confirming: return .processing
        case .waiting:    return .awaitingDelta
        case .claiming:   return .claimInProgress
        case .complete:   return .claimed
        case .cancelled:  return .start
        }
    }

    private static func pausedDescription(for reason: ExitBlockedReason) -> String {
        switch reason {
        case .insufficientOnchainFunds: return "Paused — add onchain funds to continue"
        case .claimFeeExceedsOutput:    return "Paused — network fees too high"
        case .other:                    return "Paused — will retry automatically"
        }
    }

    private func countConfirmedTransactions(_ status: ExitTransactionStatus) -> Int {
        if case .processing(let state) = status.parsedState {
            return state.transactions.filter {
                if case .confirmed = $0.status { return true }
                return false
            }.count
        }
        return 0
    }

    private func extractCurrentBlockHeight(_ parsed: ParsedExitState?) -> UInt32? {
        guard let parsed else { return nil }
        switch parsed {
        case .start(let s):          return s.tipHeight
        case .processing(let s):     return s.tipHeight
        case .awaitingDelta(let s):  return s.tipHeight
        case .claimable(let s):      return s.tipHeight
        case .claimInProgress(let s): return s.tipHeight
        case .claimed(let s):        return s.tipHeight
        case .vtxoAlreadySpent(let s): return s.tipHeight
        case .canceled(let s):       return s.tipHeight
        case .unparsed:              return nil
        }
    }
}

#endif
