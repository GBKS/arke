//
//  WalletManager+Operations.swift
//  Arké
//
//  Core wallet operations
//  Send, receive, board, exit, VTXO management, and round operations
//  Most operations delegate to WalletOperationsService or directly to the wallet
//

import Foundation
import ArkeUI
import Bark
import OSLog

extension WalletManager {
    
    // MARK: - Send/Receive/Board Operations
    
    func send(to address: String, amount: Int) async throws -> String {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.send(to: address, amount: amount)
    }

    /// Whether bark can deliver an out-of-round payment to `address`: same
    /// server, network and VTXO policy. `nil` means unknown and must never
    /// block: no open wallet, no warm server connection, or an address bark
    /// cannot parse, which the send itself reports.
    ///
    /// The warm-connection gate is bark's own `arkInfo()`, a read of the
    /// server cell with no network call (bark 0.8.0 `Wallet::ark_info`).
    /// It matters because bark-ffi folds "no server connection" into plain
    /// `false`, and because the validation itself connects lazily, so asking
    /// on a cold cell would both misreport and block on a connect. The
    /// app's connection flags are not usable here: `isArkServerReachable`
    /// is optimistic before the first sync and `connectionStatus.isConnected`
    /// turns true after a sync that cannot fail (review finding, 2026-11-04).
    /// `Features/Foreign_Server_Ark_Address.md`.
    func canPayArkAddress(_ address: String) async -> Bool? {
        guard let wallet else { return nil }
        guard (try? await wallet.getArkInfo()) != nil else {
            Self.logger.debug("Ark address reachability unknown: no warm server connection")
            return nil
        }
        do {
            return try await wallet.validateArkoorAddress(address: address)
        } catch {
            Self.logger.warning("Ark address reachability unknown: \(error.localizedDescription)")
            return nil
        }
    }

    func sendOnchain(to address: String, amount: Int, feeRateSatPerVb: UInt64? = nil) async throws -> String {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.sendOnchain(to: address, amount: amount, feeRateSatPerVb: feeRateSatPerVb)
    }
    
    func sendToOnchain(to address: String, amount: Int) async throws -> String {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.sendToOnchain(to: address, amount: amount)
    }
    
    func board(amount: Int) async throws {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        try await walletOperationsService.board(amount: amount)
    }
    
    func boardAll() async throws -> String {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.boardAll()
    }
    
    /// Synchronize wallet state with the ASP server
    /// Should be called after wallet creation/import and periodically to stay in sync
    func sync() async throws {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        try await wallet.sync()
    }

    /// Ark-side sync alone; `performRefresh` runs it before the onchain sync
    /// so new movements and the Ark balance publish first.
    func syncArk() async throws {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        try await wallet.syncArk()
    }

    /// Onchain BDK sync alone (non-fatal inside the FFI).
    func syncOnchain() async throws {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        try await wallet.syncOnchain()
    }
    
    // MARK: - Exit Operations
    
    /// Start the cooperative exit process for pending VTXOs
    /// Waits for the next round to complete the exit
    func startExit() async throws -> String {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.startExit()
    }
    
    /// Exit a specific VTXO by its ID to a destination address
    func exitVTXO(vtxoId: String, to address: String) async throws -> String {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.exitVTXO(vtxoId: vtxoId, to: address)
    }
    
    /// Progress unilateral exits through their state machine
    /// Broadcasts transactions, performs fee bumps, and advances exit states
    func progressExits(feeRateSatPerVb: UInt64?) async throws -> [ExitProgressStatus] {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.progressExits(feeRateSatPerVb: feeRateSatPerVb)
    }
    
    /// Sync exit state with blockchain without progressing exits
    /// Updates exit status but doesn't broadcast or modify anything
    func syncExits() async throws {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        try await wallet.syncExits()
    }

    /// Sync the state of VTXOs that have been force-exited (unilateral exit)
    func syncForceExitedVtxos() async throws {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        try await wallet.syncForceExitedVtxos()
    }
    
    /// Get all VTXOs currently in exit process
    func getExitVtxos() async throws -> [ExitVtxo] {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.getExitVtxos()
    }

    /// IDs of VTXOs currently mid-exit, fail-open (empty on error) — the
    /// exit-exclusion set for callers that can't import the FFI types.
    func exitingVtxoIds() async -> Set<String> {
        Set(((try? await getExitVtxos()) ?? []).map { $0.vtxoId })
    }
    
    /// Start exit process for specific VTXOs
    func startExitForVTXOs(vtxo_ids: [String]) async throws -> String {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.startExitForVTXOs(vtxo_ids: vtxo_ids)
    }
    
