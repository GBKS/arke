//
//  WalletManager+Wallet.swift
//  Arké
//
//  Wallet lifecycle operations
//  Create, import, delete, and mnemonic management
//

import Foundation
import os
import UserNotifications

extension WalletManager {
    
    // MARK: - Mnemonic Management
    
    /// Get the wallet's mnemonic phrase from secure storage
    /// Biometric authentication is currently disabled
    func getMnemonic() async throws -> String {
        // Biometric authentication disabled for now
        // TODO: Re-enable biometric authentication when ready
        // let authenticated = try await securityService.authenticateUser(
        //     reason: "Access your wallet recovery phrase"
        // )
        //
        // guard authenticated else {
        //     throw BarkErrorArke.commandFailed("Authentication failed")
        // }
        
        // Load from secure keychain through SecurityService
        guard let mnemonic = try securityService.loadMnemonic() else {
            throw BarkErrorArke.commandFailed("Mnemonic not found in keychain")
        }
        
        return mnemonic
    }
    
    // MARK: - Wallet Import
    
    /// Import wallet with both recovery phrase and backup file
    /// This is the complete restoration flow that prevents data corruption
    /// - Parameters:
    ///   - mnemonic: The BIP39 mnemonic phrase
    ///   - backupFileURL: URL of the backup file selected by user
    ///   - networkConfig: Optional network configuration. If nil, uses wallet's current networkConfig.
    /// - Returns: Result message from wallet initialization
    func importWalletWithBackup(
        mnemonic: String,
        backupFileURL: URL,
        networkConfig: NetworkConfig? = nil
    ) async throws -> String {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        
        let trimmedMnemonic = mnemonic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMnemonic.isEmpty else {
            throw BarkErrorArke.commandFailed("Mnemonic phrase cannot be empty")
        }

        // Same two refusals as the phrase-only path: with a link record this
        // install still holds a linked wallet, and only its own phrase into
        // an account that still shows nothing may proceed. Reachable here
        // during the hand-back after a blocked restore, when the flow has
        // left restore mode but detection has not landed yet (adversarial
        // pass 2026-11-17, finding 2).
        if let record = DeviceLinkStore.record() {
            if securityService.hashMnemonic(trimmedMnemonic) != record.walletHash {
                Self.logger.error("❌ Backup import refused: the phrase is not the one of the wallet still on this device")
                throw BarkErrorArke.phraseNotThisWallets
            }
            if Self.restoreExitBlocked(kvsHash: securityService.getUbiquitousHash(), mnemonicStatus: SecurityService.mnemonicKeychainStatus()) {
                Self.logger.error("❌ Backup import refused: the iCloud account's wallet state changed since the launch check — re-detecting")
                throw BarkErrorArke.accountChangedSinceLaunchCheck
            }
        }
        
        // Step 1: Validate the mnemonic using SecurityService
        let validation = await securityService.validateMnemonic(trimmedMnemonic)
        
        switch validation {
        case .valid:
            Self.logger.info("✅ Mnemonic is valid and matches existing wallet hash - recovering wallet")
            
        case .validNoReference:
            Self.logger.info("✅ Mnemonic is valid, proceeding with first-time import")
            
        case .invalid:
            throw BarkErrorArke.commandFailed("Invalid mnemonic phrase - doesn't match your wallet")
            
        case .invalidFormat:
            throw BarkErrorArke.commandFailed("Invalid recovery phrase - a word is misspelled or out of order, or the count is not 12 or 24")
        }
        
        // Before any mutation: never write another config over an account
        // custom server whose details are still syncing
        try await Self.refuseIfCustomServerPending(for: networkConfig ?? wallet.networkConfig)

        // Track what we've done for rollback purposes
        var backupRestored = false
        var mnemonicSaved = false

        // Capture detection state before the import mutates it. saveMnemonic()
        // writes the wallet hash to iCloud KVS and sets the local-evidence
        // breadcrumb; if the import then fails, a leftover hash with no local
        // seed routes the next launch into read-only mode (walletActiveElsewhere).
        let preImportUbiquitousHash = securityService.getUbiquitousHash()
        let hadLocalWalletEvidence = SecurityService.hasLocalWalletEvidence()
        
        // Get services for rollback
        let walletDirectory = getWalletDirectory()
        let backupService = WalletBackupService(walletDirectory: walletDirectory)

        removeStaleWalletDirectoryIfMarked()
        // Same gate as the seed-only import: with a record, a stranded parked
        // file is the linked wallet's database and goes back before this
        // import parks anything, or the park below would clear it as stale
        // (adversarial pass 2026-11-17 on the D2 fix, second round, F2)
        // First, so that a wrong file left live by an import killed midway does
        // not hide the parked original from the stranded check
        backupService.setAsideDatabaseWithoutWallet()
        if DeviceLinkStore.record() != nil, backupService.hasStrandedParkedDatabase {
            Self.logger.warning("⚠️ Stranded parked database found on a linked install — putting it back before the backup-file import")
            try? backupService.rollBackUserBackupRestore()
        }

        do {
            // Step 2: Restore backup file to wallet directory BEFORE wallet initialization
            // This is critical - the wallet must open with the correct database state
            Self.logger.info("📦 Restoring backup file from user selection...")
            
            let restored = try await backupService.restoreFromUserBackup(sourceFileURL: backupFileURL)
            if !restored {
                throw BarkErrorArke.commandFailed("Failed to restore backup file")
            }
            backupRestored = true
            Self.logger.info("✅ Backup file restored successfully")
            
            // Step 3: Save mnemonic to keychain
            try await securityService.handleSeedImport(trimmedMnemonic)
            mnemonicSaved = true
            Self.logger.info("✅ Mnemonic saved to keychain and device updated")
            
            // Step 4: Use provided networkConfig or fall back to wallet's current config
            let config = networkConfig ?? wallet.networkConfig
            
            // Step 5: Update the wallet's network configuration
            wallet.updateNetworkConfig(config)
            
            // Step 6: Import the wallet (it will now open the restored database).
            // A network mismatch here means the backup file belongs to another
            // network than the user selected - surface it, never wipe the restore.
            let result: String
            do {
                result = try await wallet.importWallet(
                    network: config.networkType,
                    arkServer: config.arkServerBaseURL,
                    mnemonic: trimmedMnemonic
                )
            } catch BarkWalletFFIError.mnemonicMismatch(let message) {
                // The restored database was created from another phrase. The
                // rollback below removes it; the user picked the wrong file or
                // typed the wrong phrase, and the screen says which to check.
                Self.logger.error("❌ Restored backup belongs to another recovery phrase: \(message)")
                throw BarkErrorArke.backupBelongsToAnotherPhrase
            }

            // Step 6b: Opening a restored database never contacts the server;
            // bark compares its pinned server key on the first server call.
            // Make that call now, so a backup restored under the wrong server
            // fails here and rolls back, instead of after the config and seed
            // are persisted (adversarial pass 2026-10-29, F4). An unreachable
            // server is not a mismatch: the import stands and the next launch
            // connects.
            do {
                try await wallet.reconnectServer()
            } catch {
                if Self.isServerKeyMismatch(error) {
                    Self.logger.error("❌ Restored backup belongs to another Ark server than \(config.arkServerBaseURL): \(error.localizedDescription)")
                    throw BarkErrorArke.backupBelongsToAnotherServer
                }
                Self.logger.warning("⚠️ Server not reachable right after backup import (continuing): \(error.localizedDescription)")
            }

            // Step 6c: first backup to the account slot only now, with the
            // database known to be this server's and this phrase's (range
            // review 2026-11-16, I2; the FFI import no longer backs up itself,
            // so a rollback above never left the slot overwritten)
            if let ffiWallet = wallet as? BarkWalletFFI {
                _ = await ffiWallet.backupWallet()
            }

            // Step 7: Persist the network configuration
            NetworkConfigPersistence.save(config)
            
            isInitialized = true
            freshWalletOrigin = .imported
            Self.logger.info("🌱 Fresh wallet origin: imported (with backup) - transaction list shows skeleton until first sync completes")

            // A successful import is this install's link to the wallet
            // (Device_Linking.md §4.1); it supersedes any memory of having left
            DeviceLinkStore.recordLink(walletHash: securityService.hashMnemonic(trimmedMnemonic), replacingExisting: true)

            // Step 8: Register device after wallet import. The hash is computed
            // from the phrase in hand, not read back from KVS: a KVS read-back
            // can be nil without an iCloud account, and under contract rule 28
            // a wallet whose primary registration never ran opens read-only.
            do {
                let walletHash = securityService.hashMnemonic(trimmedMnemonic)
                let deviceService = ServiceContainer.shared.deviceRegistrationService

                // Import is a deliberate user action - it may claim primary
                // if no other device currently holds it
                try await deviceService.registerCurrentDevice(walletHash: walletHash, hasSeed: true, allowPrimaryClaim: true)
                Self.logger.info("✅ Device registered after wallet import")
            } catch {
                Self.logger.warning("⚠️ Failed to register device (non-critical): \(error)")
                // Continue anyway - device registration can be retried
            }
            
            (wallet as? BarkWalletFFI)?.recordFreshOnchainStore()

            // Step 9: Start background progression services
            exitProgressionService?.start()
            roundProgressionService?.start()
            lightningClaimService?.start()
            
            // Step 10: Start wallet notification service
            if let transactionService = transactionService {
                walletNotificationService?.setTransactionService(transactionService)
                walletNotificationService?.start()
            }
            
            Self.logger.info("✅ Wallet imported successfully with backup restoration")
            backupService.discardPreservedDatabase()

            return result
            
        } catch {
            // ROLLBACK: Clean up any partial state on failure
            Self.logger.error("❌ Import failed, rolling back changes: \(error.localizedDescription)")
            
            // Rollback Step 3: Remove mnemonic from keychain if it was saved
            if mnemonicSaved {
                Self.logger.info("🔄 Rolling back: Removing mnemonic from keychain...")
                do {
                    try await securityService.removeMnemonic()
                    Self.logger.info("✅ Rollback: Mnemonic removed")
                } catch {
                    Self.logger.error("⚠️ Rollback failed: Could not remove mnemonic: \(error.localizedDescription)")
                }

                // Restore the iCloud KVS hash and local-evidence breadcrumb that
                // saveMnemonic() wrote. Without this, the next launch finds a
                // wallet hash but no seed and enters read-only mode.
                if let previousHash = preImportUbiquitousHash {
                    securityService.restoreUbiquitousHash(previousHash)
                    Self.logger.info("✅ Rollback: Restored pre-import wallet hash to iCloud KVS")
                } else {
                    securityService.deleteHashFromUbiquitousStore()
                    Self.logger.info("✅ Rollback: Removed wallet hash from iCloud KVS")
                }

                if !hadLocalWalletEvidence {
                    SecurityService.clearLocalWalletEvidence()
                    Self.logger.info("✅ Rollback: Cleared local wallet evidence breadcrumb")
                }
            }
            
            // Rollback Step 2a: Close the bark handle if Step 6 opened it, so the
            // database is not deleted under a live wallet and its daemon, and
            // `isWalletOpen` does not keep reporting a wallet that is gone. No
            // backup on the way out: the database being rolled back may belong
            // to another server (release review 2026-11-04).
            if let ffiWallet = wallet as? BarkWalletFFI, ffiWallet.isWalletOpen {
                Self.logger.info("🔄 Rolling back: Closing the wallet handle opened by the import...")
                await ffiWallet.shutdownWallet(backingUp: false)
            }

            // Rollback Step 2: remove the restored database and put back the
            // one it replaced, if there was one (range review 2026-11-16, I1)
            if backupRestored {
                Self.logger.info("🔄 Rolling back: Removing restored database, restoring the previous one if any...")
                do {
                    try backupService.rollBackUserBackupRestore()
                    Self.logger.info("✅ Rollback: Database state restored")
                } catch {
                    Self.logger.error("⚠️ Rollback failed: Could not remove database: \(error.localizedDescription)")
                }
            }
            
            // Ensure wallet is not marked as initialized
            isInitialized = false
            
            Self.logger.info("✅ Rollback complete - import state cleaned up")
            
            // Re-throw the original error
            throw error
        }
    }
    
