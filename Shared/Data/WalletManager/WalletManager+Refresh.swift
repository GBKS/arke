//
//  WalletManager+Refresh.swift
//  Arké
//
//  Selective refresh operations
//  Convenience methods for refreshing individual wallet components
//  For full refresh, use refresh() from the main WalletManager file
//

import Foundation
import Bark
import OSLog

extension WalletManager {
    
    // MARK: - Server Connection
    
    /// Refresh connection to the Ark server (bark `reconnect_server`: a new
    /// connection plus the server check; the old one stays on failure).
    /// - Returns: whether the server round-trip succeeded. Callers must use
    ///   this rather than `error == nil`: a failure sets `error`, but success
    ///   leaves a stale error from an earlier step in place.
    @discardableResult
    func refreshServer() async -> Bool {
        guard let wallet = wallet else {
            Self.logger.warning("Cannot refresh server: wallet not initialized")
            return false
        }

        do {
            try await wallet.reconnectServer()
            return true
        } catch {
            Self.logger.error("Failed to refresh server: \(error)")
            self.error = "Failed to refresh server connection: \(error.localizedDescription)"
            return false
        }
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