    /// List all exits that are currently claimable
    func listClaimableExits() async throws -> [ExitVtxo] {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.listClaimableExits()
    }
    
    /// Check if there are any pending exits
    func hasPendingExits() async throws -> Bool {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.hasPendingExits()
    }
    
    /// Get total amount in satoshis of all pending exits
    func pendingExitsTotalSats() async throws -> UInt64 {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.pendingExitsTotalSats()
    }
    
    /// Get detailed status for a specific exit.
    /// Falls back to the persisted snapshot when bark no longer tracks the
    /// exit — completed exits get purged from bark's exit list, and the
    /// snapshot is what keeps them inspectable afterwards.
    func getExitStatus(vtxoId: String, includeHistory: Bool, includeTransactions: Bool) async throws -> ExitTransactionStatus? {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        do {
            if let status = try await wallet.getExitStatus(vtxoId: vtxoId, includeHistory: includeHistory, includeTransactions: includeTransactions) {
                return status
            }
        } catch {
            if let snapshot = persistedExitStatus(for: vtxoId) {
                return snapshot
            }
            throw error
        }
        return persistedExitStatus(for: vtxoId)
    }
    
    /// Get the block height at which all exits will be claimable
    func allExitsClaimableAtHeight() async throws -> UInt32? {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.allExitsClaimableAtHeight()
    }
    
    /// Drain claimable exits to an onchain address. Pass `drainAll: true` to
    /// sweep every claimable exit; an empty `vtxoIds` alone throws (bark 0.25+).
    func drainExits(vtxoIds: [String], drainAll: Bool, address: String, feeRateSatPerVb: UInt64?) async throws -> ExitClaimTransaction {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.drainExits(vtxoIds: vtxoIds, drainAll: drainAll, address: address, feeRateSatPerVb: feeRateSatPerVb)
    }
    
    // MARK: - Round Operations
    
    /// Get all pending round states
    /// Returns information about rounds that are in progress or waiting
    func pendingRoundStates() async throws -> [RoundState] {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.pendingRoundStates()
    }
    
    /// Progress pending rounds manually
    /// Normally handled automatically by RoundProgressionService
    func progressPendingRounds() async throws {
        guard let service = roundProgressionService else {
            throw BarkErrorArke.commandFailed("Round progression service not initialized")
        }
        try await service.progressRoundsManually()
    }
    
    /// Cancel a specific pending round
    /// - Parameter roundId: The ID of the round to cancel
    func cancelPendingRound(roundId: UInt32) async throws {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        try await wallet.cancelPendingRound(roundId: roundId)
    }
    
    /// Get the next round start time
    /// - Returns: Unix timestamp (seconds since epoch) of when the next round is scheduled to start
    func nextRoundStartTime() async throws -> UInt64 {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.nextRoundStartTime()
    }
    
    // MARK: - VTXO Operations
    
    func getVTXOs() async throws -> [VTXOModel] {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.getVTXOs()
    }
    
    func allVtxos() async throws -> [Vtxo] {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.allVtxos()
    }
    
    /// Get VTXOs that need refreshing according to SDK logic
    /// Uses the SDK's sophisticated multi-factor analysis including:
    /// - Expiry urgency (must-refresh if expired or near hard threshold)
    /// - Exit depth thresholds (must-refresh if at/above max depth)
    /// - Economic viability (should-refresh if uneconomical to exit)
    /// - Dust detection (should-refresh if dust amount)
    /// - Returns empty if no urgent VTXOs exist (even if opportunistic candidates present)
    func getVTXOsNeedingRefresh() async throws -> [VTXOModel] {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        let vtxos = try await wallet.getVtxosToRefresh()
        return vtxos.map { VTXOModel(from: $0) }
    }
    
    // MARK: - UTXO & Config
    
    func getUTXOs() async throws -> [UTXOModel] {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.getUTXOs()
    }
    
    func getConfig() async throws -> ArkConfigModel {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.getConfig()
    }
    
    func getArkInfo() async throws -> ArkInfoModel {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.getArkInfo()
    }
    
    // MARK: - Transaction Utilities
    
    /// Extract a raw transaction from a PSBT (Partially Signed Bitcoin Transaction)
    /// - Parameter psbtBase64: The PSBT encoded as base64
    /// - Returns: The extracted transaction as hex string
    func extractTxFromPsbt(psbtBase64: String) throws -> String {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try wallet.extractTxFromPsbt(psbtBase64: psbtBase64)
    }
    
