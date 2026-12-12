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
    /// The submittable candidates total less than bark's dust floor
    /// (`RefreshExclusion.minimumRefreshAmountSats`); bark would refuse to
    /// build the refresh before writing anything, so the app says so
    /// instead of showing that error as "Refresh Failed" (§10).
    case belowMinimum(totalSats: UInt64)
}

/// Schedules every spendable VTXO's refresh with the server.
///
/// Since 2026-11-29 (`Features/Scheduled_Refresh.md`) the service no longer
/// waits for the fee-free window to open while the app happens to be in the
/// foreground. Whenever the app is open it schedules each unscheduled VTXO with the
/// server: a delegated refresh scheduled for the latest safe height — bark's
/// must-refresh threshold, or the first free block if the server's free
/// window opens later (`refreshVtxosScheduled`, `RefreshSchedule.target`) —
/// or for the next round when bark already flags the VTXO as due
/// (`refreshVtxosDelegated`). Coins under bark's dust floor ride along with a
/// real coin's refresh (`RefreshSchedule.plan`, §3.11). The server runs the
/// round at that height whether or not the phone is awake; the fee is fixed
/// at scheduling time and never rises.
///
/// Design:
/// - Runs at launch, on every return to the foreground, twenty seconds after
///   the last wallet event, and at once after a mailbox push wake; no timer.
/// - A VTXO counts as scheduled when Guard C sees it (bark writes the pending
///   refresh movement at scheduling time) or when this session scheduled it in
///   the last ten minutes, so a second launch schedules nothing.
/// - The reminder notification is the floor: for coins a pass could not
///   schedule, a day after their height; and before the output of a
///   server-run refresh becomes due, since the app cannot schedule a coin it
///   has not seen (§3.7).
@MainActor
@Observable
class VTXORefreshService {

