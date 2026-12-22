//
//  WalletManager+Refresh.swift
//  Arké
//
//  Selective refresh operations
//  Convenience methods for refreshing individual wallet components
//  For full refresh, use refresh() from the main WalletManager file
//

import Foundation
import ArkeUI
import Bark
import OSLog

extension WalletManager {
    
    // MARK: - Server Connection
    
    /// Refresh connection to the Ark server (bark `reconnect_server`: a new
    /// connection plus the server check; the old one stays on failure).
    /// Waits `handshakeWaitLimit` at most. An attempt that lands after that
    /// still replaces bark's connection, so it is published as connected.
    /// - Returns: whether the server round-trip succeeded. Callers must use
    ///   this rather than `error == nil`: a failure sets `error`, but success
    ///   leaves a stale error from an earlier step in place.
    @discardableResult
    func refreshServer() async -> Bool {
        guard let wallet = wallet else {
            Self.logger.warning("Cannot refresh server: wallet not initialized")
            return false
        }

        let generation = closeGeneration
        let result = await waitForServer(upTo: Self.handshakeWaitLimit) { () -> Result<Void, any Swift.Error> in
            do {
                try await wallet.reconnectServer()
                return .success(())
            } catch {
                return .failure(error)
            }
        } onLate: { result in
            guard case .success = result, !self.walletClosed(since: generation) else { return }
            // No refresh from here: on a slow network that would dial, give
            // up and land late again, in a loop
            Self.logger.notice("🔁 [Reconnect] A handshake landed after the app stopped waiting for it")
            self.lateHandshakes += 1
            self.dialFailureBesidePass = nil
            self.lastHandshakeAt = .now
            self.processStateService?.updateConnectionStatus(connected: true)
        }

        switch result {
        case .success:
            lastHandshakeAt = .now
            return true
        case .failure(let error):
            Self.logger.error("Failed to refresh server: \(error)")
            self.error = "Failed to refresh server connection: \(error.localizedDescription)"
            return false
        case nil:
            Self.logger.error("⏱️ [Refresh] No answer from the server within the limit")
            self.error = String(localized: "connection_error_server_no_answer", defaultValue: "The server didn’t answer in time.")
            return false
        }
    }

    /// Step 2a's Ark sync, with a limit on the wait. One that ends later
    /// publishes what it brought in by itself. It holds its own background
    /// assertion, because it writes bark's database after the pass has ended.
    /// - Parameter hasSyncedBefore: a wallet that never has gets much longer;
    ///   the stored flag is only set at the end of the first pass
    /// - Returns: whether the sync finished in time
    func syncArkForRefresh(handshakeSucceeded: Bool, hasSyncedBefore: Bool? = nil) async -> Bool {
        let generation = closeGeneration
        let finished = await waitForServer(upTo: Self.arkSyncWaitLimit(
            handshakeSucceeded: handshakeSucceeded,
            hasSyncedBefore: hasSyncedBefore ?? hasEverSyncedSuccessfully
        )) { () -> Bool in
            do {
                try await withBackgroundActivityAssertion("ark-sync") {
                    try await self.syncArk()
                }
                // Not a server signal: bark's sync swallows its own errors
                Self.logger.info("✅ [Refresh] Ark wallet state synced successfully")
            } catch {
                Self.logger.warning("⚠️ [Refresh] Ark sync failed: \(error)")
            }
            return true
        } onLate: { _ in
            guard !self.walletClosed(since: generation) else { return }
            Self.logger.notice("🔄 [Refresh] An Ark sync ended after the app stopped waiting for it, publishing")
            await self.refreshAfterVTXOChange()
        }
        if finished == nil {
            Self.logger.warning("⏱️ [Refresh] Ark sync still running at the limit, continuing with the local reads")
        }
        return finished ?? false
    }