    /// Import an existing wallet using a mnemonic phrase
    /// Validates the mnemonic and saves it to secure storage
    /// - Parameters:
    ///   - mnemonic: The BIP39 mnemonic phrase to import
    ///   - networkConfig: Optional network configuration. If nil, uses wallet's current networkConfig.
    func importWallet(mnemonic: String, networkConfig: NetworkConfig? = nil) async throws -> String {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        
        let trimmedMnemonic = mnemonic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMnemonic.isEmpty else {
            throw BarkErrorArke.commandFailed("Mnemonic phrase cannot be empty")
        }
        
        // Validate the mnemonic using SecurityService
        let validation = await securityService.validateMnemonic(trimmedMnemonic)
        
        switch validation {
        case .valid:
            // Mnemonic matches hash in SwiftData - this is a recovery
            Self.logger.info("✅ Mnemonic is valid and matches existing wallet hash - recovering wallet")
            
        case .validNoReference:
            // Valid BIP39 but no reference hash exists - this is a first import
            Self.logger.info("✅ Mnemonic is valid, proceeding with first-time import")
            
        case .invalid:
            throw BarkErrorArke.commandFailed("Invalid mnemonic phrase - doesn't match your wallet")
            
        case .invalidFormat:
            throw BarkErrorArke.commandFailed("Invalid recovery phrase - a word is misspelled or out of order, or the count is not 12 or 24")
        }
        
        // A link record names the wallet whose database is still in the
        // directory (the launch-check restore exit, Device_Linking.md §4.5).
        // Another phrase cannot be that wallet's: refuse before anything is
        // opened or written, with a message that says so. Without this, the
        // mismatch surfaces from BDK's descriptor check as a generic error
        // (adversarial pass 2026-11-17, F2).
        if let record = DeviceLinkStore.record() {
            if securityService.hashMnemonic(trimmedMnemonic) != record.walletHash {
                Self.logger.error("❌ Import refused: the phrase is not the one of the wallet still on this device")
                throw BarkErrorArke.phraseNotThisWallets
            }
            // The restore exit was offered on "blank KVS, no seed, same
            // account". Those inputs also hold for a moment while another
            // device has wiped and *recreated* the account's wallet and its
            // new hash and seed have not synced here yet; importing then
            // would write this wallet's seed back into the account's keychain
            // item, its hash into KVS and its database into the slot. Refuse
            // here, before the open, and again right before the seed write
            // below: the open is seconds of network work (DECIDED 2026-11-17,
            // range review F7 on the I1 fix; second gate from the pass on it).
            if Self.restoreExitBlocked(
                kvsHash: securityService.getUbiquitousHash(),
                mnemonicStatus: SecurityService.mnemonicKeychainStatus()
            ) {
                Self.logger.error("❌ Import refused: the iCloud account's wallet state changed since the launch check — re-detecting")
                throw BarkErrorArke.accountChangedSinceLaunchCheck
            }
        }

        // Use provided networkConfig or fall back to wallet's current config
        let config = networkConfig ?? wallet.networkConfig
        try await Self.refuseIfCustomServerPending(for: config)

        // Update the wallet's network configuration BEFORE importing: the FFI
        // derives its esplora URL from the stored config, so importing first
        // pairs the new network with the old network's esplora endpoint. The
        // previous value is put back on every refusal below, or the restore
        // exit would reopen pre-set to the wrong network.
        let previousConfig = wallet.networkConfig
        wallet.updateNetworkConfig(config)

        removeStaleWalletDirectoryIfMarked()
        // A parked database from an interrupted backup-file import belongs to
        // no one once this import succeeds; it is cleared below on success.
        // With a record and a stranded parked file (no live database beside
        // it, or a slot copy never confirmed by an open), the parked file IS
        // the linked wallet's database: put it back first, or the FFI would
        // create a fresh wallet over it or open the unconfirmed copy.
        let backupService = WalletBackupService(walletDirectory: wallet.walletDir)
        // First, so that a wrong file left live by an import killed midway does
        // not hide the parked original from the stranded check
        backupService.setAsideDatabaseWithoutWallet()
        if DeviceLinkStore.record() != nil, backupService.hasStrandedParkedDatabase {
            Self.logger.warning("⚠️ Stranded parked database found on a linked install — putting it back before the import")
            try? backupService.rollBackUserBackupRestore()
        }

        // An earlier phrase import that failed at the server may have left a
        // file that is no wallet; opening it as one made every retry fail.
        // Phrase-only on purpose: in `importWalletWithBackup` the live file is
        // the one the user picked, and one that is no wallet has to fail there
        // so the rollback returns this device's own database (rule 5). Again
        // here, because the one just put back may be such a leftover itself
        backupService.setAsideDatabaseWithoutWallet()

        // Import the wallet. Seed-only import: leftover wallet data from another
        // network is stale (nothing restored it deliberately - common on macOS,
        // where the container survives app reinstalls), and data from another
        // network cannot be the wallet being imported, so wipe it and retry
        // once; the fresh creating open recovers funds via the seed-recovery
        // scan. importWalletWithBackup deliberately does NOT do this: there a
        // mismatch means the user picked the wrong network for their backup
        // file and needs to see the error, not lose the restored copy.
        let result: String
        do {
            result = try await wallet.importWallet(
                network: config.networkType,
                arkServer: config.arkServerBaseURL,
                mnemonic: trimmedMnemonic
            )
        } catch BarkWalletFFIError.networkMismatch(let message) {
            // With a link record the directory is a linked wallet's database,
            // not stale leftovers: the launch-check restore exit reaches this
            // path with the network read from the local cache, and a wrong
            // network must surface, never wipe (range review 2026-11-16, I3)
            if DeviceLinkStore.record() != nil {
                Self.logger.error("❌ Existing wallet data belongs to another network than \(config.name, privacy: .public) (\(message)) and this install still links it — not wiping")
                wallet.updateNetworkConfig(previousConfig)
                throw BarkErrorArke.existingWalletOnAnotherNetwork(networkName: config.name)
            }
            Self.logger.warning("⚠️ Existing wallet data belongs to another network (\(message)) - wiping stale data and retrying import")
            try? await Task.sleep(nanoseconds: 500_000_000) // let Rust release sqlite handles
            try? FileManager.default.removeItem(at: wallet.walletDir)
            // Not caught again: a second mismatch surfaces as an error
            result = try await wallet.importWallet(
                network: config.networkType,
                arkServer: config.arkServerBaseURL,
                mnemonic: trimmedMnemonic
            )
        }

        // Second gate for the restore exit, right before the account-wide
        // writes: the open above took seconds, during which the account's
        // hash or seed may have arrived, or detection (which re-runs on a KVS
        // change) may already have closed this handle under us. Either way,
        // write nothing: close without backup, put the network back, and hand
        // back to detection.
        if DeviceLinkStore.record() != nil {
            let handleClosed = (wallet as? BarkWalletFFI).map { !$0.isWalletOpen } ?? false
            if handleClosed || Self.restoreExitBlocked(
                kvsHash: securityService.getUbiquitousHash(),
                mnemonicStatus: SecurityService.mnemonicKeychainStatus()
            ) {
                Self.logger.error("❌ Import aborted before the seed write: the account's wallet state changed during the open (handle closed: \(handleClosed)) — re-detecting")
                if let ffiWallet = wallet as? BarkWalletFFI, ffiWallet.isWalletOpen {
                    await ffiWallet.shutdownWallet(backingUp: false)
                }
                wallet.updateNetworkConfig(previousConfig)
                throw BarkErrorArke.accountChangedSinceLaunchCheck
            }
        }

        // Persist the network configuration so it's restored on next app launch
        NetworkConfigPersistence.save(config)
        
        // Save mnemonic to keychain and update device registration
        // Note: This also saves hash to NSUbiquitousKeyValueStore for cross-device detection
        do {
            try await securityService.handleSeedImport(trimmedMnemonic)
            Self.logger.info("✅ Mnemonic saved to keychain and device updated")
        } catch {
            Self.logger.error("⚠️ Failed to save mnemonic to keychain: \(error)")
            throw BarkErrorArke.commandFailed("Failed to secure mnemonic: \(error.localizedDescription)")
        }
        
        isInitialized = true
        freshWalletOrigin = .imported
        Self.logger.info("🌱 Fresh wallet origin: imported - transaction list shows skeleton until first sync completes")
        backupService.discardPreservedDatabase()

        // First backup only now: the database is this phrase's and the account
        // state was re-checked (range review 2026-11-16, I2; the FFI import no
        // longer backs up on its own)
        if let ffiWallet = wallet as? BarkWalletFFI {
            _ = await ffiWallet.backupWallet()
        }

        // A successful import is this install's link to the wallet
        // (Device_Linking.md §4.1); it supersedes any memory of having left
        DeviceLinkStore.recordLink(walletHash: securityService.hashMnemonic(trimmedMnemonic), replacingExisting: true)

        // Register device after wallet import (handleSeedImport saves the mnemonic
        // but leaves device registration to the coordinator). Hash computed from
        // the phrase, not read back from KVS (contract rule 28: a wallet whose
        // primary registration never ran opens read-only).
        do {
            let walletHash = securityService.hashMnemonic(trimmedMnemonic)
            let deviceService = ServiceContainer.shared.deviceRegistrationService
            // Import is a deliberate user action - it may claim primary
            // if no other device currently holds it
            try await deviceService.registerCurrentDevice(walletHash: walletHash, hasSeed: true, allowPrimaryClaim: true)
            Self.logger.info("✅ Device registered after wallet import")
        } catch {
            Self.logger.warning("⚠️ Failed to register device (non-critical): \(error)")
            // Continue anyway - device registration can be retried
        }

        (wallet as? BarkWalletFFI)?.recordFreshOnchainStore()

        // Start background progression services for imported wallet
        exitProgressionService?.start()
        roundProgressionService?.start()
        lightningClaimService?.start()
        
        // Start wallet notification service
        if let transactionService = transactionService {
            walletNotificationService?.setTransactionService(transactionService)
            walletNotificationService?.start()
        }
        
        return result
    }
    