    /// Logger for VTXO refresh service operations
    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "VTXORefresh")

    // MARK: - Configuration

    /// Blocks of grace behind an unscheduled VTXO's scheduled refresh height before the
    /// reminder fires (≈ one day): the reminder should only surface when
    /// every open-app scheduled refresh attempt has failed, not race one.
    private let reminderGraceBlocks = 144

    // MARK: - State

    /// Whether the service is currently running
    private(set) var isRunning: Bool = false

    /// Whether a check is currently in progress (prevents overlapping checks)
    private var isChecking: Bool = false

    /// Last time VTXOs were checked for scheduled refreshes
    private(set) var lastCheckTime: Date?

    /// Last time a scheduled refresh was made
    private(set) var lastRefreshTime: Date?

    /// Count of scheduled refreshes made in the current session
    private(set) var autoRefreshCount: Int = 0

    /// Last error encountered (for debugging)
    private(set) var lastError: String?

    /// Scheduled notification date (for debugging/display)
    private(set) var scheduledNotificationDate: Date?

    /// Notification identifier for VTXO refresh reminders
    private let notificationIdentifier = "com.arke.vtxo.refresh.reminder"

    /// Inputs the server rejected as unusable, held back for 24 h so a
    /// wallet whose view has diverged from the server stops adding one
    /// Failed refresh row per launch (Refresh_Deduplication.md §9).
    /// Persisted device-locally; pruned to the spendable set on every check.
    private var rejectionBackoff: RefreshRejectionBackoff

    /// Ids this session scheduled, with the time. Guard C is the canonical
    /// "scheduled" signal, but on the phone (2026-11-29 export) a pass that ran
    /// two seconds after the previous one saw only one of its five pending
    /// refresh movements and re-scheduled the other four, which the server
    /// then replaced. Until Guard C has caught up, a recent scheduled refresh counts
    /// as scheduled here. In-session only; never a substitute for Guard C.
    private var recentlyScheduledAt: [String: Date] = [:]

    /// How long a recent scheduled refresh is honoured before Guard C alone decides.
    private let recentScheduleGrace: TimeInterval = 10 * 60

    /// A wallet event schedules a pass after this delay, replacing any pass
    /// already waiting, so the burst of movement events a scheduling pass
    /// itself produces collapses into one follow-up instead of one pass per
    /// event (the export showed ten passes in six seconds).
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
    }

    private func persistRejectionBackoff() {
        // Deletion runs `stop()` (resetManagerState) before
        // `clearUserDefaults()` removes the key; a check still mid-await
        // must not write the old wallet's verdicts back afterwards.
        guard isRunning else { return }
        rejectionBackoff.save(to: defaults, key: UserDefaults.refreshRejectedInputsKey)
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

    /// Start the service: one scheduling pass now, then one on every return to
    /// the foreground (`checkAndRescheduleAfterForeground`).
    func start() {
        guard !isRunning else {
            Self.logger.warning("Service already running")
            return
        }

        Self.logger.info("Starting service (schedules refreshes at launch and on foreground return)")
        isRunning = true

        Task {
            await checkAndRefreshVTXOs()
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
        recentlyScheduledAt = [:]
    }

    /// Manually trigger an immediate check (in addition to scheduled checks)
    func triggerImmediateCheck() {
        guard isRunning else {
            Self.logger.warning("Cannot trigger check - service not running")
            return
        }

        Self.logger.info("Manual check triggered")
        Task {
            await checkAndRefreshVTXOs()
        }
    }

    /// Schedule anything new and recompute the reminder when the app returns to
    /// the foreground. The reminder is a fixed time interval derived from an
    /// assumed block rate, so it drifts against the real chain while the app
    /// is away; recomputing from a fresh block height on every foreground
    /// return keeps that drift bounded to one background stretch.
    func checkAndRescheduleAfterForeground() async {
        guard isRunning else { return }
        Self.logger.info("Foreground return — scheduling new VTXOs and recomputing the refresh reminder")
        await checkAndRefreshVTXOs()
        await scheduleNextRefreshNotification()
    }

    /// Schedule whatever a wallet event just created: a received payment, a
    /// completed refresh or round (new VTXO ids), a Lightning claim. Without
    /// the hourly timer this is the only pass between launches, and a VTXO
    /// received while the app is open would otherwise stay unscheduled until
    /// the next foreground return (simulator run 2026-11-29). Cheap when
    /// there is nothing new: the pass reads and returns.
    /// Run the pass at once, without the event coalescing: the mailbox push
    /// that announces a completed server-run refresh arrives inside a ~30 s
    /// background window, and the new VTXO it produced must be scheduled
    /// before that window closes (Scheduled_Refresh.md §3.12). Any pass
    /// already waiting on the coalescing timer is folded into this one.
    func scheduleNowAfterPushWake() async {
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
        Self.logger.info("Mailbox push wake — scheduling new VTXOs now and recomputing the refresh reminder")
        await checkAndRefreshVTXOs()
        await scheduleNextRefreshNotification()
    }

    func scheduleAfterWalletEvent() async {
        guard isRunning else { return }
        pendingEventPass?.cancel()
        pendingEventPass = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(self.eventCoalescingDelay))
            guard !Task.isCancelled, self.isRunning else { return }
            Self.logger.info("Wallet event — scheduling new VTXOs and recomputing the refresh reminder")
            await self.checkAndRefreshVTXOs()
            await self.scheduleNextRefreshNotification()
        }
    }

    // MARK: - Candidate selection

    /// Everything both paths need to decide what to schedule, read in one pass.
    private struct Selection {
        /// Unscheduled VTXOs the service may submit (after Guard B, Guard C and
        /// the back-off).
        let candidates: [Vtxo]
        /// VTXOs the 24 h back-off holds.
        let heldBack: [Vtxo]
        /// Real VTXOs (at or above the floor) the server already holds a
        /// scheduled refresh for and that are not locked in an issued
        /// round: the plan may pull one into the next round to carry
        /// expired dust, replacing its participation (§3.11, rule 2).
        /// Empty when the locked-input read fails: a locked coin resubmitted
        /// would be refused as unusable and held back for a day.
        let hosts: [Vtxo]
        /// Guard C's set as read before any call, for the rejection classifier.
        let beingRefreshedIds: Set<String>
        /// How many spendable VTXOs bark reported, and how many of those the
        /// exit and in-flight guards removed, for the pass's log line.
        let spendableCount: Int
        let guardedOutCount: Int
        let currentBlockHeight: Int
        let freeRefreshBlocks: Int?
        /// The server's refresh fee table, for the dust pad's fee bound.
        let refreshFees: RefreshFeeStructure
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
    /// valve would re-schedule it every launch inside the threshold.
    ///
    /// - Parameter pruneBackoff: the launch/foreground check prunes verdicts
    ///   to the spendable set; the manual path and the reminder do not.
    /// - Returns: nil when the inputs are not available yet (logged).
    private func selectCandidates(pruneBackoff: Bool) async throws -> Selection? {
        // The block height goes through the async getter, which refetches
        // once the 60s cache has expired — the synchronous property returned
        // nil after that and skipped the check with "missing data".
        let fetchedBlockHeight = await walletManager?.getEstimatedBlockHeight() ?? nil
        guard let arkInfo = walletManager?.arkInfo,
              let feeSchedule = arkInfo.feeSchedule,
              let currentBlockHeight = fetchedBlockHeight else {
            let missingArkInfo = walletManager?.arkInfo == nil
            let missingFeeSchedule = walletManager?.arkInfo?.feeSchedule == nil
            let missingBlockHeight = fetchedBlockHeight == nil
            Self.logger.warning("Missing required data - arkInfo: \(missingArkInfo), feeSchedule: \(missingFeeSchedule), blockHeight: \(missingBlockHeight), skipping")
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
        let guardC = await walletManager?.vtxoIdsBeingRefreshed() ?? []
        // Recent scheduled refreshes count as scheduled until Guard C has them (see
        // `recentlyScheduledAt`); expired entries are dropped here.
        let cutoff = now().addingTimeInterval(-recentScheduleGrace)
        recentlyScheduledAt = recentlyScheduledAt.filter { $0.value > cutoff }
        let beingRefreshedIds = guardC.union(recentlyScheduledAt.keys)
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
        let guarded = RefreshExclusion.filter(
            allSpendable,
            exitingIds: exitingIds,
            beingRefreshedIds: beingRefreshedIds,
            currentBlockHeight: currentBlockHeight,
            valveEnabled: valveEnabled,
            thresholdBlocks: expiryThresholdBlocks
        )

        if guarded.count < allSpendable.count {
            let exiting = allSpendable.filter { exitingIds.contains($0.id) }.count
            Self.logger.info("\(allSpendable.count - guarded.count) of \(allSpendable.count) VTXO(s) already scheduled, in flight or exiting (\(exiting) in an exit, \(guardC.count) id(s) in Guard C from \(pendingRefreshMovements.count) pending refresh movement(s) and \(pendingRounds.count) pending round(s), \(self.recentlyScheduledAt.count) scheduled this session)")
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

        // Hosts for the dust pad: scheduled real coins that are not locked
        // in an issued round, not exiting, not held back, and **alone in
        // their scheduled refresh**. Resubmitting a coin replaces the whole
        // server participation it is in, siblings included (S3), and the
        // siblings would only be re-scheduled by a later pass — so only a
        // coin whose pending refresh movement has a single input may carry
        // dust (review 2026-11-30, F9). Never a coin that is also a
        // candidate (F8). Fail-closed on the locked-input read.
        let hosts: [Vtxo]
        do {
            let lockedIds = Set(try await wallet.pendingRoundInputVtxos().map(\.id))
            let aloneInTheirRefresh = Set(pendingRefreshMovements
                .filter { $0.inputVtxoIds.count == 1 }
                .flatMap { $0.inputVtxoIds })
            let candidateIds = Set(candidates.map(\.id))
            let floor = RefreshExclusion.minimumRefreshAmountSats
            hosts = allSpendable.filter { vtxo in
                vtxo.amountSats >= floor
                    && aloneInTheirRefresh.contains(vtxo.id)
                    && !candidateIds.contains(vtxo.id)
                    && !lockedIds.contains(vtxo.id)
                    && !exitingIds.contains(vtxo.id)
                    && !rejectionBackoff.shouldSkip(vtxo, currentBlockHeight: currentBlockHeight, now: now(), thresholdBlocks: expiryThresholdBlocks)
            }
        } catch {
            Self.logger.warning("Could not read locked round inputs; no scheduled coin will be used to carry dust this pass: \(error.localizedDescription)")
            hosts = []
        }

        return Selection(
            candidates: candidates,
            heldBack: heldBack,
            hosts: hosts,
            beingRefreshedIds: beingRefreshedIds,
            spendableCount: allSpendable.count,
            guardedOutCount: allSpendable.count - guarded.count,
            currentBlockHeight: currentBlockHeight,
            freeRefreshBlocks: feeSchedule.refresh.freeRefreshBlocks,
            refreshFees: feeSchedule.refresh,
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

    /// bark's own due set (`getVtxosToRefresh`): near expiry, exit depth,
    /// uneconomical to exit, dust. Fail-open to empty — a read error must
    /// not stop the scheduled refreshes, it only means nothing is forced into the
    /// next round.
    private func mustRefreshNowIds() async -> Set<String> {
        do {
            return Set(try await wallet.getVtxosToRefresh().map(\.id))
        } catch {
            Self.logger.warning("Could not read bark's due set; scheduling everything at its own height: \(error.localizedDescription)")
            return []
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

    // MARK: - Scheduled refresh

    private struct SubmissionResult {
        /// Round states returned by the calls that scheduled something.
        var rounds: [RoundState] = []
        /// Verdicts from `unusable_inputs` rejections, one per rejected call.
        var verdicts: [RefreshRejection.Verdict] = []
        /// Calls that reached bark (scheduled, no-op or rejected).
        var attempted = 0
        /// Sats left unscheduled because their group was under the floor.
        var belowFloorSats: UInt64 = 0
        /// First non-rejection error from a call. Later calls still run, so
        /// one failing height does not discard the scheduled refreshes made before it
        /// (review 2026-11-29, F5).
        var firstError: Swift.Error?

        var rejectedCount: Int {
            verdicts.reduce(0) { total, verdict in
                if case .rejected(let ids, _) = verdict { return total + ids.count }
                return total
            }
        }

        var sawInFlight: Bool {
            verdicts.contains { if case .inFlight = $0 { return true } else { return false } }
        }
    }

    /// Build the plan for the candidates: targets, bark's due set, and the
    /// dust folding of §3.11.
    private func makePlan(_ selection: Selection) async -> RefreshSchedule.Plan {
        let mustRefreshNow = await mustRefreshNowIds()
        let plan = RefreshSchedule.plan(
            selection.candidates.map(RefreshSchedule.Candidate.init),
            mustRefreshNow: mustRefreshNow,
            currentHeight: selection.currentBlockHeight,
            freeRefreshBlocks: selection.freeRefreshBlocks,
            expiryThresholdBlocks: selection.expiryThresholdBlocks,
            floorSats: RefreshExclusion.minimumRefreshAmountSats,
            hosts: selection.hosts.map(RefreshSchedule.Candidate.init),
            feeSatsNow: { candidate in
                // What refreshing this coin in the next round costs today;
                // the dust pad is only worth it when this is at most the
                // sats it rescues (§3.11).
                UInt64(max(0, selection.refreshFees.calculateFee(
                    amountSats: Int(candidate.amountSats),
                    blocksUntilExpiry: candidate.expiryHeight - selection.currentBlockHeight
                )))
            }
        )
        Self.logger.info("Scheduling pass: \(selection.candidates.count) unscheduled VTXO(s), \(plan.nextRound.count) for the next round, \(plan.scheduled.count) future height(s), \(plan.unscheduled.count) under the floor with no host, tip \(selection.currentBlockHeight), free window \(selection.freeRefreshBlocks.map { String($0) } ?? "none") blocks, threshold \(selection.expiryThresholdBlocks)")
        if let pad = plan.paddedWith {
            let smallCount = plan.nextRound.count - 1
            Self.logger.notice("Folding \(smallCount) small coin(s) into a next-round refresh of a \(pad.amountSats)-sat VTXO so they can move\(plan.padWasAlreadyScheduled ? ", replacing that coin's scheduled refresh" : "", privacy: .public) (Scheduled_Refresh.md §3.11)")
        }
        return plan
    }

    /// Make the calls for `plan`: one delegated refresh for the next-round
    /// set, one scheduled refresh per distinct height. The plan already
    /// keeps every call at or above bark's dust floor (D1–D3); the check
    /// here is a last guard. A rejection on one call does not stop the
    /// others; any other error is recorded and the remaining calls still run.
    private func schedule(
        _ plan: RefreshSchedule.Plan,
        beingRefreshedBefore: Set<String>
    ) async throws -> SubmissionResult {
        var result = SubmissionResult()
        let floor = RefreshExclusion.minimumRefreshAmountSats

        var calls: [(target: RefreshSchedule.Target, vtxos: [RefreshSchedule.Candidate])] = []
        if !plan.nextRound.isEmpty {
            calls.append((.nextRound, plan.nextRound))
        }
        for height in plan.scheduled.keys.sorted() {
            if let vtxos = plan.scheduled[height] {
                calls.append((.height(height), vtxos))
            }
        }

        for call in calls {
            let total = call.vtxos.reduce(UInt64(0)) { $0 + $1.amountSats }
            guard total >= floor else {
                Self.logger.debug("Skipping a \(call.vtxos.count)-VTXO group totalling \(total) sats: below the \(floor)-sat floor")
                result.belowFloorSats += total
                continue
            }
            let vtxoIds = call.vtxos.map(\.id)
            result.attempted += 1

            do {
                let roundState: RoundState?
                switch call.target {
                case .nextRound:
                    Self.logger.info("Scheduled refresh \(vtxoIds.count) VTXO(s) (\(total) sats) for the next round")
                    roundState = try await wallet.refreshVtxosDelegated(vtxoIds: vtxoIds)
                case .height(let height):
                    Self.logger.info("Scheduled refresh \(vtxoIds.count) VTXO(s) (\(total) sats) for block \(height)")
                    roundState = try await wallet.refreshVtxosScheduled(vtxoIds: vtxoIds, scheduledHeight: UInt32(height))
                }
                if let roundState {
                    result.rounds.append(roundState)
                    let scheduledAt = now()
                    for id in vtxoIds {
                        recentlyScheduledAt[id] = scheduledAt
                    }
                    Self.logger.notice("📅 Refresh scheduled: \(vtxoIds.count) VTXO(s), round state \(roundState.id), height \(roundState.scheduledHeight.map { String($0) } ?? "next round", privacy: .public)")
                } else {
                    Self.logger.info("bark made no scheduled refresh for \(vtxoIds.count) VTXO(s) (nothing to refresh)")
                }
            } catch {
                // bark writes the Pending refresh movement before the server
                // call (F1/C6), so a throw can leave a movement behind.
                // Refetch before classifying or propagating.
                await walletManager?.refreshAfterVTXOChange()

                if isUnusableInputsRejection(error) {
                    let verdict = await handleUnusableInputs(
                        requested: vtxoIds,
                        beingRefreshedBefore: beingRefreshedBefore,
                        error: error
                    )
                    result.verdicts.append(verdict)
                    continue
                }
                Self.logger.error("Scheduled refresh call failed for \(vtxoIds.count) VTXO(s): \(error.localizedDescription)")
                if result.firstError == nil {
                    result.firstError = error
                }
            }
        }
        return result
    }

    // MARK: - The launch / foreground pass

    /// Schedule every unscheduled VTXO (`Features/Scheduled_Refresh.md` §3.1).
    private func checkAndRefreshVTXOs() async {
        // Prevent overlapping checks
        guard !isChecking else {
            Self.logger.debug("Check already in progress, skipping")
            return
        }

        isChecking = true
        defer { isChecking = false }

        let startTime = Date()
        Self.logger.debug("Starting scheduling pass at \(startTime)")

        do {
            // No data, no pass: `lastCheckTime` stays nil so the card keeps
            // its "scheduled refresh" state instead of offering a tap that cannot
            // schedule either (review F7).
            guard let selection = try await selectCandidates(pruneBackoff: true) else {
                return
            }

            if selection.candidates.isEmpty {
                Self.logger.info("Nothing to schedule: \(selection.spendableCount) spendable VTXO(s), \(selection.guardedOutCount) scheduled/in flight/exiting, \(selection.heldBack.count) held back")
                lastCheckTime = Date()
                lastError = nil
                return
            }

            let plan = await makePlan(selection)
            if plan.isEmpty {
                Self.logger.info("Nothing to schedule: \(plan.unscheduled.count) VTXO(s) totalling \(plan.unscheduledSats) sats are under the floor with no real VTXO to fold them into")
                lastCheckTime = Date()
                lastError = nil
                return
            }

            let result = try await schedule(plan, beingRefreshedBefore: selection.beingRefreshedIds)

            if result.attempted > 0 {
                // The exclusions are derived from transaction state, so the
                // next read must see whatever this wrote.
                await walletManager?.refreshAfterVTXOChange()
            }

            lastCheckTime = Date()
            if !result.rounds.isEmpty {
                lastRefreshTime = Date()
                autoRefreshCount += result.rounds.count
            }
            if let error = result.firstError {
                lastError = error.localizedDescription
            } else if result.rejectedCount > 0 {
                lastError = "Server rejected \(result.rejectedCount) VTXO(s) as unusable; held back for 24h"
            } else {
                lastError = nil
            }

            let duration = Date().timeIntervalSince(startTime)
            Self.logger.info("Scheduling pass completed in \(String(format: "%.2f", duration))s: \(result.rounds.count) scheduled refresh(s) made (session total \(self.autoRefreshCount))")

        } catch {
            // Log error but don't stop the service. No refetch here — the
            // scheduled refresh calls do their own; everything else in this method is
            // read-only, so there are no writes to republish.
            let errorMessage = error.localizedDescription
            Self.logger.error("Error during scheduling pass: \(errorMessage)")
            lastError = errorMessage
            lastCheckTime = Date()
        }
    }

    // MARK: - Manual Refresh (for UI triggers)

    /// Schedule the unscheduled VTXOs now (the balance card's "Refresh now"). Same
    /// selection and policy as the launch pass; the only difference is that
    /// the caller learns what happened.
    ///
    /// - Returns: What actually happened, so the caller can avoid reporting
    ///   success for a no-op (`ManualRefreshOutcome`).
    func refreshManually() async throws -> ManualRefreshOutcome {
        Self.logger.info("Manual refresh requested")

        // Same gate as the auto check: interleaving would let each path read
        // a pre-exclusion snapshot of the other's work. If a check is mid-run
        // it covers the same VTXOs, so skipping is safe.
        guard !isChecking else {
            Self.logger.info("Refresh check already in progress — manual request skipped")
            return .alreadyInProgress
        }
        isChecking = true
        defer { isChecking = false }

        // No prune here: the auto check prunes on every launch. Missing data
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

        // Same plan as the auto path, dust folding included (§3.11). Only a
        // wallet whose whole balance is under bark's dust floor ends up with
        // nothing to submit; say so rather than surfacing bark's error as
        // "Refresh Failed" (§10, D1–D3).
        let plan = await makePlan(selection)
        if plan.isEmpty {
            Self.logger.info("Manual refresh: \(plan.unscheduledSats) sats of small coins and no real VTXO to fold them into — not submitting")
            return .belowMinimum(totalSats: plan.unscheduledSats)
        }

        let result = try await schedule(plan, beingRefreshedBefore: selection.beingRefreshedIds)

        // Refetch on both no-op and success — the exclusions are derived from
        // transaction state, so the next read must see whatever this wrote.
        await walletManager?.refreshAfterVTXOChange()

        if let first = result.rounds.first {
            lastRefreshTime = Date()
            autoRefreshCount += result.rounds.count
            Self.logger.info("Manual refresh: \(result.rounds.count) scheduled refresh(s) made")
            return .scheduled(first)
        }
        if let error = result.firstError {
            throw error
        }
        if result.rejectedCount > 0 {
            return .rejectedByServer
        }
        if result.sawInFlight {
            return .alreadyIssuedByServer
        }
        if result.attempted == 0 && result.belowFloorSats > 0 {
            return .belowMinimum(totalSats: result.belowFloorSats)
        }
        Self.logger.info("Manual refresh: nothing was scheduled")
        return .nothingToDo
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

    /// Schedule the local reminder that is the floor under the scheduled
    /// refreshes (`Features/Scheduled_Refresh.md` §3.7): for schedulable
    /// coins a pass left unscheduled, a day after their height, naming the
    /// amount; and, for a wallet whose coins are all scheduled, before the
    /// output of a server-run refresh becomes due. Whichever is earlier.
    func scheduleNextRefreshNotification() async {
        do {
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
            // 1. Coins a pass could schedule but has not (a failed or
            //    offline pass): at their scheduled height plus grace. Coins
            //    the plan cannot place (dust with nothing to fold into)
            //    would nag forever and are left out.
            // 2. A scheduled refresh the server will run with the app closed
            //    produces a new VTXO the app has never seen and cannot
            //    schedule until the next open. A wallet that is never
            //    reopened is protected for one lifetime only, so remind
            //    shortly before that new coin becomes due: the scheduled
            //    height plus a lifetime minus the threshold, less grace
            //    (review 2026-11-30, gap 1).
            let plan = await makePlan(selection)
            let unscheduled = plan.submittable
            let unscheduledSats = plan.submittableSats

            let blocksUntilUnscheduledReminder: Int? = unscheduled.isEmpty ? nil : (unscheduled.map { vtxo -> Int in
                switch RefreshSchedule.target(
                    expiryHeight: vtxo.expiryHeight,
                    currentHeight: selection.currentBlockHeight,
                    freeRefreshBlocks: selection.freeRefreshBlocks,
                    expiryThresholdBlocks: selection.expiryThresholdBlocks
                ) {
                case .nextRound:
                    return 0
                case .height(let height):
                    return height - selection.currentBlockHeight
                }
            }.min() ?? 0) + reminderGraceBlocks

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

            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationIdentifier])
            scheduledNotificationDate = nil

            let renewalIsFirst: Bool
            let blocksUntilReminder: Int
            switch (blocksUntilUnscheduledReminder, blocksUntilRenewalReminder) {
            case (nil, nil):
                Self.logger.debug("No schedulable unscheduled VTXO (\(plan.unscheduled.count) under the floor, \(selection.heldBack.count) held back) and no scheduled refresh to renew after - no reminder needed")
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
                Self.logger.warning("Notifications not authorized (status: \(authStatus.rawValue)) — reminder not scheduled")
                return
            }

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

    /// Cancel any pending refresh notifications
    func cancelScheduledNotification() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationIdentifier])
        scheduledNotificationDate = nil
        Self.logger.debug("Cancelled scheduled notification")
    }

    // MARK: - Debug Info

    /// Get human-readable status for debugging/display
    var statusDescription: String {
        var parts: [String] = []

        parts.append("Running: \(isRunning)")

        if let lastCheck = lastCheckTime {
            let elapsed = Date().timeIntervalSince(lastCheck)
            parts.append("Last check: \(String(format: "%.0f", elapsed))s ago")
        } else {
            parts.append("Last check: Never")
        }

        if let lastRefresh = lastRefreshTime {
            let elapsed = Date().timeIntervalSince(lastRefresh)
            parts.append("Last scheduled refresh: \(String(format: "%.0f", elapsed))s ago")
        }

        parts.append("Session scheduled refreshes: \(autoRefreshCount)")

        if let error = lastError {
            parts.append("Last error: \(error)")
        }

        return parts.joined(separator: " | ")
    }
}