    /// Reads movements and the Ark balance from bark's database and publishes
    /// them, without the onchain wallet. Not purely local: bark's balance asks
    /// Esplora for the chain tip when its cache is stale, so a silent Esplora
    /// can hold this up (`Features/Offline_Experience.md` §2.3).
    func publishArkData() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await self.transactionService?.refreshTransactionsAfterWrite()
            }
            group.addTask {
                await self.balanceService?.refreshArkBalance()
            }
        }
        // Republish the unified stored merge too, so `WalletManager.transactions`
        // readers (Guard C, `hasActiveRefresh`, the desktop list) do not lag
        // the SwiftData rows by the whole onchain sync. Local merge, no FFI.
        await unifiedTransactionService?.mergeTransactions()
    }

    /// For a screen that opens and wants current balances. Nothing while the
    /// wallet is loading: that pass publishes to the screen anyway, and a second
    /// onchain sync beside it holds the wallet lock and delays its balance
    /// (phone export 2026-12-22, `Features/Onchain_Refresh_Time.md` §5)
    func refreshUnlessLoading() async {
        guard !isReadOnlyMode, isInitialized, !isLoadingWalletData else { return }
        await refresh()
    }

    /// For a pull: moves pending rounds along first, so the refresh shows the
    /// result, but never lets them hold it up. Not while disconnected: the
    /// pull is then about the connection
    func progressPendingRoundsBeforeRefresh() async {
        guard !isReadOnlyMode, isInitialized, connectionStatus.isConnected else { return }
        _ = await waitForServer(upTo: Self.roundProgressWaitLimit) {
            try? await self.progressPendingRounds()
        } onLate: { _ in }
    }

    /// Waits between handshake attempts on the first refresh after an open
    static let openHandshakeRetryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(2), .seconds(2)]
    /// No attempt starts later than this after the first one, so one that
    /// hangs up to `handshakeWaitLimit` is not repeated.
    static let openHandshakeRetryBudget: Duration = .seconds(8)

    /// `refreshServer()` with bounded retries, for a wallet open whose first
    /// dial can fail before the network is up. Leaves `error` as the last
    /// attempt set it, cleared only if a retry made up for a failure.
    func refreshServerAfterOpen() async -> Bool {
        let generation = closeGeneration
        var sawFailure = false
        let clock = ContinuousClock()
        let start = clock.now
        let succeeded = await Self.attempt(
            retryDelays: Self.openHandshakeRetryDelays,
            budget: Self.openHandshakeRetryBudget,
            elapsed: { clock.now - start }
        ) {
            // A demotion or deletion during a wait closes the wallet; stop dialling
            guard !walletClosed(since: generation) else { return nil }
            let connected = await refreshServer()
            if !connected { sawFailure = true }
            return connected
        }
        if succeeded && sawFailure { error = nil }
        return succeeded
    }

    /// Whether the wallet was demoted, unlinked or deleted since `generation`
    /// was read. Not `!isInitialized`: a headless relay open is never
    /// initialized, and a mailbox push after it still has to sync.
    func walletClosed(since generation: Int) -> Bool {
        closeGeneration != generation || isReadOnlyMode || isDeletionInProgress
    }

    /// Runs `operation` once, then again after each delay until it succeeds
    /// or the next attempt would start past `budget`. A nil result or a
    /// cancelled wait ends the attempts.
    static func attempt(
        retryDelays: [Duration],
        budget: Duration,
        elapsed: () -> Duration,
        operation: () async -> Bool?
    ) async -> Bool {
        guard let first = await operation() else { return false }
        if first { return true }
        for delay in retryDelays {
            guard elapsed() + delay <= budget else { return false }
            do { try await Task.sleep(for: delay) } catch { return false }
            guard let result = await operation() else { return false }
            if result { return true }
        }
        return false
    }

    /// Restart bark's daemon on a fresh server connection after the app
    /// returns to the foreground (bark 0.9.1 `wake_daemon`): the mailbox and
    /// round streams may have died while the app was suspended, and the
    /// daemon's own keepalive takes over a minute to notice. Non-fatal; the
    /// launch path starts the daemon with `runDaemon` and does not call this.
    func wakeDaemonAfterForeground() async {
        // Same gate as `performRefresh`: a read-only device has no bark
        // handle, and a wallet still opening gets its daemon from the launch
        // path (review 2026-12-11, F4). Teardown resets `isInitialized`
        // before it stops the daemon, so no wake lands during a stop.
        guard !isReadOnlyMode else { return }
        guard let wallet = wallet, isInitialized,
              (wallet as? BarkWalletFFI)?.isWalletOpen ?? true else {
            Self.logger.notice("⏭️ [Daemon] Foreground wake skipped — wallet not open")
            return
        }
        do {
            try await wallet.wakeDaemon()
        } catch {
            Self.logger.warning("⚠️ Could not wake the wallet daemon on foreground: \(error.localizedDescription)")
        }
    }
    
    // MARK: - Balance Refresh
    
    /// Refresh only Ark balance without updating other wallet data
    func refreshArkBalance() async {
        await balanceService?.refreshArkBalance()
        // Update local error state if balance service encountered an error
        if let balanceError = balanceService?.error {
            self.error = balanceError
        }
    }
    
    /// Refresh only onchain balance without updating other wallet data
    func refreshOnchainBalance() async {
        await balanceService?.refreshOnchainBalance()
        // Update local error state if balance service encountered an error
        if let balanceError = balanceService?.error {
            self.error = balanceError
        }
    }
    
    // MARK: - Address Management
    
    /// Load wallet addresses from the wallet
    func loadAddresses() async {
        await addressService?.loadAddresses()
        // Update local error state if address service encountered an error
        if let addressError = addressService?.error {
            self.error = addressError
        }
    }
    
    /// Generate a new address
    func generateNewAddress(type: AddressType, strategy: AddressGenerationStrategy = .userRequested) async throws -> PersistentAddress {
        guard let addressService = addressService else {
            throw BarkErrorArke.commandFailed("Address service not available")
        }
        return try await addressService.generateNewAddress(type: type, strategy: strategy)
    }
    
    // MARK: - Block Height Estimation
    
    /// Get estimated block height using cached data and ark info
    /// Automatically fetches missing data if needed
    func getEstimatedBlockHeight() async -> Int? {
        // Ensure we have both cached block height and ark info
        if cacheManager.blockHeight.value == nil {
            do {
                _ = try await getLatestBlockHeight()
            } catch {
                Self.logger.warning("Failed to fetch block height for estimation: \(error)")
            }
        }
        
        // Cache ArkInfo if needed using balance service
        if cacheManager.arkInfo.value == nil {
            await balanceService?.cacheArkInfoIfNeeded()
        }
        
        return cacheManager.getEstimatedBlockHeight()
    }
    
    // MARK: - Event-Driven Refresh
    
    /// Refresh balances and transactions after VTXOs change
    /// Called whenever the VTXO set changes (send/receive/refresh/exit/claim/round completion)
    /// Also reschedules VTXO refresh notifications based on the new VTXO set
    func refreshAfterVTXOChange() async {
        // Under one task assertion: the balance persist and the movement
        // upsert below save SwiftData rows, and this runs after a send,
        // a round or an exit step finishes, which is exactly when a user
        // swipes away (0xdead10cc; adversarial pass 2026-12-19 on the
        // writer-audit remedies, `Features/Background_Execution.md` §4).
        await withBackgroundActivityAssertion("vtxo-change-refresh") {
            await balanceService?.refreshAfterTransaction()

            // Read-your-own-writes: the plain `refreshTransactions()` joins an
            // in-flight fetch, which may have read bark before our write landed
            // (`WalletNotificationService` and `performRefresh()` both start one).
            await transactionService?.refreshTransactionsAfterWrite()

            // Republish into the unified list. `transactionService` is the Ark-only
            // service; `WalletManager.transactions` reads
            // `unifiedTransactionService.allTransactions`, which is a *stored*
            // merge — without this, every reader keeps seeing the pre-change list
            // until an unrelated full `refresh()` happens to run. That staleness
            // made `hasActiveRefresh` and `vtxoIdsBeingRefreshed()` blind to a
            // refresh this app just scheduled, which is Guard C's primary signal
            // (Refresh_Deduplication.md §3.2). Local merge only — no extra FFI.
            await unifiedTransactionService?.mergeTransactions()

            transactionVersion += 1

            // Reschedule VTXO refresh notification based on new VTXO set
            await vtxoRefreshService?.scheduleNextRefreshNotification()
        }
    }
    
    /// Refresh all balances when notification channel is lagging
    /// Called by WalletNotificationService
    func refreshBalances() async {
        // A read-only device has no wallet session to query — its balances are
        // CloudKit-synced rows, so re-read those instead.
        if isReadOnlyMode {
            readOnlyBalanceService?.refreshBalances()
            return
        }

        await balanceService?.refreshBalances()
    }
}