    // MARK: - Wallet Creation

    /// Pure decision: does any account-level signal indicate an existing wallet?
    /// An `.unavailable` keychain read counts as NO signal on its own — a
    /// transiently unreadable keychain on a genuinely fresh install must not
    /// brick onboarding; the KVS hash and the left breadcrumb (this install
    /// removed a wallet locally, Device_Linking.md §2.1) still guard the
    /// dangerous cases. Extracted for testability.
    /// Pure guard for the launch-check restore exit: the import may proceed
    /// only while the account still shows no wallet at all. Any KVS hash
    /// (another wallet's or this one's, re-synced) or any keychain answer
    /// other than a definitive "not found" blocks; detection re-runs and
    /// routes the install correctly (linked again, mismatch, or the screen).
    nonisolated static func restoreExitBlocked(kvsHash: String?, mnemonicStatus: MnemonicKeychainStatus) -> Bool {
        if let kvsHash, !kvsHash.isEmpty { return true }
        return mnemonicStatus != .notFound
    }

    nonisolated static func accountHasWalletSignals(
        kvsHashPresent: Bool,
        mnemonicStatus: MnemonicKeychainStatus,
        leftBreadcrumbPresent: Bool
    ) -> Bool {
        if kvsHashPresent || leftBreadcrumbPresent {
            return true
        }
        if case .found = mnemonicStatus {
            return true
        }
        return false
    }

