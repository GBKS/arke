//
//  BarkWalletFFI+Server.swift
//  Arke
//
//  Server connection management and sync operations
//  Handles connection establishment, polling, and wallet synchronization
//
//  Created by Christoph on 4/20/26.
//

import Foundation
import Bark
import os

extension BarkWalletFFI {
    
    // MARK: - Server Connection
    
    /// Attempts to establish connection to the Ark server
    /// This should be called after wallet is opened and before operations requiring server access
    /// - Returns: `true` if connection established, `false` otherwise
    @discardableResult
    func ensureServerConnection() async -> Bool {
        guard let wallet = wallet else {
            Self.logger.warning("[ensureServerConnection] No wallet - cannot connect")
            return false
        }
        
        Self.logger.debug("[ensureServerConnection] Attempting to establish server connection, Target server: \(self.config.serverAddress)")
        
        // Strategy 1: Try to fetch ArkInfo (this requires server connection)
        // Note: arkInfo() returns ArkInfo? (optional), doesn't throw
        if let arkInfo = await wallet.arkInfo() {
            Self.logger.info("[ensureServerConnection] Server connection verified, Round interval: \(arkInfo.roundIntervalSecs)s")
            return true
        } else {
            Self.logger.error("[ensureServerConnection] Cannot fetch ArkInfo (returns nil)")
            Self.logger.debug("[ensureServerConnection] Investigating if wallet needs explicit connection...")
            
            // TODO: Check Rust FFI documentation for:
            // - wallet.connect()
            // - wallet.sync()
            // - wallet.refreshServerInfo()
            // Or any method that establishes connection
            
            return false
        }
    }
    
    /// Polls for server connection at regular intervals until connected or timeout
    /// - Parameters:
    ///   - intervalSeconds: How often to check (default: 1 second)
    ///   - timeoutSeconds: Maximum time to wait (default: 20 seconds)
    /// - Returns: `true` if connection established, `false` if timeout reached
    @discardableResult
    func waitForServerConnection(intervalSeconds: TimeInterval = 1.0, timeoutSeconds: TimeInterval = 20.0) async -> Bool {
        guard let wallet = wallet else {
            Self.logger.warning("[waitForServerConnection] No wallet - cannot connect")
            return false
        }
        
        let startTime = Date()
        var attemptCount = 0
        
        Self.logger.debug("[waitForServerConnection] Starting connection polling, Check interval: \(intervalSeconds)s, Timeout: \(timeoutSeconds)s, Target server: \(self.config.serverAddress)")
        
        while Date().timeIntervalSince(startTime) < timeoutSeconds {
            attemptCount += 1
            let elapsed = Date().timeIntervalSince(startTime)
            
            Self.logger.debug("[waitForServerConnection] Attempt #\(attemptCount) (elapsed: \(String(format: "%.1f", elapsed))s)")
            
            // Try to fetch ArkInfo to check connection
            if let arkInfo = await wallet.arkInfo() {
                let totalTime = Date().timeIntervalSince(startTime)
                Self.logger.info("[waitForServerConnection] Connection established, Total time: \(String(format: "%.2f", totalTime), privacy: .public)s, Attempts: \(attemptCount), Round interval: \(arkInfo.roundIntervalSecs)s, VTXO expiry: \(arkInfo.vtxoExpiryDelta) blocks")
                return true
            }
            
            // Wait before next attempt
            Self.logger.debug("No connection yet, waiting \(intervalSeconds)s before retry...")
            try? await Task.sleep(nanoseconds: UInt64(intervalSeconds * 1_000_000_000))
        }
        
        // Timeout reached
        let totalTime = Date().timeIntervalSince(startTime)
        Self.logger.error("[waitForServerConnection] Timeout reached after \(String(format: "%.2f", totalTime), privacy: .public)s, Total attempts: \(attemptCount), Server may be unreachable or wallet needs explicit connection step")
        
        return false
    }
    
    // MARK: - Sync Operations
    
