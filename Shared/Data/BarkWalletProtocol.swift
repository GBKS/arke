//
//  BarkWalletProtocol.swift
//  Ark wallet prototype
//
//  Created by Christoph on 10/16/25.
//

import Foundation
import ArkeUI
import Bark

// Protocol so both real and mock wallets can be used interchangeably.
// Refines ExitClaimWallet (the narrow surface ExitClaimSequence needs),
// so any wallet can be handed to the tested claim sequence directly.
protocol BarkWalletProtocol: ExitClaimWallet {
    var walletDir: URL { get }
    var networkConfig: NetworkConfig { get }
    var isMainnet: Bool { get }
    var currentNetworkName: String { get }
    
    /// Update the network configuration after wallet creation/import
    func updateNetworkConfig(_ newConfig: NetworkConfig)
    
    // MARK: - Wallet Lifecycle
    
    func createWallet(network: String?, arkServer: String?) async throws -> String
    func importWallet(network: String?, arkServer: String?, mnemonic: String) async throws -> String
    /// Shuts down the wallet and deletes its on-disk directory. Does NOT touch
    /// the keychain or any cloud data — that policy is owned by
    /// WalletDataCleanupService (strategy-aware deletion).
    func deleteWallet() async throws -> String
    func getMnemonic() async throws -> String
    func openWalletIfNeeded() async -> Bool
    
    // MARK: - Balance & Address Operations
    
    func getArkBalance() async throws -> ArkBalanceResponse
    func getArkAddress() async throws -> String
    func getOnchainAddress() async throws -> String
    func getOnchainBalance() async throws -> OnchainBalanceResponse
    func getOnchainTransactions() async throws -> [OnchainTransactionModel]
    
    // MARK: - Configuration & Info
    
    func getArkInfo() async throws -> ArkInfoModel
    func getConfig() async throws -> ArkConfigModel
    func getLatestBlockHeight() async throws -> Int
    func getMovements() async throws -> String
    
    // MARK: - VTXO Operations (Basic)
    
    func getVTXOs() async throws -> [VTXOModel] // Returns unspent VTXOs
    //func refreshVTXOs(vtxo_ids: [String]) async throws -> String
    //func refreshVTXO(vtxo_id: String) async throws -> String
    //func exitVTXO(vtxo_id: String) async throws -> String
    func exitVTXO(vtxo_id: String, to address: String) async throws -> String
    
    // MARK: - VTXO Operations (Advanced - New in FFI)
    
    func allVtxos() async throws -> [Vtxo]
    func spendableVtxos() async throws -> [Vtxo]
    /// Re-fetches the given VTXO ids from the server and stores each in the
    /// state the server reports, spent included (bark `recover_candidates`).
    /// Used after a primary takeover from a stale backup (Device_Linking.md §14).
    func recoverVtxos(vtxoIds: [String], gapLimit: UInt32?) async throws -> RecoveryReport
    func getExpiringVtxos(thresholdBlocks: UInt32) async throws -> [Vtxo]
    func getVtxosToRefresh() async throws -> [Vtxo]
    func getVtxoById(vtxoId: String) async throws -> Vtxo
    func getFirstExpiringVtxoBlockheight() async throws -> UInt32?
    
    /**
     * Get the next block height when a refresh should be performed
     *
     * This is calculated as the first expiring VTXO height minus the refresh threshold.
     * Returns null if there are no VTXOs to refresh.
     */
    func getNextRequiredRefreshBlockheight() async throws -> UInt32?
    
    /**
     * Import a VTXO from its serialized form (hex or base64).
     *
     * Allows recovering VTXOs by importing their serialized form.
     * The parameter keeps its historical `vtxo_base64` name for foreign
     * binding compatibility (uniffi exposes parameter names), but hex as
     * returned by `vtxoEncoded(vtxoId:)` is accepted too.
     */
    func importVtxo(vtxoBase64: String) async throws

    /**
     * Hex-encoded serialization of the full VTXO (genesis chain included),
     * re-importable via `importVtxo(vtxoBase64:)`. Mirrors bark-rest
     * `GET /vtxos/{id}/encoded`.
     */
    func vtxoEncoded(vtxoId: String) async throws -> String
    
    // MARK: - UTXO Operations
    
    func getUTXOs() async throws -> [UTXOModel]
    
    // MARK: - Exit Operations (Basic)
    
    func startExit() async throws -> String
    func startExitForVTXOs(vtxo_ids: [String]) async throws -> String
    
    // MARK: - Exit Operations (Advanced - New in FFI)
    
