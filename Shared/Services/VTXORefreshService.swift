//
//  VTXORefreshService.swift
//  Ark wallet prototype
//
//  Created by Assistant on 4/17/26.
//

import Foundation
import ArkeUI
import SwiftUI
import Bark
import OSLog
import UserNotifications

/// Outcome of a manual refresh request.
///
/// `refreshManually()` can legitimately do nothing — no candidates after the
/// exclusions, or a check already holding the gate. Callers need to tell that
/// apart from a real schedule, otherwise the UI reports success for a refresh
/// that never happened (see Refresh_Deduplication.md).
enum ManualRefreshOutcome {
    /// A delegated refresh was registered or scheduled; the server will execute it.
    case scheduled(RoundState)
    /// The call reached bark but no round was created — nothing needed
    /// refreshing, or everything was excluded (mid-exit / already scheduled).
    case nothingToDo
    /// A refresh check was already running. Its exclusions cover the same
    /// VTXOs, so this request was intentionally dropped rather than raced.
    case alreadyInProgress
    /// The server rejected the inputs as unusable *and* the post-error
    /// refetch shows them locked in an issued round (F5 race): the refresh
    /// the user asked for is running — we just didn't schedule it.
    /// Surfacing this as an error told users "Refresh Failed" for a refresh
    /// in flight (Refresh_Deduplication.md §2).
    case alreadyIssuedByServer
    /// The server rejected the inputs as unusable and none of them is in
    /// flight: it considers them spent, exited or banned, so this wallet's
    /// view of them is out of date (the 2026-10-09 divergence incident).
    /// Also returned when every candidate is already held back by the
    /// 24 h back-off. Honest failure, not "already refreshing"
    /// (Refresh_Deduplication.md §9).
    case rejectedByServer
    /// The unscheduled candidates total less than bark's dust floor
    /// (`RefreshExclusion.minimumRefreshAmountSats`); bark would refuse to
    /// build the refresh before writing anything, so the app says so
    /// instead of showing that error as "Refresh Failed" (§10).
    case belowMinimum(totalSats: UInt64)
}

/// Watches bark's refresh schedule and arms the reminder behind it.
///
/// Since bark 0.9.1 (`Features/Refresh_Pass_Retirement.md`) bark plans and
/// submits a delegated refresh for every spendable VTXO itself, at the end of
/// every sync and on every block while the daemon runs; the server runs each
/// one at its height whether or not the phone is awake. The app's own
/// scheduling pass (`Features/Scheduled_Refresh.md`, 2026-11-29 to
/// 2026-12-12) is retired. What this service still does:
///
/// - **Reconcile** at launch, on every return to the foreground, twenty
///   seconds after the last wallet event, and at once after a mailbox push
///   wake: one read of bark's round states, its due set
///   (`getVtxosToRefresh`), Guard C and the back-off, a log line, and the
///   card's "first pass done" signal. It submits nothing. The app cannot
///   tell per coin whether bark holds a scheduled refresh for it (a
///   planner-placed participation writes no movement and locks nothing), so
///   "actionable" means due per bark and not in flight, never "not in Guard C".
/// - **"Refresh now"** (`refreshManually`), the escape hatch: one
///   `refreshVtxosDelegated` over the actionable set, with the 24 h rejection
///   back-off and its classifier.
/// - **The reminder** (§3.7 of the parent plan): for actionable coins, a day
///   after bark's own must-refresh height; and before the output of a
///   server-run refresh becomes due in a wallet nobody reopens.
@MainActor
@Observable
class VTXORefreshService {

