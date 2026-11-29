//
//  BackgroundTaskCoordinator.swift
//  Arké
//
//  Created by Christoph on 7/27/26.
//

#if os(iOS)
import Foundation
import BackgroundTasks
import OSLog

/// Owns the app's BGTaskScheduler plumbing: identifier registration, wake
/// handling, and (re)scheduling. All background wake sources funnel through
/// here so services keep owning "what" while this coordinator owns "when"
/// (Background_Execution.md, Architecture).
///
/// Phase 1 scope: the `cash.arke.refresh` BGAppRefreshTask runs the relay
/// auth refresh (Docs/Archive/Implementations/RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md) and always
/// reschedules itself — the wake/timing lines double as field data for how
/// often iOS grants us background time. `cash.arke.maintenance`
/// (BGProcessingTask) is declared in Info.plist but gets no handler until
/// exit progression moves here (Phase 4).
final class BackgroundTaskCoordinator: Sendable {

    // MARK: - Logging

    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "BackgroundTask")

    // MARK: - Identifiers

    /// Short passes (relay auth, delegated refresh kickoff, lightning claim
    /// check). Must match Info.plist's BGTaskSchedulerPermittedIdentifiers.
    static let refreshTaskIdentifier = "cash.arke.refresh"

    /// Heavy passes (exit progression/claim, full sync) — declared in
    /// Info.plist now so Phase 4 needs no plist change; no handler yet.
    static let maintenanceTaskIdentifier = "cash.arke.maintenance"

    static let shared = BackgroundTaskCoordinator()

    private init() {}

    /// The wallet manager a background pass runs against: the process-wide
    /// runtime, built here on a cold background launch and inside an
    /// assertion, since building it opens the store and a suspension
    /// mid-build is a 0xdead10cc kill (Launch_Init_Deferral.md §2.3).
    ///
    /// Nil when the window closed before the build could start: a cancelled
    /// `Task` keeps running its body, so without this check an expired
    /// BGTask (or a timed-out wake push) whose main-actor hop landed late
    /// would open the store with no window at all, only the best-effort
    /// assertion (adversarial pass 2026-11-25, F1). An already-built runtime
    /// is returned regardless; nothing is opened by returning it.
    @MainActor
    private static func walletManager(for reason: AppRuntime.Reason) async -> WalletManager? {
        if let current = AppRuntime.current {
            return current.walletManager
        }
        guard !Task.isCancelled else {
            Self.logger.warning("⏳ Window closed before the app runtime was built (\(reason.rawValue, privacy: .public)) — not building it outside a window")
            return nil
        }
        return await withBackgroundActivityAssertion("app-runtime-build") {
            AppRuntime.obtain(reason: reason).walletManager
        }
    }

    // MARK: - Registration

    /// Registers the launch handlers. Must be called before
    /// `application(_:didFinishLaunchingWithOptions:)` returns — the API
    /// silently ignores later registrations.
    func registerTasks() {
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.refreshTaskIdentifier,
            using: nil
        ) { task in
            // The scheduler invokes this on a background queue; BGTask
            // bookkeeping happens there, wallet work (later phases) hops to
            // the main actor.
            guard let refreshTask = task as? BGAppRefreshTask else {
                Self.logger.error("❌ \(Self.refreshTaskIdentifier) launched with unexpected task type \(type(of: task))")
                task.setTaskCompleted(success: false)
                return
            }
            Self.shared.handleRefreshTask(refreshTask)
        }

        if registered {
            Self.logger.info("✅ Registered BGTask handler for \(Self.refreshTaskIdentifier)")
        } else {
            Self.logger.error("❌ Failed to register BGTask handler for \(Self.refreshTaskIdentifier) — identifier missing from Info.plist or registered after launch")
        }
    }

    // MARK: - Refresh Task Handling

    private func handleRefreshTask(_ task: BGAppRefreshTask) {
        // Per-wake-source field data line (Background_Execution.md, Phase 1)
        Self.logger.notice("⏰ Woke via BGAppRefreshTask (\(Self.refreshTaskIdentifier, privacy: .public))")

        // Chain-preserving reschedule before any work — a crashed or expired
        // run must never end the wake cycle. Replaced with the accurate
        // deadline below once the pass finishes (submit = replace semantics).
        scheduleRefresh()

        let started = Date()
        let work = Task { @MainActor () -> RelayAuthRefreshOutcome in
            guard let manager = await Self.walletManager(for: .backgroundTask) else {
                return .failed
            }
            return await manager.refreshRelayAuthInBackground(trigger: .backgroundTask)
        }

        // Cancel cleanly if iOS revokes the window mid-request; cancellation
        // propagates into URLSession, and the awaiting completion block below
        // still runs and reports + reschedules. Single owner of
        // setTaskCompleted: the completion block, never this handler.
        task.expirationHandler = {
            Self.logger.warning("⏳ BGAppRefreshTask expired — cancelling in-flight relay auth refresh")
            work.cancel()
        }

        Task {
            let outcome = await work.value

            // Re-submit with the real deadline now that registration state is
            // fresh (registerDevice's success path also submits — a harmless
            // double-replace with the same date)
            if let deadline = await MainActor.run(body: { AppRuntime.current?.walletManager.relayAuthRenewalDate }) {
                self.scheduleRefresh(earliestBeginDate: deadline)
            }

            // Pass-complete field data line (Background_Execution.md, Phase 1)
            let elapsed = String(format: "%.2f", Date().timeIntervalSince(started))
            Self.logger.notice("✅ BGAppRefreshTask relay auth pass complete (outcome: \(String(describing: outcome), privacy: .public), \(elapsed, privacy: .public)s)")
            BackgroundEventJournal.record(
                .bgTaskWake,
                outcome: String(describing: outcome),
                elapsedMs: Int(Date().timeIntervalSince(started) * 1000)
            )
            task.setTaskCompleted(success: outcome != .failed)
        }
    }

    // MARK: - Auth Wake Push Handling

    /// Entry point for the relay's `mailbox_auth_refresh` silent push
    /// (Docs/Features/Background_Execution.md, "Auth wake push"): runs the same relay auth pass as the BGTask
    /// and reports the outcome for the fetch completion handler. This path has
    /// no BGTask `expirationHandler`, so a timeout just inside the ~30s push
    /// window cancels in-flight work instead; the completion is still called
    /// exactly once, by the awaiting block.
    func handleAuthWakePush(
        payloadMailboxId: String?,
        completion: @escaping @Sendable (RelayAuthRefreshOutcome) -> Void
    ) {
        // Per-wake-source field data line (Background_Execution.md, Phase 1)
        Self.logger.notice("⏰ Woke via mailbox_auth_refresh push")

        let started = Date()
        let work = Task { @MainActor () -> RelayAuthRefreshOutcome in
            guard let manager = await Self.walletManager(for: .wakePush) else {
                return .failed
            }
            return await manager.refreshRelayAuthInBackground(
                expectedMailboxId: payloadMailboxId,
                trigger: .wakePush
            )
        }

        // Cancellation propagates into URLSession; the awaiting block below
        // still runs and reports .failed
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard !Task.isCancelled else { return }
            Self.logger.warning("⏳ mailbox_auth_refresh pass ran long — cancelling in-flight work")
            work.cancel()
        }

        Task {
            let outcome = await work.value
            timeout.cancel()

            // Pass-complete field data line (Background_Execution.md, Phase 1)
            let elapsed = String(format: "%.2f", Date().timeIntervalSince(started))
            Self.logger.notice("✅ mailbox_auth_refresh pass complete (outcome: \(String(describing: outcome), privacy: .public), \(elapsed, privacy: .public)s)")
            BackgroundEventJournal.record(
                .wakePush,
                outcome: String(describing: outcome),
                elapsedMs: Int(Date().timeIntervalSince(started) * 1000)
            )
            completion(outcome)
        }
    }

    // MARK: - Scheduling

    /// Submits (replacing any pending request — one per identifier) the next
    /// app-refresh wake. Pass nil to let iOS pick the time entirely from its
    /// own budget; later phases pass a computed deadline (auth expiry, next
    /// refresh blockheight).
    func scheduleRefresh(earliestBeginDate: Date? = nil) {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = earliestBeginDate

        do {
            try BGTaskScheduler.shared.submit(request)
            let when = earliestBeginDate.map { "\($0)" } ?? "at scheduler's discretion"
            Self.logger.info("📅 Scheduled \(Self.refreshTaskIdentifier) (earliest: \(when, privacy: .public))")
            // Requested-at vs the next bgTaskWake row is the per-device
            // BGTask-grant picture (Background_Activity_Journal.md).
            // Local-time ISO (offset included) so the row reads without a
            // UTC conversion.
            let journalFormatter = ISO8601DateFormatter()
            journalFormatter.timeZone = .current
            BackgroundEventJournal.record(
                .bgTaskScheduled,
                detail: earliestBeginDate.map { journalFormatter.string(from: $0) } ?? "discretion"
            )
        } catch BGTaskScheduler.Error.unavailable {
            // Expected on simulator and for app extensions — not an error in
            // the field
            Self.logger.info("ℹ️ BGTaskScheduler unavailable (simulator?) — refresh not scheduled")
        } catch {
            Self.logger.error("❌ Failed to schedule \(Self.refreshTaskIdentifier): \(error)")
        }
    }

    /// For the X-Ray background activity header: whether a refresh request is
    /// currently pending with the scheduler, and its requested earliest date
    /// (nil = at the scheduler's discretion).
    func pendingRefreshRequest() async -> (isPending: Bool, earliest: Date?) {
        await withCheckedContinuation { continuation in
            BGTaskScheduler.shared.getPendingTaskRequests { requests in
                let request = requests.first { $0.identifier == Self.refreshTaskIdentifier }
                continuation.resume(returning: (request != nil, request?.earliestBeginDate))
            }
        }
    }

    /// Cancels any pending refresh request (e.g. on wallet deletion).
    func cancelRefresh() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskIdentifier)
        Self.logger.info("🗑️ Cancelled pending \(Self.refreshTaskIdentifier) request")
    }
}
#endif