    func progressExits(feeRateSatPerVb: UInt64?) async throws -> [ExitProgressStatus]
    func syncExits() async throws
    func syncForceExitedVtxos() async throws
    /// Empty `vtxoIds` with `drainAll == false` throws instead of sweeping (v0.25+); unclaimable ids are skipped
    func drainExits(vtxoIds: [String], drainAll: Bool, address: String, feeRateSatPerVb: UInt64?) async throws -> ExitClaimTransaction
    /// bark's pricing of a forced move: CPFP fees to broadcast every not-yet-confirmed
    /// exit tx (`exitBroadcastFeeSats`, fee margin included; bark's 1.2 when `feeMargin`
    /// is nil) plus the batched claim's fee. An explicit rate prices both legs; nil
    /// uses the chain's fast rate for the broadcast and regular for the claim. Never
    /// syncs the onchain wallet. `fundable` is deprecated upstream; do not read it.
    /// An **empty** `vtxoIds` prices every spendable VTXO in the wallet, so callers
    /// guard against passing a filtered-down empty list.
    func estimateEmergencyExitFee(vtxoIds: [String], feeRateSatPerVb: UInt64?, destination: String?, feeMargin: Double?) async throws -> EmergencyExitFeeEstimate
    func listClaimableExits() async throws -> [ExitVtxo]
    func getExitVtxos() async throws -> [ExitVtxo]
    func hasPendingExits() async throws -> Bool
    func pendingExitsTotalSats() async throws -> UInt64
    func getExitStatus(vtxoId: String, includeHistory: Bool, includeTransactions: Bool) async throws -> ExitTransactionStatus?
    func allExitsClaimableAtHeight() async throws -> UInt32?
    
    // MARK: - Sync & Maintenance
    
    func sync() async throws
    /// Ark-side sync alone (bark `Wallet::sync`, one FFI call). `sync()` runs
    /// both halves, onchain then Ark.
    func syncArk() async throws
    /// Onchain BDK sync alone (one FFI call on the onchain wallet).
    func syncOnchain() async throws
    /// Refreshes bark's due set as `Config.autoRefreshStrategy` says (the
    /// app runs `.delegated`): `.delegated(roundStateId:)` for the submitted
    /// next-round refresh, `.selfSigned(status:)` under the self-signed
    /// strategy, nil when nothing was due (typed since bark 0.9.2; a failed
    /// or canceled self-signed round throws).
    func maintenanceRefresh() async throws -> MaintenanceRefresh?

    // MARK: - Delegated / Non-interactive Operations

    func refreshVtxosDelegated(vtxoIds: [String]) async throws -> RoundState?
    /// Delegated refresh the server runs once the chain tip reaches
    /// `scheduledHeight` instead of in the next round. The fee is priced at
    /// that height when the scheduled refresh is made (bark `refresh_vtxos_scheduled`;
    /// `Features/Scheduled_Refresh.md` C1, C4).
    func refreshVtxosScheduled(vtxoIds: [String], scheduledHeight: UInt32) async throws -> RoundState?
    
    // MARK: - Server Connection

    /// Open a new connection to the Ark server and run bark's server check
    /// on it (fee schedule, safety limits, pinned server key). The old
    /// connection is kept if the new one fails (bark `reconnect_server`,
    /// 0.9.1; replaces `refresh_server`).
    func reconnectServer() async throws

    // MARK: - Round Management
    
    func cancelAllPendingRounds() async throws
    func cancelPendingRound(roundId: UInt32) async throws
    func pendingRoundStates() async throws -> [RoundState]
    func pendingRoundInputVtxos() async throws -> [Vtxo]
    func progressPendingRounds() async throws
    func syncPendingBoards() async throws
    func nextRoundStartTime() async throws -> UInt64
    
    // MARK: - Send Operations
    
    func send(to address: String, amount: Int) async throws -> String // Ark-to-ark payment
    /// Whether this wallet can pay `address` out of round: same network and
    /// server, a supported VTXO policy, a known delivery mechanism. bark
    /// answers `false` for every failure, including "no server connection";
    /// throws only when the address does not parse.
    func validateArkoorAddress(address: String) async throws -> Bool
    func sendToOnchain(to address: String, amount: Int) async throws -> String // From Ark balance to onchain balance
    func sendOnchain(to address: String, amount: Int, feeRateSatPerVb: UInt64?) async throws -> String // From onchain balance to onchain balance
    
    // MARK: - Board Operations
    
    func board(amount: Int) async throws
    func boardAll() async throws -> String
    
    // MARK: - Fee Estimation

