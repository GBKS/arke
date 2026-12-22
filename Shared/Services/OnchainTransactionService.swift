//
//  OnchainTransactionService.swift
//  Arké
//
//  Service responsible for managing onchain Bitcoin transactions from BDK wallet
//

import Foundation
import SwiftUI

/// Service responsible for managing all onchain transaction operations
@MainActor
@Observable
class OnchainTransactionService {
    
    // MARK: - Published Properties
    
    /// Current list of onchain transactions
    var onchainTransactions: [OnchainTransactionModel] = []
    
    /// Whether transactions are currently being fetched
    var isLoading: Bool = false
    
    /// Error message for transaction operations
    var error: String?
    
    /// Whether transactions have been loaded at least once
    var hasLoadedTransactions: Bool = false

    /// Incoming onchain txids first seen by the latest refresh (after the
    /// initial load of this wallet session). Replaced, not appended, on
    /// every bump of `incomingArrivalVersion`, so a view that was not in
    /// front for an earlier arrival does not replay it later (review
    /// 2026-12-20 F4). Lets a view chime on a deposit the way it does on an
    /// Ark movement (`ReceivePaymentFeedbackModifier`); the movement stream
    /// never carries onchain receives (Tier 3 "Onchain receives do not play
    /// the received-payment sound", filed 2026-11-07).
    private(set) var latestArrivals: [String] = []
    private(set) var incomingArrivalVersion = 0
    /// Txids known from the previous refresh; nil until the first load, so a
    /// launch or a reopened wallet never announces history as arrivals.
    private var knownTxids: Set<String>?
    
    // MARK: - Dependencies
    
    private let wallet: BarkWalletProtocol
    private let taskManager: TaskDeduplicationManager
    
    // MARK: - Computed Properties
    
    /// Number of onchain transactions
    var transactionCount: Int {
        onchainTransactions.count
    }
    
    /// Whether there are any onchain transactions
    var hasTransactions: Bool {
        !onchainTransactions.isEmpty
    }
    
    /// Confirmed transactions only
    var confirmedTransactions: [OnchainTransactionModel] {
        onchainTransactions.filter { $0.isConfirmed }
    }
    
    /// Pending (unconfirmed) transactions only
    var pendingTransactions: [OnchainTransactionModel] {
        onchainTransactions.filter { !$0.isConfirmed }
    }
    
    /// Incoming transactions
    var incomingTransactions: [OnchainTransactionModel] {
        onchainTransactions.filter { $0.isIncoming }
    }
    
    /// Outgoing transactions
    var outgoingTransactions: [OnchainTransactionModel] {
        onchainTransactions.filter { !$0.isIncoming }
    }
    
    /// Whether there are any pending transactions
    var hasPendingTransactions: Bool {
        !pendingTransactions.isEmpty
    }
    
    // MARK: - Initialization
    
    init(wallet: BarkWalletProtocol, taskManager: TaskDeduplicationManager) {
        self.wallet = wallet
        self.taskManager = taskManager
    }
    
    // MARK: - Public Methods
    
    /// Get onchain transactions with task deduplication
    func getTransactions() async throws -> [OnchainTransactionModel] {
        return try await taskManager.execute(key: "onchainTransactions") {
            let transactions = try await self.wallet.getOnchainTransactions()
            print("📊 [OnchainTxService] Fetched \(transactions.count) onchain transactions")
            return transactions
        }
    }
    
    /// Why the last sync failed
    private var syncError: String?

    /// Sync the onchain wallet. The only onchain sync of a full refresh.
    /// Apart from the history read, because the balance is ready right after
    /// this while the read still fetches a block time per new block
    func syncWallet() async {
        do {
            try await wallet.syncOnchain()
            syncError = nil
        } catch {
            syncError = "Failed to sync the onchain wallet: \(error)"
            print("❌ [OnchainTxService] Failed to sync: \(error)")
        }
    }

    /// Publish the onchain history bark has stored. Never answered from a
    /// cache: a 30 s one used to return the old list and fetch behind the
    /// caller's back, after the merge that puts new rows on Activity
    /// (`Features/Onchain_Refresh_Time.md` C6).
    ///
    /// Not after a failed sync: without the chain, tip and block times are
    /// missing too, and the merge would save one confirmation and today's date
    /// over good rows. The last known list stays
    func refreshTransactions() async {
        if let syncError {
            error = syncError
            return
        }
        do {
            isLoading = true
            
            let transactions = try await getTransactions()
            onchainTransactions = transactions
            noteArrivals(in: transactions)
            
            hasLoadedTransactions = true
            error = nil
            
            print("✅ [OnchainTxService] Refreshed \(transactions.count) transactions")
            
        } catch {
            self.error = "Failed to refresh onchain transactions: \(error)"
            print("❌ [OnchainTxService] Failed to refresh: \(error)")
        }
        
        isLoading = false
    }
    
    /// Records incoming txids that were not in the previous list. The first
    /// list of a session only seeds `knownTxids`.
    private func noteArrivals(in transactions: [OnchainTransactionModel]) {
        let current = Set(transactions.map(\.txid))
        defer { knownTxids = current }
        guard let known = knownTxids else { return }
        let arrivals = Self.newIncomingTxids(in: transactions, known: known)
        guard !arrivals.isEmpty else { return }
        latestArrivals = arrivals
        incomingArrivalVersion += 1
    }

    /// Incoming txids in `transactions` that `known` does not contain, in
    /// list order. Self-transfers are not deposits (the BDK wallet paying
    /// itself); an exit claim that bark does not flag as one is a known gap,
    /// not verified against a claim on this bark version. Pure, for the tests.
    nonisolated static func newIncomingTxids(in transactions: [OnchainTransactionModel], known: Set<String>) -> [String] {
        transactions.filter { $0.isIncoming && !$0.isSelfTransfer && !known.contains($0.txid) }.map(\.txid)
    }

    /// Reset all in-memory transaction state. Called from
    /// `WalletManager.resetManagerState()` on deletion and close: the list
    /// otherwise outlives the wallet, and the next
    /// `UnifiedTransactionService.mergeTransactions()` (Step 2b runs before
    /// Step 3 has read the new wallet's list) re-persists the deleted
    /// wallet's onchain rows into the new one (2026-10-14 field case).
    /// Nothing persisted is touched here: the onchain list is in-memory
    /// only (its SwiftData entity was dead code, deleted 2026-12-19), and the
    /// `PersistentTransaction` rows are the cleanup service's to delete.
    func resetTransactions() {
        onchainTransactions = []
        error = nil
        syncError = nil
        hasLoadedTransactions = false
        knownTxids = nil
        latestArrivals = []
        isLoading = false
    }
}

// MARK: - Convenience Extensions

extension OnchainTransactionService {
    
    /// Get a snapshot of current transaction state for logging or debugging
    func getTransactionSnapshot() -> String {
        let confirmed = confirmedTransactions.count
        let pending = pendingTransactions.count
        let incoming = incomingTransactions.count
        let outgoing = outgoingTransactions.count
        
        return """
        Onchain Transactions: \(transactionCount) total
        - Confirmed: \(confirmed), Pending: \(pending)
        - Incoming: \(incoming), Outgoing: \(outgoing)
        """
    }
}