    // DIAGNOSTIC: Test basic connectivity to the server
    private func testServerConnectivity() async {
        guard let url = URL(string: config.serverAddress) else {
            Self.logger.debug("[DIAGNOSTIC] Invalid server URL")
            return
        }
        
        Self.logger.debug("[DIAGNOSTIC] Testing connection to: \(url.absoluteString)")
        
        do {
            var request = URLRequest(url: url, timeoutInterval: 5.0)
            request.httpMethod = "HEAD"
            
            let startTime = Date()
            let (_, response) = try await URLSession.shared.data(for: request)
            let endTime = Date()
            
            if let httpResponse = response as? HTTPURLResponse {
                Self.logger.debug("[DIAGNOSTIC] Server response: Status Code: \(httpResponse.statusCode), Response Time: \(endTime.timeIntervalSince(startTime)) seconds, Headers: \(httpResponse.allHeaderFields)")
            }
        } catch {
            Self.logger.debug("[DIAGNOSTIC] Server connectivity test failed: \(error), Error type: \(type(of: error)), Error description: \(error.localizedDescription)")
        }
    }
    
    /// Ark-side sync alone: bark's `Wallet::sync` — mailbox, pending rounds,
    /// boards, offboards, sends, Lightning claims, fee rates. It does not
    /// touch the onchain BDK wallet (tag `bark-0.7.1`, `bark/src/lib.rs:1980`,
    /// verified 2026-10-14), so it can run before `syncOnchain()`.
    func syncArk() async throws {
        if isPreview {
            Self.logger.info("Mock: Ark sync (preview mode)")
            return
        }

        guard let wallet = wallet else {
            throw BarkWalletFFIError.walletNotInitialized
        }

        Self.logger.debug("Syncing Ark wallet state with server...")

        do {
            _ = try await wallet.sync()
            Self.logger.notice("Wallet synced successfully")
        } catch let error as Bark.Error {
            Self.logger.error("FFI Error syncing wallet: \(error)")
            throw BarkWalletFFIError.configurationError("Failed to sync wallet: \(error.localizedDescription)")
        } catch {
            Self.logger.error("Error syncing wallet: \(error)")
            throw error
        }
    }

    /// Onchain-side sync alone: the BDK wallet against esplora, until its
    /// history is complete. bark discovers chained transactions one sync at a
    /// time (each round's changes reveal the addresses the next one scans), so
    /// this repeats until the set is stable; steady state is a single sync.
    func syncOnchain() async throws {
        if isPreview {
            Self.logger.info("Mock: Onchain sync (preview mode)")
            return
        }

        guard wallet != nil else {
            throw BarkWalletFFIError.walletNotInitialized
        }

        guard let onchainWallet = onchainWallet else {
            Self.logger.debug("No onchain wallet - skipping onchain sync")
            return
        }

        let clock = ContinuousClock()
        let start = clock.now
        let result = try await OnchainHistorySyncer.syncUntilStable(
            previousTxids: knownOnchainTxids,
            sync: { _ = try await onchainWallet.sync() },
            fetch: { try await onchainWallet.transactions() }
        )
        knownOnchainTxids = result.txids
        let seconds = (clock.now - start) / .seconds(1)
        Self.logger.notice("Onchain history stabilized after \(result.rounds) sync round(s) in \(String(format: "%.2f", seconds), privacy: .public)s")
        if result.rounds == OnchainHistorySyncer.maxRounds {
            Self.logger.warning("Onchain history still changing after \(result.rounds) sync rounds - discovery may complete on the next refresh")
        }
    }

    /// Both syncs in the historical order, onchain then Ark. Kept for the
    /// callers that want one call (the UI sync buttons, the Lightning claim
    /// check); `performRefresh` orders the two itself so the Ark data can
    /// publish first (Features/Launch_Ark_First_Refresh.md).
    func sync() async throws {
        do {
            try await syncOnchain()
        } catch {
            // Esplora unreachable or returning unexpected data — keep going
            Self.logger.warning("Onchain wallet sync failed (non-fatal): \(error)")
        }
        try await syncArk()
    }
    
    // MARK: - Server Connection

    /// New connection plus bark's server check; the old connection stays if
    /// this fails (bark 0.9.1 `reconnect_server`, the renamed `refresh_server`).
    func reconnectServer() async throws {
        if isPreview {
            return
        }

        guard let wallet = wallet else {
            throw BarkWalletFFIError.walletNotInitialized
        }

        Self.logger.debug("Reconnecting to the server via FFI...")

        do {
            try await wallet.reconnectServer()
            Self.logger.info("Server connection refreshed")
        } catch let error as Bark.Error {
            Self.logger.error("FFI Error reconnecting to the server: \(error)")
            throw BarkWalletFFIError.configurationError("Failed to refresh server: \(error.localizedDescription)")
        } catch {
            Self.logger.error("Error reconnecting to the server: \(error)")
            throw error
        }
    }
}