    /// Logger for VTXO refresh service operations
    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "VTXORefresh")

    // MARK: - Configuration

    /// Blocks of grace behind an unscheduled VTXO's must-refresh height
    /// before the reminder fires (≈ one day): bark's planner gets every
    /// flush in that window first, so the reminder only surfaces a coin
    /// nothing has scheduled.
    private let reminderGraceBlocks = 144

    // MARK: - State

    /// Whether the service is currently running
    private(set) var isRunning: Bool = false

    /// Whether a reconcile or a manual refresh is in progress (the two never
    /// interleave; each reads a snapshot the other may be changing)
    private(set) var isChecking: Bool = false

    /// When the last reconcile completed; nil until the first one, which is
    /// the card's "scheduling" state
    private(set) var lastCheckTime: Date?

    /// Last error encountered (for debugging)
    private(set) var lastError: String?

    /// Scheduled notification date (for debugging/display)
    private(set) var scheduledNotificationDate: Date?

    /// The reminder the last recomputation could not arm because the
    /// system permission stopped it. Cleared when the permission is found
    /// granted (before arming, so a failed `add` leaves neither; pre-existing
    /// silent drop) or when no reminder is needed; left as it was when a
    /// recomputation keeps the previous reminder, except that a permission
    /// now granted clears it even then (review 2026-12-16, F2). The in-app
    /// notice is built from it (Docs/Features/Expiry_Reminder_Permission_Banner.md §2.1).
    private(set) var blockedReminder: BlockedExpiryReminder?

    /// Notification identifier for VTXO refresh reminders
    private let notificationIdentifier = "com.arke.vtxo.refresh.reminder"

    /// Inputs the server rejected as unusable, held back for 24 h so a
    /// wallet whose view has diverged from the server stops adding one
    /// Failed refresh row per launch (Refresh_Deduplication.md §9).
    /// Persisted device-locally; pruned to the spendable set on every check.
    private var rejectionBackoff: RefreshRejectionBackoff

    /// What the user did with the in-app notice (§2.9 of the plan): read by
    /// the notice and the balance-card glyph, written by `dismissNotice`,
    /// reset when the permission is seen granted. Device-local.
    private(set) var noticeDismissals: ExpiryNoticeDismissals

    /// A wallet event schedules a reconcile after this delay, replacing any
    /// already waiting, so the burst of movement events a round produces
    /// collapses into one follow-up instead of one pass per event (the
    /// 2026-11-29 export showed ten passes in six seconds).
    private let eventCoalescingDelay: TimeInterval = 20
    private var pendingEventPass: Task<Void, Never>?

    /// Among `vtxos`, the ids the back-off would hold back from a refresh
    /// call right now — the same per-id rule (`shouldSkip`, valve included)
    /// the two service paths apply, so the balance card's refused state
    /// and the service's behaviour cannot disagree (§10, D4).
    func heldBackVtxoIds(among vtxos: [VTXOModel], currentBlockHeight: Int?, thresholdBlocks: Int) -> Set<String> {
        let at = now()
        return Set(vtxos.filter {
            rejectionBackoff.shouldSkip(
                id: $0.id,
                expiryHeight: $0.expiryHeight,
                currentBlockHeight: currentBlockHeight,
                now: at,
                thresholdBlocks: thresholdBlocks
            )
        }.map(\.id))
    }

    // MARK: - Dependencies

    private let wallet: BarkWalletProtocol
    private weak var walletManager: WalletManager?
    private let defaults: UserDefaults
    private let now: () -> Date

    // MARK: - Initialization

    init(
        wallet: BarkWalletProtocol,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = { Date() }
    ) {
        self.wallet = wallet
        self.defaults = defaults
        self.now = now
        self.rejectionBackoff = RefreshRejectionBackoff.load(
            from: defaults,
            key: UserDefaults.refreshRejectedInputsKey
        )
        self.noticeDismissals = ExpiryNoticeDismissals.load(
            from: defaults,
            key: UserDefaults.expiryNoticeDismissalsKey
        )
    }

    /// Whether a device-local verdict may be written. The one window that
    /// must not refill a key is deletion: `DeleteWalletSettingView` and the
    /// launch-check removal raise `isDeletionInProgress` before the
    /// cleanup's `clearUserDefaults()`, and `stop()` comes only afterwards,
    /// in `deleteWallet(scope:)` (order corrected by review 2026-12-17, F2).
    /// Being stopped is not a reason to drop a verdict: `refreshManually`
    /// can record a server rejection after demotion's `stop()` with this
    /// object still alive, and a verdict lost there made the next launch
    /// re-submit the rejected ids (code review 2026-10-21). Nothing but the
    /// cleanup clears the key, so a write after a plain stop is kept.
    private var mayPersist: Bool {
        walletManager?.isDeletionInProgress != true
    }

    private func persistRejectionBackoff() {
        guard mayPersist else { return }
        rejectionBackoff.save(to: defaults, key: UserDefaults.refreshRejectedInputsKey)
    }

    /// The user dismissed the in-app notice: the calm one for good on this
    /// device, the urgent one for a day (`ExpiryNoticeDismissals`).
    func dismissNotice(_ notice: ExpiryReminderNotice) {
        noticeDismissals.dismiss(notice, now: now())
        persistNoticeDismissals()
        Self.logger.info("In-app expiry notice dismissed (\(notice.isUrgent ? "due coins, snoozed a day" : "renewal, acknowledged", privacy: .public))")
    }

    private func persistNoticeDismissals() {
        guard mayPersist else { return }
        noticeDismissals.save(to: defaults, key: UserDefaults.expiryNoticeDismissalsKey)
    }

    /// A granted permission is a revisited choice: the next denial shows the
    /// notice once more.
    private func resetNoticeDismissalsOnGrant() {
        guard noticeDismissals != ExpiryNoticeDismissals() else { return }
        noticeDismissals.permissionGranted()
        persistNoticeDismissals()
    }

    /// Tell the balance card the held-back set changed. Called after a
    /// verdict is recorded or pruned — *after*, because the post-error
    /// refetch has already bumped `transactionVersion` by then and the card
    /// reloaded against the old set (§10, D5).
    private func notifyRefreshStatusChanged() {
        walletManager?.refreshStatusVersion += 1
    }

    /// Resolve a `unusable_inputs` rejection after the post-error refetch,
    /// record a real rejection in the back-off, and say which it was.
    /// Shared by the auto and manual paths so they cannot drift.
    private func handleUnusableInputs(
        requested: [String],
        beingRefreshedBefore: Set<String>,
        error: Swift.Error
    ) async -> RefreshRejection.Verdict {
        let beingRefreshedAfter = await walletManager?.vtxoIdsBeingRefreshed() ?? []
        let message = error.localizedDescription
        let verdict = RefreshRejection.classify(
            requested: requested,
            beingRefreshedBefore: beingRefreshedBefore,
            beingRefreshedAfter: beingRefreshedAfter,
            serverMessage: message
        )
        switch verdict {
        case .inFlight(let ids):
            Self.logger.info("Server rejected \(requested.count) VTXO(s) as unusable; \(ids.count) entered an issued round since our check — treating as in-flight, not a failure")
        case .rejected(let ids, let precise):
            rejectionBackoff.record(ids: ids, precise: precise, at: now())
            persistRejectionBackoff()
            notifyRefreshStatusChanged()
            // One warning per attempt, server text public: VTXO ids are
            // pseudonymous and bark's own selection logger already prints
            // them; the reason is what support needs from a debug export.
            Self.logger.warning("Server rejected \(ids.count) of \(requested.count) VTXO(s) as unusable and none is in flight — holding them back for 24h (\(precise ? "ids from server" : "whole batch", privacy: .public)). Server said: \(message, privacy: .public)")
        }
        return verdict
    }

    /// Set the wallet manager reference (needed for data access)
    func setWalletManager(_ manager: WalletManager) {
        self.walletManager = manager
    }

    // MARK: - Lifecycle

    /// Start the service: one reconcile now, then one on every return to the
    /// foreground (`reconcileAfterForeground`).
    func start() {
        guard !isRunning else {
            Self.logger.warning("Service already running")
            return
        }

        Self.logger.info("Starting service (reconciles bark's refresh schedule at launch and on foreground return)")
        isRunning = true

        Task {
            await reconcile()
            await scheduleNextRefreshNotification()
        }
    }

    /// Stop the service
    func stop() {
        guard isRunning else { return }

        Self.logger.info("Stopping service")
        isRunning = false
        pendingEventPass?.cancel()
        pendingEventPass = nil
    }

    /// Reconcile and recompute the reminder when the app returns to the
    /// foreground. The reminder is a fixed time interval derived from an
    /// assumed block rate, so it drifts against the real chain while the app
    /// is away; recomputing from a fresh block height on every foreground
    /// return keeps that drift bounded to one background stretch.
    func reconcileAfterForeground() async {
        guard isRunning else { return }
        Self.logger.info("Foreground return — reconciling the refresh schedule and recomputing the reminder")
        await reconcile()
        await scheduleNextRefreshNotification()
    }

    /// Reconcile at once after a mailbox push wake, without the event
    /// coalescing: the push arrives inside a ~30 s background window. bark
    /// scheduled whatever the wake's own sync produced (a completed
    /// server-run refresh's new coin) at the end of that sync; this read is
    /// what moves the renewal reminder behind it before the window closes.
    /// Any reconcile already waiting on the coalescing timer is folded in.
    func reconcileNowAfterPushWake() async {
        guard isRunning else { return }
        pendingEventPass?.cancel()
        pendingEventPass = nil
        // A pass already running holds a snapshot from before the refresh;
        // wait for it rather than letting the gate drop this one (review
        // 2026-11-30, F13). Bounded so a stuck pass cannot pin the wake.
        var waited = 0
        while isChecking && waited < 50 {
            try? await Task.sleep(for: .milliseconds(200))
            waited += 1
        }
        guard isRunning else { return }
        Self.logger.info("Mailbox push wake — reconciling the refresh schedule and recomputing the reminder")
        await reconcile()
        await scheduleNextRefreshNotification()
    }

    /// Reconcile after a wallet event: a received payment, a completed refresh
    /// or round, a Lightning claim. bark schedules the new coin in the sync
    /// that produced the event; the reconcile confirms it and moves the
    /// reminder. Cheap when there is nothing new: it reads and returns.
    func reconcileAfterWalletEvent() async {
        guard isRunning else { return }
        pendingEventPass?.cancel()
        pendingEventPass = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(self.eventCoalescingDelay))
            guard !Task.isCancelled, self.isRunning else { return }
            Self.logger.info("Wallet event — reconciling the refresh schedule and recomputing the reminder")
            await self.reconcile()
            await self.scheduleNextRefreshNotification()
        }
    }

    // MARK: - Candidate selection

    /// Everything the reconcile, the manual path and the reminder need, read
    /// in one pass.
    private struct Selection {
        /// Actionable VTXOs: bark's due set after Guard B, Guard C and the
        /// back-off; what the manual path submits and the card offers.
        let candidates: [Vtxo]
        /// VTXOs the 24 h back-off holds.
        let heldBack: [Vtxo]
        /// Guard C's set as read before any call, for the rejection classifier.
        let beingRefreshedIds: Set<String>
        /// How many spendable VTXOs bark reported, how many it calls due, and
        /// how many of the due ones the exit and in-flight guards removed,
        /// for the pass's log line.
        let spendableCount: Int
        let dueCount: Int
        let inFlightOrExitingCount: Int
        let currentBlockHeight: Int
        /// The server's VTXO lifetime, for the one-lifetime reminder.
        let vtxoLifetimeBlocks: Int
        /// bark's pending round states as read for this selection (empty
        /// when the read failed; see `pendingRoundsReadFailed`).
        let pendingRounds: [RoundState]
        /// The round list could not be read: the valve stays shut and the
        /// renewal reminder is left as it was (review 2026-11-30, F12).
        let pendingRoundsReadFailed: Bool
        /// bark's live `vtxo_refresh_expiry_threshold` (216 on mainnet, 36
        /// on signet from bark 0.9.1; 144 / 12 before), read back from the
        /// wallet config. The scheduled refresh height is derived from it, so
        /// the mainnet constant must not be used here: Second's signet VTXOs
        /// live 144 blocks, and `expiry − 216` would send every one of them
        /// to the next round on every launch (simulator run 2026-11-29, with
        /// the then constant of 144).
        let expiryThresholdBlocks: Int
    }

    /// Spendable VTXOs minus the exclusions. Guard C's near-expiry valve is
    /// switched off while a live scheduled refresh exists (`Features/Scheduled_Refresh.md`
    /// §3.4): a scheduled VTXO's pending entry is legitimately old, and the
    /// valve would re-admit it every launch inside the threshold.
    ///
    /// - Parameter pruneBackoff: the launch/foreground reconcile prunes
    ///   verdicts to the spendable set; the manual path and the reminder do not.
    /// - Returns: nil when the inputs are not available yet (logged).
    private func selectCandidates(pruneBackoff: Bool) async throws -> Selection? {
        // The block height goes through the async getter, which refetches
        // once the 60s cache has expired — the synchronous property returned
        // nil after that and skipped the check with "missing data".
        let fetchedBlockHeight = await walletManager?.getEstimatedBlockHeight() ?? nil
        guard let arkInfo = walletManager?.arkInfo,
              let currentBlockHeight = fetchedBlockHeight else {
            let missingArkInfo = walletManager?.arkInfo == nil
            let missingBlockHeight = fetchedBlockHeight == nil
            Self.logger.warning("Missing required data - arkInfo: \(missingArkInfo), blockHeight: \(missingBlockHeight), skipping")
            return nil
        }

        // Two exclusions (see RefreshExclusion):
        // - Guard B: mid-exit VTXOs stay spendable since bark 0.11.3
        //   (MR #2117); refreshing one spends it and self-cancels the
        //   exit (Exit_Refresh_Coordination.md).
        // - Guard C: VTXOs already scheduled or in an in-flight refresh —
        //   bark writes the pending movement at scheduling time, so this is
        //   also the "already scheduled" signal (Refresh_Deduplication.md,
        //   Scheduled_Refresh.md C6).
        let exitingIds = await exitingVtxoIds()
        let beingRefreshedIds = await walletManager?.vtxoIdsBeingRefreshed() ?? []
        let pendingRefreshMovements = walletManager?.transactions.filter {
            $0.category == .refresh && $0.status == .pending
        } ?? []
        let pendingRoundsRead = await pendingRoundStatesRead()
        let pendingRounds = pendingRoundsRead ?? []
        let expiryThresholdBlocks = await liveExpiryThresholdBlocks()
        // Guard C's near-expiry valve exists for a pending entry nobody acts
        // on. While bark holds any round state — a future scheduled refresh,
        // a next-round delegation or an issued round — the entry is live and
        // the valve must stay shut, or a scheduled coin inside the threshold
        // is re-submitted on every pass (review 2026-11-30, F10). With the
        // round list unreadable the valve stays shut as well.
        let valveEnabled = pendingRoundsRead?.isEmpty ?? false
        let allSpendable = try await wallet.spendableVtxos()
        // The actionable set is bark's own due set, not "spendable minus
        // Guard C": a scheduled refresh bark's planner placed writes no
        // movement until the server runs it and locks nothing, so Guard C
        // cannot see it (`Features/Refresh_Pass_Retirement.md` R8, review
        // F1). `getVtxosToRefresh` is the must set, plus the should set once
        // that is non-empty, minus the inputs of frozen participations (R9):
        // what bark would pull into the next round right now. A coin in an
        // open future participation inside its must window shows here until
        // the daemon's next maintain pulls it forward (step 1, F2).
        let due = try await wallet.getVtxosToRefresh()
        let guarded = RefreshExclusion.filter(
            due,
            exitingIds: exitingIds,
            beingRefreshedIds: beingRefreshedIds,
            currentBlockHeight: currentBlockHeight,
            valveEnabled: valveEnabled,
            thresholdBlocks: expiryThresholdBlocks
        )

        if guarded.count < due.count {
            let exiting = due.filter { exitingIds.contains($0.id) }.count
            Self.logger.info("\(due.count - guarded.count) of \(due.count) due VTXO(s) in flight or exiting (\(exiting) in an exit, \(beingRefreshedIds.count) id(s) in Guard C from \(pendingRefreshMovements.count) pending refresh movement(s) and \(pendingRounds.count) pending round(s))")
        }

        // Server rejections (§9): prune verdicts whose VTXO left the
        // spendable set or aged out, then hold back the rest.
        if pruneBackoff {
            let beforePrune = rejectionBackoff
            rejectionBackoff.prune(keeping: Set(allSpendable.map(\.id)), now: now())
            if rejectionBackoff != beforePrune {
                persistRejectionBackoff()
                notifyRefreshStatusChanged()
            }
        }
        let (candidates, heldBack) = rejectionBackoff.filter(
            guarded,
            currentBlockHeight: currentBlockHeight,
            now: now(),
            thresholdBlocks: expiryThresholdBlocks
        )
        if !heldBack.isEmpty {
            Self.logger.info("Holding back \(heldBack.count) VTXO(s) the server rejected as unusable within the last 24h")
        }

        return Selection(
            candidates: candidates,
            heldBack: heldBack,
            beingRefreshedIds: beingRefreshedIds,
            spendableCount: allSpendable.count,
            dueCount: due.count,
            inFlightOrExitingCount: due.count - guarded.count,
            currentBlockHeight: currentBlockHeight,
            vtxoLifetimeBlocks: arkInfo.vtxoExpiryDelta,
            pendingRounds: pendingRounds,
            pendingRoundsReadFailed: pendingRoundsRead == nil,
            expiryThresholdBlocks: expiryThresholdBlocks
        )
    }

    /// bark's own must-refresh threshold for this network, from the wallet
    /// config it runs with; the mainnet constant only if the read fails.
    private func liveExpiryThresholdBlocks() async -> Int {
        do {
            return Int(try await wallet.getConfig().vtxoRefreshThresholdBlocks)
        } catch {
            Self.logger.warning("Could not read the refresh threshold from the wallet config; using \(RefreshExclusion.hardExpiryThresholdBlocks): \(error.localizedDescription)")
            return RefreshExclusion.hardExpiryThresholdBlocks
        }
    }

    /// Pending round states, or nil when the read failed. Callers treat nil
    /// as "assume live" (valve shut, reminder kept), never as "no rounds".
    private func pendingRoundStatesRead() async -> [RoundState]? {
        do {
            return try await wallet.pendingRoundStates()
        } catch {
            Self.logger.warning("Could not read pending round states: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Reconcile

    /// One read of bark's refresh schedule: how many pending participations
    /// it holds, how many coins bark calls due right now, how many of those
    /// are actionable from here, how many the back-off holds. Submits
    /// nothing. bark scheduled everything it could at the end of the sync
    /// that preceded this call (`Features/Refresh_Pass_Retirement.md` R1);
    /// a due coin that is not in flight is what the card offers for
    /// "Refresh now", and what the daemon's own maintain takes next anyway.
    private func reconcile() async {
        guard !isChecking else {
            Self.logger.debug("Reconcile already in progress, skipping")
            return
        }

        isChecking = true
        defer { isChecking = false }

        do {
            // No data, no pass: `lastCheckTime` stays nil so the card keeps
            // its "scheduling" state instead of offering a tap that cannot
            // read either (review F7).
            guard let selection = try await selectCandidates(pruneBackoff: true) else {
                return
            }

            let dueSats = selection.candidates.reduce(UInt64(0)) { $0 + $1.amountSats }
            Self.logger.info("Reconcile: \(selection.spendableCount) spendable VTXO(s), \(selection.pendingRounds.count) pending round state(s)\(selection.pendingRoundsReadFailed ? " (read failed)" : "", privacy: .public), \(selection.dueCount) due per bark, \(selection.inFlightOrExitingCount) of those in flight or exiting, \(selection.candidates.count) actionable (\(dueSats) sats), \(selection.heldBack.count) held back, tip \(selection.currentBlockHeight), threshold \(selection.expiryThresholdBlocks)")
            if !selection.candidates.isEmpty {
                // One notice per reconcile, not a loop the app has to break:
                // the daemon's next maintain pulls the due set into the next
                // round itself while the app is open; the card offers the
                // amount for a manual refresh in the meantime.
                Self.logger.notice("⚠️ \(selection.candidates.count) VTXO(s) totalling \(dueSats) sats are due for a refresh and not in flight; the balance card offers a manual refresh")
            }
            lastCheckTime = Date()
            lastError = nil
        } catch {
            // Log and keep the service running; the read is the whole pass,
            // so there is nothing to republish.
            let errorMessage = error.localizedDescription
            Self.logger.error("Error during reconcile: \(errorMessage)")
            lastError = errorMessage
            lastCheckTime = Date()
        }
    }

    // MARK: - Manual Refresh (for UI triggers)

    /// Refresh the unscheduled VTXOs in the next round (the balance card's
    /// "Refresh now"). The escape hatch for a coin bark's flush left
    /// unscheduled: one `refreshVtxosDelegated` over the candidates, which
    /// bark 0.9.1 widens to its own must/should set (step 1 review F1).
    ///
    /// - Returns: What actually happened, so the caller can avoid reporting
    ///   success for a no-op (`ManualRefreshOutcome`).
    func refreshManually() async throws -> ManualRefreshOutcome {
        Self.logger.info("Manual refresh requested")

        // Same gate as the reconcile: interleaving would let each path read
        // a pre-exclusion snapshot of the other's work.
        guard !isChecking else {
            Self.logger.info("Refresh check already in progress — manual request skipped")
            return .alreadyInProgress
        }
        isChecking = true
        defer { isChecking = false }

        // No prune here: the reconcile prunes on every launch. Missing data
        // is an honest failure, not "nothing to do" (review F7).
        guard let selection = try await selectCandidates(pruneBackoff: false) else {
            throw BarkErrorArke.commandFailed(
                String(localized: "error_refresh_data_unavailable", defaultValue: "Wallet data is not available yet. Check the connection and try again.")
            )
        }

        guard !selection.candidates.isEmpty else {
            if !selection.heldBack.isEmpty {
                Self.logger.info("Manual refresh: all \(selection.heldBack.count) candidate(s) were rejected by the server within the last 24h — not re-submitting")
                return .rejectedByServer
            }
            Self.logger.debug("Manual refresh: every VTXO is already scheduled")
            return .nothingToDo
        }

        // bark refuses to build a refresh under its dust floor before writing
        // anything; say so rather than surfacing that as "Refresh Failed"
        // (Refresh_Deduplication.md §10, D1).
        let vtxoIds = selection.candidates.map(\.id)
        let total = selection.candidates.reduce(UInt64(0)) { $0 + $1.amountSats }
        guard total >= RefreshExclusion.minimumRefreshAmountSats else {
            Self.logger.info("Manual refresh: \(vtxoIds.count) VTXO(s) total \(total) sats, under the \(RefreshExclusion.minimumRefreshAmountSats)-sat floor — not submitting")
            return .belowMinimum(totalSats: total)
        }

        do {
            Self.logger.info("Manual refresh: \(vtxoIds.count) VTXO(s) (\(total) sats) for the next round")
            let roundState = try await wallet.refreshVtxosDelegated(vtxoIds: vtxoIds)
            // Refetch on both no-op and success — the exclusions are derived
            // from transaction state, so the next read must see whatever this
            // wrote (C6: the pending movement exists from the call on).
            await walletManager?.refreshAfterVTXOChange()
            guard let roundState else {
                Self.logger.info("Manual refresh: bark made no refresh for \(vtxoIds.count) VTXO(s) (nothing to refresh)")
                return .nothingToDo
            }
            Self.logger.notice("📅 Manual refresh registered: \(vtxoIds.count) VTXO(s), round state \(roundState.id), \(roundState.scheduledHeight.map { "height \($0)" } ?? "next round", privacy: .public)")
            return .scheduled(roundState)
        } catch {
            // bark writes the Pending refresh movement before the server call
            // (F1/C6), so a throw can leave a movement behind. Refetch before
            // classifying or propagating.
            await walletManager?.refreshAfterVTXOChange()
            guard isUnusableInputsRejection(error) else {
                Self.logger.error("Manual refresh call failed for \(vtxoIds.count) VTXO(s): \(error.localizedDescription)")
                throw error
            }
            switch await handleUnusableInputs(
                requested: vtxoIds,
                beingRefreshedBefore: selection.beingRefreshedIds,
                error: error
            ) {
            case .inFlight:
                return .alreadyIssuedByServer
            case .rejected:
                return .rejectedByServer
            }
        }
    }

    /// IDs of VTXOs currently in the unilateral exit process (any state).
    ///
    /// On error this returns an empty set and the refresh proceeds unfiltered:
    /// a missed exclusion only risks the benign self-cancel race (funds stay
    /// safe), whereas skipping the refresh entirely could miss a near-expiry
    /// renewal, which risks actual fund loss.
    private func exitingVtxoIds() async -> Set<String> {
        do {
            return Set(try await wallet.getExitVtxos().map { $0.vtxoId })
        } catch {
            Self.logger.warning("Could not fetch exit VTXOs for refresh exclusion: \(error.localizedDescription)")
            return []
        }
    }

    // MARK: - Notification Scheduling

    /// Schedule the local reminder that is the floor under bark's scheduled
    /// refreshes (`Features/Scheduled_Refresh.md` §3.7): for coins at or
    /// above the floor that bark has left unscheduled, a day after their
    /// must-refresh height, naming the amount; and, for a wallet whose coins
    /// are all scheduled, before the output of a server-run refresh becomes
    /// due. Whichever is earlier.
    func scheduleNextRefreshNotification() async {
        do {
            // A notice whose premise is gone must not outlive an unreadable
            // pass: the user allowed notifications in Settings and came back
            // offline, so the reads below throw and the previous reminder is
            // kept — but "notifications are off" is no longer true (review
            // 2026-12-16, F2). The reminder itself arms on the next readable
            // pass, as it would for any authorized wallet offline.
            if blockedReminder != nil {
                let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                if status == .authorized || status == .provisional {
                    Self.logger.info("Notification permission granted since the last pass — clearing the in-app notice")
                    blockedReminder = nil
                    resetNoticeDismissalsOnGrant()
                }
            }

            // An expired snooze is dropped on every pass, before the reads
            // can fail: the panel and the balance-card glyph both compare
            // against the clock in their bodies but re-render on different
            // triggers, and this mutation is the one both observe (review
            // 2026-12-17, F3). Pruning only on the blocked branch left the
            // glyph up next to a returned panel after an offline return.
            if noticeDismissals.prune(now: now()) {
                persistNoticeDismissals()
            }

            // Read first, cancel second: a cold offline launch has no data,
            // and the reminder is the floor for exactly the wallet that never
            // gets another chance to schedule (review F4). The previous reminder
            // stays armed until a successful read replaces or clears it.
            guard let selection = try await selectCandidates(pruneBackoff: false) else {
                Self.logger.info("Cannot recompute the refresh reminder - missing data; keeping the previous one")
                return
            }

            // Two reasons to remind, whichever comes first:
            //
            // 1. Coins bark calls due that nothing has taken in flight (a
            //    flush that keeps failing, a wallet offline since the coin
            //    became due): a day after bark's must-refresh height, and
            //    never sooner than that day from now, so a coin already past
            //    its height does not arm a banner for the next minute
            //    (review 2026-12-12, F2). Coins under the floor are left out
            //    when they are all there is: nothing can refresh them alone
            //    and they would nag forever.
            // 2. A scheduled refresh the server will run with the app closed
            //    produces a new VTXO bark has never seen and cannot schedule
            //    until the next open. A wallet that is never reopened is
            //    protected for one lifetime only, so remind shortly before
            //    that new coin becomes due: the scheduled height plus a
            //    lifetime minus the threshold, less grace (review
            //    2026-11-30, gap 1).
            let unscheduledSats = selection.candidates.reduce(UInt64(0)) { $0 + $1.amountSats }
            let unscheduled = unscheduledSats >= RefreshExclusion.minimumRefreshAmountSats
                ? selection.candidates : []

            let blocksUntilUnscheduledReminder: Int? = unscheduled.isEmpty ? nil : unscheduled.map { vtxo -> Int in
                let mustRefreshAt = RefreshSchedule.reminderHeight(
                    expiryHeight: Int(vtxo.expiryHeight),
                    thresholdBlocks: selection.expiryThresholdBlocks
                )
                return max(mustRefreshAt - selection.currentBlockHeight, 0) + reminderGraceBlocks
            }.min()

            // Never before the refresh itself has run: on a network whose
            // lifetime minus threshold is within the grace (signet: 144 − 12
            // against 144) the formula would otherwise fire ahead of the
            // scheduled height and announce a refresh that has not happened
            // (review 2026-11-30, F11).
            let blocksUntilRenewalReminder: Int? = selection.pendingRounds.compactMap { round -> Int? in
                guard round.state == .delegatedPending, let height = round.scheduledHeight else { return nil }
                let newCoinDue = Int(height) + selection.vtxoLifetimeBlocks - selection.expiryThresholdBlocks
                let remindAt = max(newCoinDue - reminderGraceBlocks, Int(height) + 1)
                return remindAt - selection.currentBlockHeight
            }.min()

            // The round list could not be read and nothing else needs a
            // reminder: keep whatever is armed rather than clearing the
            // renewal floor on a transient error (F12).
            if blocksUntilUnscheduledReminder == nil && selection.pendingRoundsReadFailed {
                Self.logger.info("Cannot recompute the renewal reminder - round list unreadable; keeping the previous one")
                return
            }

            // The reads above await; a wallet closed or deleted meanwhile
            // (`cancelScheduledNotification` then `stop`) must get neither a
            // re-armed reminder nor a notice (review 2026-12-16, F3; same
            // guard as `persistRejectionBackoff`).
            guard isRunning else {
                Self.logger.info("Service stopped during the reminder read — leaving the reminder and the notice cleared")
                return
            }

            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationIdentifier])
            scheduledNotificationDate = nil

            let renewalIsFirst: Bool
            let blocksUntilReminder: Int
            switch (blocksUntilUnscheduledReminder, blocksUntilRenewalReminder) {
            case (nil, nil):
                Self.logger.debug("No unscheduled VTXO at or above the floor (\(selection.candidates.count) unscheduled, \(selection.heldBack.count) held back) and no scheduled refresh to renew after - no reminder needed")
                blockedReminder = nil
                return
            case (let some?, nil):
                blocksUntilReminder = some
                renewalIsFirst = false
            case (nil, let renewal?):
                blocksUntilReminder = max(renewal, 1)
                renewalIsFirst = true
            case (let some?, let renewal?):
                renewalIsFirst = renewal < some
                blocksUntilReminder = max(min(some, renewal), 1)
            }
            let amountSats = unscheduledSats

            // Convert to time. Bitcoin signet targets the same ~10-minute
            // block interval as mainnet (measured ~10.8 min/block on
            // 2026-09-26/27); the previous 150s/block assumption fired the
            // reminder ~4x early and, because the app reschedules on every
            // launch, kept firing it. Same constant the expiry UI uses.
            let secondsPerBlock = BlockTimeFormatter.secondsPerBlock
            let secondsUntilReminder = blocksUntilReminder * secondsPerBlock
            let notificationDate = Date().addingTimeInterval(TimeInterval(secondsUntilReminder))

            Self.logger.info("Scheduling refresh reminder for \(notificationDate) (\(renewalIsFirst ? "renewal after a scheduled refresh" : "\(unscheduled.count) unscheduled VTXO(s), \(amountSats) sats", privacy: .public), \(blocksUntilReminder) blocks from now)")

            // Check notification authorization; prompt only while undetermined —
            // a denied status is respected without re-requesting every cycle.
            let center = UNUserNotificationCenter.current()
            var authStatus = await center.notificationSettings().authorizationStatus
            if authStatus == .notDetermined {
                _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                authStatus = await center.notificationSettings().authorizationStatus
            }
            guard authStatus == .authorized || authStatus == .provisional else {
                // iOS will not take the notification, so keep what it would
                // have said: the in-app notice shows it instead
                // (Expiry_Reminder_Permission_Banner.md §2.1). The due coins
                // win over the renewal even when the renewal would have fired
                // first; the amount is the actionable fact.
                // While a round is running the card reads "Refreshing" and
                // its row offers nothing, so the urgent notice's "Refresh it
                // now" would lead to a dead end: show the calm notice until
                // the round settles, with the due coin's own lead (the grace
                // day), not the renewal lead, which is one block on signet
                // (review 2026-12-17, F2). Only a round bark reports as in
                // flight counts; the card also treats a pending refresh
                // movement with no round behind it as "Refreshing", but that
                // is the stale case Guard C's valve re-admits, where the
                // urgent notice is the right one and nothing would ever
                // settle (F3). The rounds are re-read from bark every pass.
                // (DECIDED 2026-12-17, Expiry_Reminder_Permission_Banner.md §2.10.)
                let refreshInFlight = RefreshSchedule.hasRefreshInFlight(
                    selection.pendingRounds, currentHeight: selection.currentBlockHeight
                )
                let reminder: BlockedExpiryReminder.Reminder
                if let dueLead = blocksUntilUnscheduledReminder, refreshInFlight {
                    reminder = .renewal(blocksUntilReminder: max(dueLead, 1))
                } else if !unscheduled.isEmpty {
                    let blocksUntilEarliestExpiry = unscheduled
                        .map { Int($0.expiryHeight) - selection.currentBlockHeight }
                        .min() ?? 0
                    reminder = .unscheduledCoins(amountSats: Int(unscheduledSats), blocksUntilEarliestExpiry: blocksUntilEarliestExpiry)
                } else {
                    reminder = .renewal(blocksUntilReminder: blocksUntilReminder)
                }
                blockedReminder = BlockedExpiryReminder(reminder: reminder, authorization: authStatus)
                Self.logger.notice("Refresh reminder not armed: notification permission \(Self.describe(authStatus), privacy: .public) — \(Self.describe(reminder), privacy: .public)\(!unscheduled.isEmpty && refreshInFlight ? " (due coins deferred: a round is in flight)" : "", privacy: .public); the in-app notice takes over")
                return
            }
            blockedReminder = nil
            resetNoticeDismissalsOnGrant()

            // Create notification content
            let content = UNMutableNotificationContent()
            if renewalIsFirst {
                content.title = String(localized: "notification_vtxo_refresh_renewal_title", defaultValue: "Refresh due soon")
                content.body = String(
                    localized: "notification_vtxo_refresh_body_renewal",
                    defaultValue: "Your payments balance needs its next refresh scheduled. Opening Arké once does it."
                )
            } else {
                content.title = String(localized: "notification_vtxo_refresh_title", defaultValue: "Time to Refresh")
                content.body = String(
                    localized: "notification_vtxo_refresh_body_amount %@",
                    defaultValue: "\(BitcoinFormatter.shared.formatAmount(Int(amountSats))) needs a refresh to stay spendable. Open Arké to schedule it."
                )
            }
            content.sound = .default
            content.categoryIdentifier = "VTXO_REFRESH"

            // Schedule notification
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(max(secondsUntilReminder, 60)), repeats: false)
            let request = UNNotificationRequest(identifier: notificationIdentifier, content: content, trigger: trigger)

            try await center.add(request)
            scheduledNotificationDate = notificationDate

            Self.logger.info("Successfully scheduled notification for \(notificationDate)")

        } catch {
            Self.logger.error("Failed to schedule notification: \(error.localizedDescription)")
        }
    }

    /// Cancel any pending refresh notifications, and the in-app notice that
    /// stands in for one (wallet close and deletion).
    func cancelScheduledNotification() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationIdentifier])
        scheduledNotificationDate = nil
        blockedReminder = nil
        Self.logger.debug("Cancelled scheduled notification")
    }

    // MARK: - Log helpers

    private static func describe(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "not determined"
        case .denied: return "denied"
        case .authorized: return "authorized"
        case .provisional: return "provisional"
        case .ephemeral: return "ephemeral"
        @unknown default: return "unknown (\(status.rawValue))"
        }
    }

    private static func describe(_ reminder: BlockedExpiryReminder.Reminder) -> String {
        switch reminder {
        case .unscheduledCoins(let amountSats, let blocksUntilEarliestExpiry):
            return "\(amountSats) sats due, earliest expiry in \(blocksUntilEarliestExpiry) blocks"
        case .renewal(let blocksUntilReminder):
            return "renewal after a scheduled refresh, \(blocksUntilReminder) blocks out"
        }
    }
}