    /// Broadcast a raw transaction to the Bitcoin network
    /// - Parameter txHex: The raw transaction encoded as hex string
    /// - Returns: The transaction ID (txid) of the broadcast transaction
    func broadcastTx(txHex: String) async throws -> String {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.broadcastTx(txHex: txHex)
    }
    
    // MARK: - Wallet Notifications Stream
    
    /// Get a pull-based notification holder for real-time wallet events
    /// Call `next_notification()` in a loop to receive events
    /// Call `cancel_next_notification_wait()` to unblock a pending wait
    func notifications() -> NotificationHolder {
        guard let wallet = wallet else {
            fatalError("Wallet not initialized")
        }
        return wallet.notifications()
    }
    
    // MARK: - VTXO Refresh Operations
    
    /// Refresh multiple VTXOs to extend their expiry
    /// VTXOs must be refreshed periodically to remain valid
    func refreshVtxosDelegated(vtxo_ids: [String]) async throws -> String {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.refreshVtxosDelegated(vtxo_ids: vtxo_ids)
    }
    
    /// Perform maintenance refresh in delegated mode (non-interactive, automatic)
    func maintenanceDelegated() async throws {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        try await wallet.maintenanceDelegated()
    }
    
    /// Refresh specific VTXOs (delegated/non-interactive)
    /// - Parameter vtxoIds: Array of VTXO IDs to refresh
    /// - Returns: The round state if a refresh round was created, nil otherwise
    func refreshVtxosDelegated(vtxoIds: [String]) async throws -> RoundState? {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.refreshVtxosDelegated(vtxoIds: vtxoIds)
    }

    /// Schedule a delegated refresh for `scheduledHeight`; the server runs it
    /// when the tip gets there (`Features/Scheduled_Refresh.md`).
    func refreshVtxosScheduled(vtxoIds: [String], scheduledHeight: UInt32) async throws -> RoundState? {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        return try await wallet.refreshVtxosScheduled(vtxoIds: vtxoIds, scheduledHeight: scheduledHeight)
    }
    
    func refreshVtxoDelegated(vtxo_id: String) async throws -> String {
        guard let walletOperationsService = walletOperationsService else {
            throw BarkErrorArke.commandFailed("Wallet operations service not initialized")
        }
        return try await walletOperationsService.refreshVtxoDelegated(vtxo_id: vtxo_id)
    }
    
    /// Import a serialized VTXO into the wallet
    /// - Parameter vtxoBase64: Serialized VTXO, hex or base64-encoded
    func importVtxo(vtxoBase64: String) async throws {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        try await wallet.importVtxo(vtxoBase64: vtxoBase64)
    }
    
    // MARK: - VTXO Refresh Service
    
    /// Manually trigger VTXO auto-refresh check (in addition to automatic checks)
    func triggerVTXORefreshCheck() {
        vtxoRefreshService?.triggerImmediateCheck()
    }
    
    /// Check if VTXO auto-refresh service is running
    var isVTXORefreshServiceRunning: Bool {
        vtxoRefreshService?.isRunning ?? false
    }
    
    /// Number of VTXOs auto-refreshed in current session
    var vtxoAutoRefreshCount: Int {
        vtxoRefreshService?.autoRefreshCount ?? 0
    }

    /// Among `vtxos`, the ids the refresh service would hold back because the
    /// server rejected them as unusable within the last 24 h
    /// (Refresh_Deduplication.md §9, §10). Height-aware, so the balance card
    /// applies exactly the rule the service applies, valve included.
    func heldBackVtxoIds(among vtxos: [VTXOModel], currentBlockHeight: Int?) -> Set<String> {
        vtxoRefreshService?.heldBackVtxoIds(among: vtxos, currentBlockHeight: currentBlockHeight) ?? []
    }

    /// Smallest input total a refresh can be built for (bark's dust floor).
    var minimumRefreshAmountSats: Int {
        Int(RefreshExclusion.minimumRefreshAmountSats)
    }
    
    /// Manually refresh VTXOs (for UI triggers)
    ///
    /// Throws rather than no-ops when the service is missing: the caller shows
    /// a success screen on return, so a silent skip would claim a refresh that
    /// never happened (Refresh_Deduplication.md).
    func refreshVTXOsManually() async throws -> ManualRefreshOutcome {
        guard let vtxoRefreshService = vtxoRefreshService else {
            throw BarkErrorArke.commandFailed("VTXO refresh service not initialized")
        }
        return try await vtxoRefreshService.refreshManually()
    }
}