    /// Create a new wallet with a randomly generated mnemonic
    /// Saves the mnemonic to secure storage and syncs hash via iCloud KVS
    /// - Parameters:
    ///   - networkConfig: Optional network configuration. If nil, uses wallet's current networkConfig.
    /// The account can name a custom Ark server whose full config has not
    /// reached this device yet (the id and the JSON are separate iCloud keys).
    /// Creating or importing with any *other* config in that window would
    /// write it over the account's and, on the device that holds the custom
    /// wallet, point a working database at the wrong server
    /// (Ark_Server_Selection.md §4.2). Entering the same custom server is fine:
    /// it supplies the missing details.
    /// bark's refusal when a database's pinned server (or mailbox) key differs
    /// from the server it is pointed at: "Server public key has changed. You
    /// should exit all your VTXOs!" / "Server mailbox public key has changed."
    /// (`bark/src/lib.rs` at `bark-0.8.0`). The FFI delivers it as text.
    static func isServerKeyMismatch(_ error: Swift.Error) -> Bool {
        let text = "\(error) \(error.localizedDescription)"
        return text.localizedCaseInsensitiveContains("public key has changed")
    }

    static func refuseIfCustomServerPending(for config: NetworkConfig) async throws {
        // Reads iCloud directly: on a fresh device the launch-time sync has
        // not run yet when the user creates or imports
        if let pending = await NetworkConfigPersistence.accountPendingCustomServerId(), pending != config.id {
            Self.logger.error("❌ Refusing to use \(config.id) while the account's custom server \(pending) has not synced")
            throw BarkErrorArke.customServerConfigPending(host: NetworkConfig.hostFromCustomId(pending) ?? pending)
        }
    }