    func estimateArkoorPaymentFee(amountSats: UInt64) async throws  -> FeeEstimate
    func estimateBoardFee(amountSats: UInt64) async throws -> FeeEstimate
    func estimateLightningReceiveFee(amountSats: UInt64) async throws -> FeeEstimate
    func estimateLightningSendFee(amountSats: UInt64) async throws -> FeeEstimate
    func estimateOffboardFee(address: String, vtxoIds: [String]) async throws -> FeeEstimate
    func estimateRefreshFee(vtxoIds: [String]) async throws -> FeeEstimate
    func estimateSendToOnchainFee(address: String, amountSats: UInt64) async throws -> FeeEstimate // From Ark balance to onchain balance
    
    // MARK: - Lightning Operations (Basic)
    
    func payLightningInvoice(invoice: String, amountSats: UInt64?, wait: Bool) async throws -> LightningSendStatus
    func getLightningInvoice(amountSats: UInt64, description: String?) async throws -> String
    func getLightningInvoiceStatus(invoice: String) async throws -> String
    func listLightningInvoices() async throws -> String
    func claimLightningInvoice(invoice: String) async throws -> String
    
    // MARK: - Lightning Operations (Enhanced - New in FFI)
    
    func payLightningOffer(offer: String, amountSats: UInt64?, wait: Bool) async throws -> LightningSendStatus
    func payLightningAddress(lightningAddress: String, amountSats: UInt64, comment: String?, wait: Bool) async throws -> LightningSendStatus
    func payLnurl(lnurl: String, amountSats: UInt64, comment: String?, wait: Bool) async throws -> LightningSendStatus
    func checkLightningPayment(paymentHash: String, wait: Bool) async throws -> LightningSendStatus
    func isInvoicePaid(paymentHash: String) async throws -> Bool
    func lightningSendState(paymentHash: String) async throws -> LightningSendStatus
    /// Throws if the payment hash is unknown (v0.12+ replaces the old optional return)
    func lightningReceiveState(paymentHash: String) async throws -> LightningReceive
    @discardableResult
    func tryClaimLightningReceive(paymentHash: String, wait: Bool) async throws -> LightningReceive
    func claimableLightningReceiveBalanceSats() async throws -> UInt64
    func pendingLightningReceives() async throws  -> [LightningReceive]
    func cancelLightningReceive(paymentHash: String) async throws
    func allowLightningSendToExit(paymentHash: String) async throws
    func attemptLightningReceiveExit(paymentHash: String) async throws
    func stuckFailedLightningSends() async throws -> [LightningSend]
    /// Every Lightning send that still has a checkpoint (in progress, or failed with its HTLCs not yet revoked)
    func pendingLightningSends() async throws -> [LightningSend]
    
    // MARK: - Mailbox Operations
    
    func mailboxIdentifier() throws -> String
    /// Hex authorization letting the holder read this wallet's mailbox for `expirySecs` from now; cannot be revoked early (v0.25+)
    func mailboxAuthorization(expirySecs: UInt32) throws -> String
    
    // MARK: - Network Safety Methods
    
    func requiresMainnetWarning() -> Bool
    func validateMainnetOperation() throws
    func sendWithSafetyCheck(to address: String, amount: Int) async throws -> String
    func sendOnchainWithSafetyCheck(to address: String, amount: Int, feeRateSatPerVb: UInt64?) async throws -> String
    
    // MARK: - Utilities
    
    func extractTxFromPsbt(psbtBase64: String) throws  -> String
    func broadcastTx(txHex: String) async throws  -> String
    
    /**
     * Get a pull-based notification holder for this wallet.
     *
     * Call `next_notification()` in a loop to receive events.
     * Call `cancel_next_notification_wait()` to unblock a pending wait without
     * destroying the stream.
     */
    func notifications() -> NotificationHolder
    
    /**
     * Start a background daemon for the wallet.
     *
     * The daemon performs periodic syncs, exit progression and other
     * background work, using the onchain wallet bound at `Wallet.open()`.
     * It is stopped automatically when the wallet is dropped.
     * Calling this multiple times stops the previous daemon and starts a new one.
     */
    func runDaemon() async throws

    /**
     * Wake the daemon: restart it on a new server connection, or start it
     * when it is not running. For the return to the foreground, where the
     * connection may have died while the app was suspended without the
     * daemon noticing for over a minute. Returns at once; the previous
     * daemon gets a few seconds to finish and is then aborted (bark
     * `wake_daemon`, 0.9.1).
     */
    func wakeDaemon() async throws

    /**
     * Stop the wallet daemon.
     *
     * This explicitly stops any running background daemon, releasing all resources
     * and file locks. Call this before deleting a wallet to ensure clean shutdown.
     */
    func stopDaemon() async throws
}