    func createWallet(networkConfig: NetworkConfig? = nil) async throws -> String {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }

        // This install still links a wallet (the launch-check screen's cases,
        // Device_Linking.md §4.5): its database may be the only copy of that
        // wallet's offchain state after a wipe elsewhere, and the FFI create
        // removes the directory. Remove or restore first.
        if DeviceLinkStore.record() != nil {
            Self.logger.error("❌ createWallet refused: this install still holds a linked wallet")
            throw BarkErrorArke.walletStillOnDevice
        }
        // One wallet per iCloud account: refuse creation when any account-level
        // wallet signal exists. Creating would overwrite the synchronizable seed
        // in iCloud Keychain account-wide — unrecoverable without a written-down
        // recovery phrase. Linking or import are the only valid paths here
        // (Device_Linking.md).
        if Self.accountHasWalletSignals(
            kvsHashPresent: securityService.getUbiquitousHash() != nil,
            mnemonicStatus: SecurityService.mnemonicKeychainStatus(),
            leftBreadcrumbPresent: DeviceLinkStore.left() != nil
        ) {
            Self.logger.error("❌ createWallet refused: this iCloud account already has a wallet")
            throw BarkErrorArke.walletAlreadyOnAccount
        }

        let overallStartTime = CFAbsoluteTimeGetCurrent()
        Self.logger.info("⏱️ [PROFILE] Starting wallet creation")
        Self.logger.debug("WalletManager.createWallet name: \(networkConfig?.name ?? "none")")
        Self.logger.debug("WalletManager.createWallet arkServerBaseURL: \(networkConfig?.arkServerBaseURL ?? "none")")
        Self.logger.debug("WalletManager.createWallet esploraBaseURL: \(networkConfig?.esploraBaseURL ?? "none")")
        
        // Execute creation through task manager for deduplication
        return try await taskManager.execute(key: "createWallet") {
            var stepStartTime = CFAbsoluteTimeGetCurrent()
            
            // Use provided networkConfig or fall back to wallet's current config
            let config = networkConfig ?? wallet.networkConfig
            try await Self.refuseIfCustomServerPending(for: config)

            // Update the wallet's network configuration to match what is about to be created.
            // Persisting it waits until the FFI create succeeds (below), like the two
            // import paths: with a user-entered server a config whose server never
            // answered must not become the launch-time config.
            wallet.updateNetworkConfig(config)

            Self.logger.info("⏱️ [PROFILE] Config setup took \(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - stepStartTime))s")

            // The FFI create removes an existing directory itself; this only
            // clears the marker (and removes the directory a step earlier)
            self.removeStaleWalletDirectoryIfMarked()

            // FFI wallet creation (mnemonic generation + Rust wallet setup)
            stepStartTime = CFAbsoluteTimeGetCurrent()
            let mnemonic = try await wallet.createWallet(
                network: config.networkType,
                arkServer: config.arkServerBaseURL
            )
            let walletCreationTime = CFAbsoluteTimeGetCurrent() - stepStartTime
            Self.logger.info("⏱️ [PROFILE] FFI wallet.createWallet() took \(String(format: "%.3f", walletCreationTime))s")
            Self.logger.info("✅ New wallet created successfully on \(config.name, privacy: .public)")

            // Persist the network configuration so it's restored on next app launch
            NetworkConfigPersistence.save(config)

            // Save mnemonic to keychain (this also saves hash to NSUbiquitousKeyValueStore)
            stepStartTime = CFAbsoluteTimeGetCurrent()
            do {
                try await self.securityService.saveMnemonic(mnemonic)
                let keychainTime = CFAbsoluteTimeGetCurrent() - stepStartTime
                Self.logger.info("⏱️ [PROFILE] securityService.saveMnemonic() took \(String(format: "%.3f", keychainTime))s")
                Self.logger.info("✅ Mnemonic saved to keychain and hash synced via iCloud KVS")
            } catch {
                Self.logger.error("⚠️ Failed to save mnemonic to keychain: \(error)")
                throw BarkErrorArke.commandFailed("Failed to secure mnemonic: \(error.localizedDescription)")
            }
            
            self.isInitialized = true
            self.freshWalletOrigin = .created
            Self.logger.info("🌱 Fresh wallet origin: created - transaction list will skip the initial-sync skeleton")

            // Creation is this install's link to the wallet (Device_Linking.md §4.1)
            DeviceLinkStore.recordLink(walletHash: self.securityService.hashMnemonic(mnemonic), replacingExisting: true)

            // Register this device for the new wallet. Creation is the explicit user
            // action that claims primary - detection paths never do, so this must not
            // be left to the view layer's registerDeviceIfNeeded()
            // Hash computed from the new phrase, not read back from KVS
            // (contract rule 28: a wallet whose primary registration never
            // ran opens read-only, so this registration must not depend on
            // a store read that can be nil without an iCloud account)
            do {
                let walletHash = self.securityService.hashMnemonic(mnemonic)
                let deviceService = ServiceContainer.shared.deviceRegistrationService
                try await deviceService.registerCurrentDevice(walletHash: walletHash, hasSeed: true, allowPrimaryClaim: true)
                Self.logger.info("✅ Device registered as primary after wallet creation")
            } catch {
                Self.logger.warning("⚠️ Failed to register device (non-critical): \(error)")
                // Continue anyway - the view layer's registerDeviceIfNeeded() retries,
                // and a missing primary is recoverable via the promote flow
            }

            (wallet as? BarkWalletFFI)?.recordFreshOnchainStore()

            // Start background progression services for new wallet
            stepStartTime = CFAbsoluteTimeGetCurrent()
            self.exitProgressionService?.start()
            self.roundProgressionService?.start()
            self.lightningClaimService?.start()
            
            // Start wallet notification service
            if let transactionService = self.transactionService {
                self.walletNotificationService?.setTransactionService(transactionService)
                self.walletNotificationService?.start()
            }
            let servicesTime = CFAbsoluteTimeGetCurrent() - stepStartTime
            Self.logger.info("⏱️ [PROFILE] Service initialization took \(String(format: "%.3f", servicesTime))s")
            
            let totalTime = CFAbsoluteTimeGetCurrent() - overallStartTime
            Self.logger.info("⏱️ [PROFILE] Total wallet creation took \(String(format: "%.3f", totalTime))s")
            
            return mnemonic
        }
    }
    
    // MARK: - Wallet Closing
    
    /// Close the current wallet without deleting it
    /// Shuts down all services and clears state, but preserves wallet files on disk
    /// Useful for device migration or switching wallets without deletion
    func closeWallet() async throws {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        
        Self.logger.info("🔒 [WalletManager] Closing wallet...")
        
        // Step 1: Reset manager state (stops services, clears caches)
        Self.logger.debug("   Step 1: Resetting manager state...")
        await resetManagerState()
        
        // Step 2: Unregister from push notifications
        #if os(iOS)
        Self.logger.debug("   Step 2: Unregistering from push notifications...")
        await unregisterFromPushNotifications(upTo: Self.relayUnregisterLimit)
        #endif
        
        // Step 3: Give services time to settle
        Self.logger.debug("   Step 3: Waiting for services to settle...")
        try? await Task.sleep(nanoseconds: 500_000_000) // 500ms
        
        // Step 4: Shutdown wallet (FFI cleanup, backup, resource release)
        Self.logger.debug("   Step 4: Shutting down wallet FFI...")
        if let ffiWallet = wallet as? BarkWalletFFI {
            await ffiWallet.shutdownWallet()
        } else {
            // Mock wallet - just clear the reference
            Self.logger.debug("   Mock wallet detected - skipping FFI shutdown")
        }
        
        Self.logger.info("✅ Wallet closed successfully")
    }
    
    // MARK: - Wallet Deletion

    /// Suspends or resumes the opportunistic backups (app background hook,
    /// manual button) for the duration of a deletion. The delete view sets it
    /// before the cleanup service starts and clears it when the flow ends,
    /// whatever the outcome: the full wipe empties the backup slot long before
    /// the FFI handle is cleared (two network calls sit in between), and an
    /// app switch in that window would otherwise back the deleted wallet up
    /// again. Clearing it on success matters too — the FFI object outlives the
    /// handle and serves the next wallet created in this process. The same
    /// call sets `isDeletionInProgress`, which makes `refresh()` skip and
    /// the seeding funnels return for the same window, and suspends device
    /// registration so a detection-path registration cannot re-create the
    /// mirror entry and row after the cleanup's unregister
    /// (`Features/Wallet_Deletion_Ghost_Hardening.md`). One switch, one
    /// `defer` in the delete view, four readers.
    func setWalletDeletionInProgress(_ inProgress: Bool) {
        isDeletionInProgress = inProgress
        (wallet as? BarkWalletFFI)?.opportunisticBackupsSuspended = inProgress
        ServiceContainer.shared.deviceRegistrationService.registrationSuspended = inProgress
    }

    /// Delete the current wallet and reset all manager state
    /// Note: Mnemonic deletion is handled separately by the caller (DeleteWalletSettingView)
    /// to allow for intelligent deletion strategies based on device registry
    /// - Parameter scope: the scope the cleanup service actually ran with
    ///   (`DeletionSummary.scope`). On `.everywhere` the FFI shutdown skips its
    ///   final backup: the cleanup service emptied the iCloud Drive backup slot
    ///   one step earlier, and the backup would put the deleted wallet's
    ///   database straight back (contract rule 17).
    func deleteWallet(scope: DeletionScope) async throws -> String {
        try await withBackgroundActivityAssertion("wallet-file-deletion") {
            try await performDeleteWallet(scope: scope)
        }
    }

    private func performDeleteWallet(scope: DeletionScope) async throws -> String {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        
        // Execute deletion through task manager for deduplication
        return try await taskManager.execute(key: "deleteWallet") {
            Self.logger.info("🗑️ [WalletManager] Starting wallet deletion...")

            let closingWallet = wallet as? BarkWalletFFI
            closingWallet?.beginClose(backingUp: scope == .localOnly)
            defer { closingWallet?.endClose() }

            // The seed is gone by now. Marked before anything can take time,
            // so an app quit from here on leaves no folder that makes every
            // import of another phrase fail. Not for a local-only deletion:
            // the account keeps that wallet, and this folder could be opened
            // again.
            if scope == .everywhere {
                SecurityService.recordStaleWalletDirectory()
                SecurityService.clearLocalWalletEvidence()
            }
            
            // ✅ NEW: Reset manager state FIRST to prevent any operations during deletion
            Self.logger.debug("   Step 1: Resetting manager state...")
            await self.resetManagerState()

            // Clear local notifications and Live Activities before the services
            // that own them are torn down
            Self.logger.debug("   Step 2: Clearing local notifications and Live Activities...")
            await self.clearLocalNotificationsAndLiveActivities()

            // ✅ Unregister from push notifications before deletion
            #if os(iOS)
            Self.logger.debug("   Step 3: Unregistering from push notifications...")
            await self.unregisterFromPushNotifications(upTo: Self.relayUnregisterLimit)
            #endif

            // ✅ NEW: Give services time to release any resources
            Self.logger.debug("   Step 4: Waiting for services to settle...")
            try? await Task.sleep(nanoseconds: 500_000_000) // 500ms

            if scope == .localOnly, closingWallet?.isWalletOpen == true { await self.waitBeforeFinalBackup() }

            // Full wipe: shut the FFI down here, without the final backup. The
            // FFI's own deleteWallet() then finds the handle already nil and its
            // shutdown returns at the first guard, so the daemon stop
            // runs once. Local-only deletion keeps the default shutdown inside
            // deleteWallet(), backup included.
            if scope == .everywhere, let ffiWallet = wallet as? BarkWalletFFI {
                Self.logger.info("   Step 5a: Shutting down wallet FFI without a final backup (full wipe)...")
                await ffiWallet.shutdownWallet(backingUp: false)
            }

            // Now delete the wallet (this handles FFI cleanup internally). One
            // retry after a short pause: the import path sleeps the same
            // 500 ms before its own directory removal to let Rust release
            // its SQLite handles, and that is the one plausible cause of a
            // failure here. By this point the cleanup service has already
            // committed the account-side deletion, so the caller routes on
            // regardless; the error is logged for the export and rethrown
            // so the view can clear the local evidence itself.
            Self.logger.debug("   Step 5: Deleting wallet files...")
            let result: String
            do {
                result = try await wallet.deleteWallet()
            } catch {
                Self.logger.error("⚠️ Wallet file deletion failed once, retrying after 500 ms: \(error.localizedDescription)")
                try? await Task.sleep(nanoseconds: 500_000_000)
                do {
                    result = try await wallet.deleteWallet()
                } catch {
                    Self.logger.error("❌ Wallet file deletion failed after the retry — account-side deletion is already complete, routing continues: \(error.localizedDescription)")
                    throw error
                }
            }

            // Clear this device's local network-config cache only. The iCloud
            // copy is account-shared state: whether it survives is a strategy
            // decision owned by WalletDataCleanupService (full wipe clears it,
            // local-only deletion keeps it for the other devices — clearing it
            // here stranded a live secondary on mainnet, 2026-08-20; contract
            // rule 21)
            Self.logger.debug("   Step 6: Clearing local network configuration cache...")
            NetworkConfigPersistence.clearLocal()

            SecurityService.clearStaleWalletDirectory()

            // Clear the local wallet evidence breadcrumb (files are gone; the caller
            // handles mnemonic deletion, which clears it again - harmless)
            SecurityService.clearLocalWalletEvidence()
            
            // Note: Mnemonic deletion is now handled by the caller (DeleteWalletSettingView)
            // This allows for intelligent deletion strategies based on device registry
            
            Self.logger.info("✅ Wallet deleted and manager state reset")
            return result
        }
    }
    
    // MARK: - Private Helpers

    /// A deletion that completed account-side but could not remove the bark
    /// directory marks it stale (`SecurityService.recordStaleWalletDirectory`).
    /// Every path that brings a wallet onto this device removes that leftover
    /// first: bark refuses to open a database whose fingerprint does not match
    /// the phrase ("incorrect mnemonic"), so an import of a different phrase
    /// would otherwise fail on every attempt. Never touches an unmarked
    /// directory — a database with no readable seed can also be a transiently
    /// unreadable keychain, and that database holds offchain state the seed
    /// cannot reproduce.
    private func removeStaleWalletDirectoryIfMarked() {
        guard SecurityService.hasStaleWalletDirectory(), let wallet else { return }

        do {
            if FileManager.default.fileExists(atPath: wallet.walletDir.path) {
                try FileManager.default.removeItem(at: wallet.walletDir)
            }
            Self.logger.notice("🧹 Removed the stale wallet directory left by a failed deletion teardown")
            SecurityService.clearStaleWalletDirectory()
        } catch {
            // Keep the marker: the next attempt tries again, and the FFI's own
            // open will report the mismatch if it is still there
            Self.logger.error("❌ Stale wallet directory could not be removed: \(error.localizedDescription)")
        }
    }

    /// Cancel pending local notifications and end any Live Activity so they
    /// don't outlive the wallet: a pending "Time to Refresh" or exit check-in
    /// reminder would otherwise fire for a wallet that no longer exists, and
    /// a stale exit activity would linger on the lock screen. Push
    /// notifications are handled separately by unregisterFromPushNotifications.
    private func clearLocalNotificationsAndLiveActivities() async {
        vtxoRefreshService?.cancelScheduledNotification()

        #if os(iOS)
        await ExitProgressionNotifications.shared.cancelAllCheckInReminders()
        #endif

        #if canImport(ActivityKit) && os(iOS)
        await exitProgressionService?.endLiveActivityImmediately()
        #endif

        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    /// Gets the wallet directory path
    private func getWalletDirectory() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        
        return appSupport
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "GBKS.Arke")
            .appendingPathComponent("bark-data-ffi")
    }
    
    /// Reset all manager and service state after wallet deletion or close.
    /// Stops background services and clears in-memory state — and **only**
    /// in-memory state: SwiftData rows are CloudKit-mirrored, so deleting them
    /// here replicates account-wide. This method used to call
    /// `clearTransactionModels()` and delete the persisted balances, which on a
    /// local-only deletion destroyed every transaction row, and with it (via
    /// `.cascade`) every tag and contact assignment in the account — the
    /// primary's activity list went blank while the deletion was supposed to
    /// touch this device alone (2026-09-23; contract rule 23, same fault class
    /// as rules 19 and 21). Row deletion belongs to `WalletDataCleanupService`,
    /// which owns the strategy and already wipes both on a full wipe.
    private func resetManagerState() async {
        // Stop all background services
        exitProgressionService?.stop()
        roundProgressionService?.stop()
        vtxoRefreshService?.stop()
        lightningClaimService?.stop()
        walletNotificationService?.stop()
        
        // Reset coordinator state
        isInitialized = false
        error = nil
        isRefreshing = false
        hasLoadedOnce = false
        closeGeneration += 1
        walletOpenFailed = false
        isFirstRefreshAfterOpen = false
        processStateService?.clearConnectionVerdict()
        freshWalletOrigin = nil
        hasEverSyncedSuccessfully = false
        // The relay verdict belongs to the deleted wallet's server; the next
        // wallet in this process (rule 20 routes onboarding here) may be on
        // a served one
        pushUnavailableForServer = false
        UserDefaults.standard.removeObject(forKey: UserDefaults.initialSyncCompletedKey)

        // Reset balance service state (in-memory; the persisted rows are the
        // account's and are wiped by WalletDataCleanupService on a full wipe)
        balanceService?.resetBalancesInMemory()

        // Reset transaction service state. `transactions` is a computed fetch
        // from SwiftData, so there is no in-memory list to clear — and the rows
        // must stay. Post-deletion routing sends a local-only delete to the
        // rejoin screen and a full wipe to onboarding (contract rule 20), so no
        // transaction list is presented from here either way.
        transactionService?.error = nil
        transactionService?.hasLoadedTransactions = false

        // Reset address service state
        addressService?.arkAddress = ""
        addressService?.onchainAddress = ""
        addressService?.error = nil

        // Reset the onchain transaction list and the merged
        // list built from it. Both are in-memory and were the one piece of
        // wallet state that survived deletion: the next merge re-persisted
        // the deleted wallet's onchain rows into the newly created wallet
        // (contract rule 17; 2026-10-14 field case)
        onchainTransactionService?.resetTransactions()
        unifiedTransactionService?.resetMergedTransactions()

        // Clear in-memory exit state (persistent exit history is cleared by
        // WalletDataCleanupService during wallet deletion)
        exitStore.clear()
        
        Self.logger.info("🔄 All manager and service state reset")
    }
    
    /// Lightweight reset for device migration - stops services but preserves SwiftData
    /// This is used when demoting from primary to secondary device
    /// We want to close the wallet file but keep transaction history, tags, and contacts
    /// Internal access to allow calling from WalletManager.swift
    func resetManagerStateForMigration() async {
        Self.logger.info("🔄 [WalletManager] Resetting state for migration (preserving SwiftData)...")
        
        // Stop all background services. A demoted device no longer holds the
        // wallet that a pending "Time to Refresh" reminder or an exit
        // check-in reminder was scheduled for, so drop both along with the
        // services (deletion does the same in
        // clearLocalNotificationsAndLiveActivities; the check-in half was
        // missing until 2026-12-19, fault-class pass 2026-11-23).
        exitProgressionService?.stop()
        roundProgressionService?.stop()
        vtxoRefreshService?.cancelScheduledNotification()
        #if os(iOS)
        await ExitProgressionNotifications.shared.cancelAllCheckInReminders()
        #endif
        vtxoRefreshService?.stop()
        lightningClaimService?.stop()
        walletNotificationService?.stop()
        
        // Reset coordinator state
        isInitialized = false
        error = nil
        isRefreshing = false
        hasLoadedOnce = false
        closeGeneration += 1
        walletOpenFailed = false
        isFirstRefreshAfterOpen = false
        processStateService?.clearConnectionVerdict()
        freshWalletOrigin = nil

        // DON'T reset balance service state - secondary device needs to display balances
        // The ReadOnlyBalanceService will take over and use the existing in-memory data
        // or reload from SwiftData/CloudKit if needed
        
        // Reset transaction service state (in-memory only - DO NOT clear SwiftData)
        transactionService?.error = nil
        transactionService?.hasLoadedTransactions = false
        
        // DON'T reset address service state - secondary device needs to display addresses
        // The ReadOnlyAddressService will load addresses from SwiftData/CloudKit
        // Addresses are just display strings for receiving, no wallet needed
        addressService?.error = nil
        
        // Note: We deliberately preserve:
        // - Balance data (balances display via ReadOnlyBalanceService from CloudKit)
        // - Address data (addresses display via ReadOnlyAddressService from CloudKit)
        // - Transaction data (already in SwiftData, synced via CloudKit)
        // - Tags and contacts (managed by ServiceContainer, synced via CloudKit)
        // Secondary devices are just viewers - they need all this data to display properly
        
        Self.logger.info("🔄 Manager state reset for migration (SwiftData preserved, display data retained)")
    }
}
