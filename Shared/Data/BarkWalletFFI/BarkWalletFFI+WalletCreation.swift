//
//  BarkWalletFFI+WalletCreation.swift
//  Arke
//
//  Wallet creation and import operations
//  Handles new wallet creation, mnemonic-based import, and wallet deletion
//
//  Created by Christoph on 4/20/26.
//

import Foundation
import Bark
import os

// MARK: - Import recovery retry decision

/// The pure decision for a seed-only import's creating open
/// (Docs/Initialization/Launch_Sequence_Contract.md, rule 2): bark starts
/// the recovery from seed only on the open that creates the wallet locally.
/// A recovery that could not start is swallowed into `.failed` with no
/// re-start API, so that outcome while attempts remain means wipe the
/// seconds-old database and redo the creating open. Since bark 0.9.0 the
/// recovery can also park `.inProgress` and resume on every sync; that is a
/// started recovery, so the wallet is kept (bindings v0.28.0,
/// Docs/Migrations/Bark-0.27.0-to-0.28.0/README.md, DECIDED 2026-11-20).
enum ImportRecoveryLogic {

    static let maxAttempts = 3

    /// What `recoveryStatus()` reported after the creating open, without
    /// the Bark types so the decision stays testable.
    enum RecoveryOutcome: Equatable {
        /// Nothing was attempted. Not expected on a creating open with
        /// `skipRecovery: false`; treated like `.failed`.
        case notRun
        /// The recovery could not be started or read back.
        case failed(message: String)
        /// Started, parked before it was done; bark resumes it on every sync.
        case inProgress
        /// Ran to the end; the report is final.
        case completed
    }

    enum Decision: Equatable {
        /// The creating open started the recovery — keep the wallet.
        case accept
        /// Recovery never started, attempts remain — wipe the database and reopen.
        case wipeAndRetry
        /// Recovery never started, attempts exhausted — keep the wallet
        /// anyway. VTXOs still pending in the regular mailbox arrive via
        /// sync; round-received ones stay missing until a future recovery
        /// succeeds.
        case acceptWithoutRecovery
    }

    static func decision(outcome: RecoveryOutcome, attempt: Int, maxAttempts: Int = Self.maxAttempts) -> Decision {
        switch outcome {
        case .completed, .inProgress:
            return .accept
        case .notRun, .failed:
            return attempt >= maxAttempts ? .acceptWithoutRecovery : .wipeAndRetry
        }
    }

    /// Whether the post-open `recoverVtxos` retry passes may run. bark 0.9.0
    /// refuses `recoverVtxos` while a recovery from seed is being driven,
    /// and an in-progress recovery is driven by every sync, so the passes
    /// run only on a final report. The widened-gap `foreign` pass is lost
    /// for in-progress imports (Tier 4 follow-up).
    static func shouldRetryAfterOpen(outcome: RecoveryOutcome) -> Bool {
        outcome == .completed
    }

    /// One `recoverVtxos` call to make after a completed scan: which ids,
    /// and with what gap-limit override (nil = the wallet's configured limit).
    struct RetryPass: Equatable {
        enum Bucket: String {
            case failed
            case foreign
        }
        let bucket: Bucket
        let vtxoIds: [String]
        let gapLimit: UInt32?
    }

    /// `failed` ids retry as-is — per-VTXO transient errors, the configured
    /// scan already proved ownership. `abandoned` ids (bark 0.9.0: given up
    /// after 40 undecided attempts, still locked, explicitly retryable via
    /// `recoverVtxos`) join that pass; the two buckets differ only in how
    /// often bark already tried. `foreign` ids retry with a widened gap
    /// limit — foreign means no key was derivable within the configured
    /// limit, so only a wider scan can prove they're ours (v0.24+). The two
    /// passes stay separate: merging them would make every transient
    /// failure pay the widened scan's worst case.
    static func retryPasses(failedIds: [String], abandonedIds: [String] = [], foreignIds: [String], widenedGapLimit: UInt32) -> [RetryPass] {
        var passes: [RetryPass] = []
        var seen = Set<String>()
        let retryable = (failedIds + abandonedIds).filter { seen.insert($0).inserted }
        if !retryable.isEmpty {
            passes.append(RetryPass(bucket: .failed, vtxoIds: retryable, gapLimit: nil))
        }
        if !foreignIds.isEmpty {
            passes.append(RetryPass(bucket: .foreign, vtxoIds: foreignIds, gapLimit: widenedGapLimit))
        }
        return passes
    }
}

extension BarkWalletFFI {
    
    // MARK: - Wallet Creation
    
    func createWallet(network: String? = nil, arkServer: String? = nil) async throws -> String {
        print("🔍 BarkWalletFFI.createWallet network: \(network ?? "none")")
        
        
        // Preview mode handling
        if isPreview {
            print("⚠️ Preview mode - using mock wallet creation")
            return "Mock: Wallet created (preview mode)"
        }
        
        // ✅ NEW: Verify clean state before creating
        print("🔍 Step 0: Verifying clean state before wallet creation...")
        
        // Ensure no wallet is currently loaded
        if wallet != nil {
            print("⚠️ Warning: Existing wallet instance found, clearing...")
            await shutdownWallet()
        }
        
        let fileManager = FileManager.default
        
        // ✅ NEW: If directory exists from previous wallet, remove it
        if fileManager.fileExists(atPath: walletDir.path) {
            print("⚠️ Old wallet directory exists, removing before creation...")
            do {
                try fileManager.removeItem(at: walletDir)
                print("✅ Old directory removed")
                
                // Brief pause to ensure filesystem has processed the deletion
                try? await Task.sleep(nanoseconds: 200_000_000) // 200ms
            } catch {
                print("❌ Failed to remove old directory: \(error)")
                throw BarkWalletFFIError.configurationError("Cannot create wallet: old directory exists and cannot be removed")
            }
        }
        
        // Generate a new mnemonic (12 words)
        let mnemonic = try generateMnemonic()
        
        // Never log the mnemonic itself - debug logs get exported and shared.
        print("🔍 [DEBUG] Generated mnemonic word count: \(mnemonic.split(separator: " ").count)")
        
        // Use the provided config or override with custom params.
        // Network is passed separately to the FFI as of Bark 0.11.
        let finalConfig: Config
        let net: Network
        if let network = network, let arkServer = arkServer {
            guard let ffiNetwork = Self.convertToFFINetwork(network) else {
                throw BarkWalletFFIError.configurationError("Invalid network type: \(network)")
            }
            net = ffiNetwork
            finalConfig = Self.makeConfig(from: networkConfig, serverAddressOverride: arkServer)
        } else {
            finalConfig = config
            net = ffiNetwork
        }

        print("🔧 Creating wallet with FFI...")
        print("   Network: \(net)")
        print("   Ark Server: \(finalConfig.serverAddress)")
        print("   Esplora Server: \(finalConfig.esploraAddress ?? "none")")
        print("   networkConfig.esploraBaseURL: \(networkConfig.esploraBaseURL)")
        print("   Data dir: \(datadir)")
        
        // ✅ ENHANCED: Better directory preparation
        print("🔍 Step 1: Preparing data directory...")
        if !fileManager.fileExists(atPath: datadir) {
            print("   Creating data directory...")
            do {
                #if os(macOS)
                let attributes: [FileAttributeKey: Any] = [
                    .posixPermissions: NSNumber(value: 0o755)
                ]
                try fileManager.createDirectory(
                    atPath: datadir,
                    withIntermediateDirectories: true,
                    attributes: attributes
                )
                #else
                try fileManager.createDirectory(
                    atPath: datadir,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
                #endif
                print("   ✅ Data directory created successfully")
            } catch {
                let errorMsg = "Failed to create data directory: \(error.localizedDescription)"
                print("   ❌ \(errorMsg)")
                throw BarkWalletFFIError.configurationError(errorMsg)
            }
        } else {
            print("   ✅ Data directory already exists")
        }
        
        // Verify directory is writable
        let testFile = walletDir.appendingPathComponent(".write-test-\(UUID().uuidString)")
        do {
            try "test".write(to: testFile, atomically: true, encoding: .utf8)
            try fileManager.removeItem(at: testFile)
            print("   ✅ Data directory is confirmed writable")
        } catch {
            let errorMsg = "Data directory is not writable: \(error.localizedDescription)"
            print("   ❌ \(errorMsg)")
            throw BarkWalletFFIError.configurationError(errorMsg)
        }
        
        // Create wallet using FFI
        print("🔍 Step 2: Creating wallet with FFI...")
        do {
            print("   About to call Wallet.open()...")

            // Create onchain wallet directory
            print("   Creating onchain wallet...")
            let bdkDataDir = walletDir.appendingPathComponent("bdk", isDirectory: true)
            
            // Clean up legacy BDK files from root directory
            let legacyBDKFile = walletDir.appendingPathComponent("bdk_wallet.db")
            if fileManager.fileExists(atPath: legacyBDKFile.path) {
                print("   ⚠️ Found legacy BDK database at root, cleaning up...")
                try? fileManager.removeItem(at: legacyBDKFile)
                ["bdk_wallet.db-journal", "bdk_wallet.db-wal", "bdk_wallet.db-shm"].forEach { suffix in
                    let file = walletDir.appendingPathComponent(suffix)
                    try? fileManager.removeItem(at: file)
                }
                print("   ✅ Legacy BDK files cleaned up")
            }
            
            // Ensure BDK directory exists
            if !fileManager.fileExists(atPath: bdkDataDir.path) {
                try fileManager.createDirectory(at: bdkDataDir, withIntermediateDirectories: true)
                print("   Created BDK data directory: \(bdkDataDir.path)")
            }
            
            // Use Bark's built-in BDK wallet
            let builtInWallet = try await OnchainWallet.default(
                network: net,
                mnemonic: mnemonic,
                config: finalConfig,
                datadir: bdkDataDir.path
            )
            print("   ✅ Built-in onchain wallet created")

            // Create Bark wallet with built-in onchain capabilities.
            // A single Wallet.open must perform the local creation itself: a
            // prior initWallet() call writes the properties row first, which
            // makes this a "subsequent" open and permanently disables bark's
            // seed-recovery scan (gated on the open that creates the wallet).
            // createWithoutServer is false: bark pins the server's pubkey in the
            // wallet database at creation, and a wallet created without the server
            // pins whatever answers at that address later. With user-entered server
            // URLs that must fail here instead (Ark_Server_Selection.md §4.5,
            // DECIDED 2026-10-29). Creation therefore needs the server once.
            let newWallet = try await openLeavingNoTraces {
                try await Wallet.open(
                    network: net,
                    mnemonicOrSeed: mnemonic,
                    config: finalConfig,
                    args: WalletOpenArgs(
                        datadir: datadir,
                        onchain: builtInWallet,
                        createIfNotExists: true,
                        createWithoutServer: false,
                        // Freshly generated seed - nothing to recover, and the scan
                        // would block creation on a network round-trip.
                        skipRecovery: true
                    )
                )
            }
            
            self.wallet = newWallet
            self.onchainWallet = builtInWallet
            self.cachedMnemonic = mnemonic
            secureWalletFilePermissions()
            
            // Check if Bark wallet data exists
            let barkWalletFiles = ["bark.sqlite", "db.sqlite"]
            for file in barkWalletFiles {
                let filePath = (datadir as NSString).appendingPathComponent(file)
                let exists = fileManager.fileExists(atPath: filePath)
                if exists {
                    if let attrs = try? fileManager.attributesOfItem(atPath: filePath),
                       let size = attrs[.size] as? Int64 {
                        Self.logger.debug("Found Bark file: \(file) (\(size) bytes)")
                    }
                }
            }
            
            print("✅ Wallet created successfully")
            
            // DIAGNOSTIC: Compare wallet state immediately after creation vs opening
            await printWalletState(newWallet, context: "After Wallet.create()")
            
            // Try immediate arkInfo() call before waiting
            print("🔍 [DIAGNOSTIC] Immediate arkInfo() check after creation...")
            if let immediateArkInfo = await newWallet.arkInfo() {
                print("✅ [SURPRISE] Server connected IMMEDIATELY after creation!")
                print("   Round interval: \(immediateArkInfo.roundIntervalSecs)s")
            } else {
                print("⚠️ [DIAGNOSTIC] No immediate server connection after creation")
            }
            
            // Try calling sync() to see if that establishes connection
            print("🔍 [DIAGNOSTIC] Attempting wallet.sync() to establish connection...")
            do {
                try await newWallet.sync()
                print("✅ [DIAGNOSTIC] sync() completed successfully")
                
                // Check connection again after sync
                if let postSyncArkInfo = await newWallet.arkInfo() {
                    print("✅ [DIAGNOSTIC] Server connected after sync()!")
                    print("   Round interval: \(postSyncArkInfo.roundIntervalSecs)s")
                } else {
                    print("⚠️ [DIAGNOSTIC] Still no connection even after sync()")
                }
            } catch {
                print("❌ [DIAGNOSTIC] sync() failed: \(error)")
            }
            
            // DIAGNOSTIC: Check if wallet has server connection immediately after creation
            print("🔍 [DIAGNOSTIC] Now starting connection polling...")
            let connected = await waitForServerConnection(intervalSeconds: 1.0, timeoutSeconds: 60.0)
            if connected {
                print("✅ [DIAGNOSTIC] Wallet has server connection after creation")
            } else {
                print("⚠️ [DIAGNOSTIC] Wallet created but NO server connection after 20s")
                print("💡 [HINT] Server connection may need to be established separately")
                print("   Possible reasons:")
                print("   1. Connection happens lazily on first server operation")
                print("   2. Network not ready at wallet creation time")
                print("   3. forceRescan parameter doesn't trigger connection")
                print("   4. Server connection requires explicit initialization")
                print("   5. New wallet needs additional initialization step")
                
                // Try one more thing: call maintenance to see if that helps
                print("🔍 [DIAGNOSTIC] Attempting wallet.maintenance() as last resort...")
                do {
                    try await newWallet.maintenance()
                    print("✅ [DIAGNOSTIC] maintenance() completed")
                    
                    if let postMaintenanceArkInfo = await newWallet.arkInfo() {
                        print("✅ [DIAGNOSTIC] Server connected after maintenance()!")
                        print("   Round interval: \(postMaintenanceArkInfo.roundIntervalSecs)s")
                    } else {
                        print("⚠️ [DIAGNOSTIC] Still no connection after maintenance()")
                    }
                } catch {
                    print("❌ [DIAGNOSTIC] maintenance() failed: \(error)")
                }
            }
            
            // NOTE: Mnemonic storage is handled by WalletManager.createWallet() to avoid duplication
            // Only importWallet() flow should call storeMnemonic() directly
            isOnchainStoreFresh = true
            print("✅ [BarkWalletFFI] Wallet created - returning mnemonic to WalletManager for storage")
            print("   ⏭️  Skipping storeMnemonic() to prevent duplication")
            
            // Perform initial backup after wallet creation
            await backupWallet()
            
            return mnemonic
            
        } catch let error as Bark.Error {
            print("❌ FFI Error creating wallet: \(error)")
            
            // ✅ NEW: Enhanced error handling with cleanup suggestion
            if error.localizedDescription.contains("bark_properties") ||
               error.localizedDescription.contains("database") ||
               error.localizedDescription.contains("SQL") {
                print("💡 Database error detected - this may be due to stale database files")
                print("   Attempting cleanup and suggesting retry...")
                
                // Try to clean up and suggest retry
                if fileManager.fileExists(atPath: walletDir.path) {
                    try? fileManager.removeItem(at: walletDir)
                }
                
                throw BarkWalletFFIError.configurationError(
                    "Failed to create wallet due to database error. Please try again. If the issue persists, restart the app.\n\nTechnical details: \(error.localizedDescription)"
                )
            }
            
            throw BarkWalletFFIError.configurationError("Failed to create wallet: \(error.localizedDescription)")
        } catch {
            print("❌ Error creating wallet: \(error)")
            throw error
        }
    }
    
    // MARK: - Wallet Import
    
    func importWallet(network: String? = nil, arkServer: String? = nil, mnemonic: String) async throws -> String {
        // Preview mode handling
        if isPreview {
            print("⚠️ Preview mode - using mock wallet import")
            return "Mock: Wallet imported (preview mode)"
        }
        
        // Validate mnemonic (basic check - should be 12 or 24 words)
        let words = mnemonic.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        guard words.count == 12 || words.count == 24 else {
            throw BarkWalletFFIError.invalidMnemonic
        }
        
        // Never log the mnemonic itself - debug logs get exported and shared.
        print("🔍 [DEBUG] Importing mnemonic word count: \(words.count)")

        // Ensure no wallet is currently loaded (same guard as createWallet).
        // As of bark-ffi-bindings v0.19.0 dropping a Wallet shuts down its
        // daemon, so a live instance must be shut down here rather than
        // silently replaced after the new wallet has opened the same datadir.
        if wallet != nil {
            print("⚠️ Warning: Existing wallet instance found, clearing...")
            await shutdownWallet()
        }
        
        // Use the provided config or override with custom params.
        // Network is passed separately to the FFI as of Bark 0.11.
        let finalConfig: Config
        let net: Network
        if let network = network, let arkServer = arkServer {
            guard let ffiNetwork = Self.convertToFFINetwork(network) else {
                throw BarkWalletFFIError.configurationError("Invalid network type: \(network)")
            }
            net = ffiNetwork
            finalConfig = Self.makeConfig(from: networkConfig, serverAddressOverride: arkServer)
        } else {
            finalConfig = config
            net = ffiNetwork
        }

        print("🔧 Importing wallet with FFI...")
        print("   Network: \(net)")
        print("   Ark server: \(finalConfig.serverAddress)")
        print("   Data dir: \(datadir)")
        
        // Check if backup is available
        if hasBackupAvailable() {
            Self.logger.info("📦 iCloud backup detected - database restore available if needed")
            if let backupInfo = await getBackupInfo() {
                Self.logger.info("   Last backup: \(backupInfo.formattedDate)")
                Self.logger.info("   Size: \(backupInfo.formattedSize)")
            }
        }
        
        // Ensure the data directory exists and is writable before attempting wallet import
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: datadir) {
            print("⚠️ Data directory doesn't exist, creating it now...")
            do {
                #if os(macOS)
                let attributes: [FileAttributeKey: Any] = [
                    .posixPermissions: NSNumber(value: 0o755)
                ]
                try fileManager.createDirectory(
                    atPath: datadir,
                    withIntermediateDirectories: true,
                    attributes: attributes
                )
                #else
                try fileManager.createDirectory(
                    atPath: datadir,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
                #endif
                print("✅ Data directory created successfully")
            } catch {
                let errorMsg = "Failed to create data directory: \(error.localizedDescription)"
                print("❌ \(errorMsg)")
                throw BarkWalletFFIError.configurationError(errorMsg)
            }
        }
        
        // Verify directory is writable
        let testFile = walletDir.appendingPathComponent(".write-test-\(UUID().uuidString)")
        do {
            try "test".write(to: testFile, atomically: true, encoding: .utf8)
            try fileManager.removeItem(at: testFile)
            print("✅ Data directory is confirmed writable")
        } catch {
            let errorMsg = "Data directory is not writable: \(error.localizedDescription)"
            print("❌ \(errorMsg)")
            throw BarkWalletFFIError.configurationError(errorMsg)
        }
        
        // Create/restore wallet using FFI with provided mnemonic
        do {
            // Create onchain wallet for import
            print("🔧 Creating onchain wallet for import...")
            let bdkDataDir = walletDir.appendingPathComponent("bdk", isDirectory: true)
            
            // Clean up legacy BDK files
            let legacyBDKFile = walletDir.appendingPathComponent("bdk_wallet.db")
            if fileManager.fileExists(atPath: legacyBDKFile.path) {
                print("   ⚠️ Found legacy BDK database at root, cleaning up...")
                try? fileManager.removeItem(at: legacyBDKFile)
                ["bdk_wallet.db-journal", "bdk_wallet.db-wal", "bdk_wallet.db-shm"].forEach { suffix in
                    let file = walletDir.appendingPathComponent(suffix)
                    try? fileManager.removeItem(at: file)
                }
                print("   ✅ Legacy BDK files cleaned up")
            }
            
            // Ensure BDK directory exists
            if !fileManager.fileExists(atPath: bdkDataDir.path) {
                try fileManager.createDirectory(at: bdkDataDir, withIntermediateDirectories: true)
                print("   Created BDK data directory: \(bdkDataDir.path)")
            }
            
            // Use Bark's built-in BDK wallet
            let builtInWallet = try await OnchainWallet.default(
                network: net,
                mnemonic: mnemonic,
                config: finalConfig,
                datadir: bdkDataDir.path
            )
            print("✅ Built-in onchain wallet created")

            // Open or create Bark wallet with built-in onchain capabilities
            // If backup was restored, wallet data already exists, so we should open it
            // Otherwise, create a new wallet
            let dbSqlitePath = (datadir as NSString).appendingPathComponent(WalletBackupService.currentDatabaseFileName)
            let walletExists = fileManager.fileExists(atPath: dbSqlitePath)
            let restoredWallet: Wallet

            if walletExists {
                print("📂 Wallet database detected at \(dbSqlitePath) - opening existing wallet...")
                restoredWallet = try await openLeavingNoTraces {
                    try await Wallet.open(
                        network: net,
                        mnemonicOrSeed: mnemonic,
                        config: finalConfig,
                        args: WalletOpenArgs(
                            datadir: datadir,
                            onchain: builtInWallet,
                            createIfNotExists: false
                        )
                    )
                }
                print("✅ Existing wallet opened successfully")
            } else {
                print("🆕 No wallet database found - creating new wallet...")
                restoredWallet = try await openImportedWallet(
                    network: net,
                    mnemonic: mnemonic,
                    config: finalConfig,
                    onchain: builtInWallet
                )
                print("✅ New wallet created successfully")
            }
            
            self.wallet = restoredWallet
            self.onchainWallet = builtInWallet
            self.cachedMnemonic = mnemonic
            secureWalletFilePermissions()

            // Both import branches start from an empty BDK store: a seed-only
            // import creates it, and a backup file carries only bark's
            // `db.sqlite`, never the `bdk/` directory. bark's `sync` covers only
            // the addresses this BDK instance has revealed, so a previous
            // incarnation's onchain history (every receive and exit claim past
            // index 0) stays invisible without one gap-limited full scan.
            // Non-fatal — the import stands, and the scan is repeated after the
            // next refresh (`isOnchainScanOwed`). (Bark 0.26 migration Phase 4,
            // DECIDED 2026-10-25; backup branch added after the adversarial
            // pass found the "BDK arrives with the backup" premise false.)
            do {
                let scannedSats = try await builtInWallet.initialScan(birthdayHeight: nil)
                isOnchainStoreFresh = true
                Self.logger.notice("Onchain initial scan after import: \(scannedSats) sats found (\(walletExists ? "backup file" : "seed only", privacy: .public))")
            } catch {
                isOnchainScanOwed = true
                Self.logger.error("Onchain initial scan after import failed: \(error.localizedDescription, privacy: .public)")
            }

            // NOTE: Mnemonic storage is handled by WalletManager.importWalletWithBackup() to avoid duplication
            // WalletManager calls securityService.handleSeedImport() which saves the mnemonic
            // Only call storeMnemonic() here if NOT coming from WalletManager (e.g., direct import without backup)
            // Since we can't easily detect that, we skip it here and let WalletManager handle it
            print("✅ [BarkWalletFFI] Wallet imported - mnemonic storage handled by WalletManager")
            print("   ⏭️  Skipping storeMnemonic() to prevent duplication")
            
            // Check if Bark wallet data exists
            let barkWalletFiles = ["bark.sqlite", "db.sqlite"]
            for file in barkWalletFiles {
                let filePath = (datadir as NSString).appendingPathComponent(file)
                let exists = fileManager.fileExists(atPath: filePath)
                if exists {
                    if let attrs = try? fileManager.attributesOfItem(atPath: filePath),
                       let size = attrs[.size] as? Int64 {
                        Self.logger.debug("Found Bark file: \(file) (\(size) bytes)")
                    }
                }
            }

            // No backup here: the manager runs the first backup only after its
            // own checks passed (server key, phrase, account state), so a
            // rolled-back import never replaces the account's iCloud slot
            // (range review 2026-11-16, I2)
            print("✅ Wallet imported successfully")
            return "Wallet imported successfully. Syncing with network..."
            
        } catch let error as Bark.Error {
            print("❌ FFI Error importing wallet: \(error)")
            // Existing wallet data from another network fails the bdk or bark
            // open with a network mismatch. Surface it as a typed error so the
            // caller can decide whether the data is stale and may be wiped.
            if String(describing: error).contains("Network mismatch") {
                throw BarkWalletFFIError.networkMismatch(error.localizedDescription)
            }
            // A restored backup (or leftover data) whose seed fingerprint is
            // not the typed phrase's: bark bails "incorrect mnemonic" before
            // any chain or server call.
            if String(describing: error).contains("incorrect mnemonic") {
                throw BarkWalletFFIError.mnemonicMismatch(error.localizedDescription)
            }
            throw BarkWalletFFIError.configurationError("Failed to import wallet: \(error.localizedDescription)")
        } catch {
            print("❌ Error importing wallet: \(error)")
            throw error
        }
    }
    
    // MARK: - Recovery Report

    /// Opens the wallet for a seed-only import, creating it locally.
    ///
    /// bark starts the recovery from seed only on the open that performs the
    /// local creation, and a recovery that cannot start (e.g. the server was
    /// unreachable in that window) is swallowed into `.failed` with no API
    /// to re-start it. The database is seconds old at that point, so the
    /// retry for a failed start is to wipe it and redo the creating open.
    /// A recovery that started but parked `.inProgress` (bark 0.9.0) is
    /// kept: every sync resumes it.
    private func openImportedWallet(
        network net: Network,
        mnemonic: String,
        config finalConfig: Config,
        onchain builtInWallet: OnchainWallet
    ) async throws -> Wallet {
        for attempt in 1...ImportRecoveryLogic.maxAttempts {
            let wallet = try await openLeavingNoTraces {
                try await Wallet.open(
                    network: net,
                    mnemonicOrSeed: mnemonic,
                    config: finalConfig,
                    args: WalletOpenArgs(
                        datadir: datadir,
                        onchain: builtInWallet,
                        createIfNotExists: true,
                        // Import needs the server once: the seed-recovery scan below
                        // runs only on the creating open and needs the server, so an
                        // import that "succeeded" without it would be an empty wallet
                        // that never recovers on its own; and a wallet created without
                        // the server pins whatever answers at the address later
                        // (Ark_Server_Selection.md §4.5, DECIDED 2026-10-29).
                        createWithoutServer: false,
                        // skipRecovery stays false: this is a seed import, so the
                        // recovery mailbox scan is what restores existing VTXOs.
                        skipRecovery: false
                    )
                )
            }

            // `recoveryStatus()` is the snapshot as this open saw it; since
            // bark 0.9.0 the live state moves on with every sync
            // (`pendingRecovery()`), so decide on the snapshot once, here.
            let status = wallet.recoveryStatus()
            let outcome = ImportRecoveryLogic.RecoveryOutcome(status)
            switch ImportRecoveryLogic.decision(outcome: outcome, attempt: attempt) {
            case .accept:
                switch status {
                case .completed(let report):
                    logRecoveryReport(report, phase: "complete")
                    if ImportRecoveryLogic.shouldRetryAfterOpen(outcome: outcome) {
                        await retryRecoveries(from: report, wallet: wallet)
                    }
                case .inProgress(let report):
                    logRecoveryReport(report, phase: "in progress")
                    Self.logger.info("Recovery from seed is still in progress after the creating open - bark resumes it on every sync; the immediate recoverVtxos retry is skipped because it would fail while the recovery is being driven")
                case .notRun, .failed:
                    break // not accepted by the decision above
                }
                return wallet

            case .acceptWithoutRecovery:
                Self.logger.error("Recovery from seed never started after \(ImportRecoveryLogic.maxAttempts) attempts (last: \(String(describing: outcome))) - continuing import; VTXOs still pending in the regular mailbox arrive via sync, but round-received VTXOs may be missing until a future recovery succeeds")
                return wallet

            case .wipeAndRetry:
                switch outcome {
                case .failed(let message):
                    Self.logger.warning("Recovery from seed failed to start (attempt \(attempt)/\(ImportRecoveryLogic.maxAttempts)): \(message)")
                case .notRun:
                    Self.logger.warning("Recovery from seed reported not run on a creating open with skipRecovery false (attempt \(attempt)/\(ImportRecoveryLogic.maxAttempts)) - treating as failed")
                case .completed, .inProgress:
                    break // not retried by the decision above
                }
                // The scan only runs on the open that creates the wallet
                // locally, so retrying requires wiping the seconds-old
                // database first.
                await Self.stopDaemon(of: wallet) // drains daemon tasks before we delete the db
                try? await Task.sleep(nanoseconds: 500_000_000) // let Rust release sqlite handles
                removeBarkDatabase()
            }
        }
        throw BarkWalletFFIError.configurationError("Wallet open retry loop exited unexpectedly")
    }

    /// Removes the bark database (and sqlite sidecars) so the next open
    /// re-creates the wallet and re-runs the recovery scan.
    private func removeBarkDatabase() {
        let fileManager = FileManager.default
        let base = (datadir as NSString).appendingPathComponent(WalletBackupService.currentDatabaseFileName)
        for path in [base, base + "-wal", base + "-shm"] where fileManager.fileExists(atPath: path) {
            try? fileManager.removeItem(atPath: path)
        }
    }

    /// Retries the VTXO ids a recovery scan couldn't import: `failed` ids
    /// as-is (per-VTXO transient errors; the scan itself still completed),
    /// `foreign` ids with the widest accepted gap limit, since their keys
    /// were beyond the configured scan horizon (v0.24+). An errored pass is
    /// logged and skipped — the import itself never fails here.
    private func retryRecoveries(from report: RecoveryReport, wallet: Wallet) async {
        let passes = ImportRecoveryLogic.retryPasses(
            failedIds: report.failed.vtxoIds,
            abandonedIds: report.abandoned.vtxoIds,
            foreignIds: report.foreign.vtxoIds,
            widenedGapLimit: maxVtxoKeyGapLimit()
        )
        for pass in passes {
            do {
                let retried = try await wallet.recoverVtxos(vtxoIds: pass.vtxoIds, gapLimit: pass.gapLimit)
                Self.logger.info("Recovery retry of \(pass.vtxoIds.count) \(pass.bucket.rawValue) id(s) (gap limit \(pass.gapLimit.map(String.init) ?? "configured")): recovered \(retried.recovered.vtxoIds.count) (\(retried.recovered.totalSats) sats), still failed \(retried.failed.vtxoIds.count), abandoned \(retried.abandoned.vtxoIds.count), notFound \(retried.notFound.vtxoIds.count), still foreign \(retried.foreign.vtxoIds.count)")
                if pass.bucket == .foreign && !retried.foreign.vtxoIds.isEmpty {
                    Self.logger.warning("Foreign after widened scan (another wallet's, or keyed beyond \(maxVtxoKeyGapLimit()) indices): \(retried.foreign.vtxoIds)")
                }
            } catch {
                Self.logger.warning("Recovery retry of \(pass.bucket.rawValue) ids errored: \(error)")
            }
        }
    }

    /// Logs the seed-recovery report bark produced on the creating open.
    /// `phase` is "complete" for a final report or "in progress" for a
    /// parked one (bark 0.9.0), whose `failed` ids bark itself retries.
    private func logRecoveryReport(_ report: RecoveryReport, phase: String) {
        Self.logger.info("""
            Recovery from seed \(phase), isComplete=\(report.isComplete): \
            recovered \(report.recovered.vtxoIds.count) (\(report.recovered.totalSats) sats), \
            skipped \(report.skipped.vtxoIds.count), \
            foreign \(report.foreign.vtxoIds.count), \
            failed \(report.failed.vtxoIds.count), \
            abandoned \(report.abandoned.vtxoIds.count), \
            notFound \(report.notFound.vtxoIds.count), \
            exited \(report.exited.vtxoIds.count)
            """)
        if !report.failed.vtxoIds.isEmpty {
            Self.logger.warning("Recovery failed VTXO ids (retryable via recoverVtxos): \(report.failed.vtxoIds)")
        }
        if !report.abandoned.vtxoIds.isEmpty {
            Self.logger.warning("Recovery abandoned VTXO ids (40 undecided attempts, still locked, retryable via recoverVtxos): \(report.abandoned.vtxoIds)")
        }
        if !report.foreign.vtxoIds.isEmpty {
            Self.logger.warning("Recovery foreign VTXO ids (retrying with widened gap limit): \(report.foreign.vtxoIds)")
        }
    }
}

// MARK: - Bark.RecoveryStatus → ImportRecoveryLogic.RecoveryOutcome

extension ImportRecoveryLogic.RecoveryOutcome {
    init(_ status: RecoveryStatus) {
        switch status {
        case .notRun: self = .notRun
        case .failed(let message): self = .failed(message: message)
        case .inProgress: self = .inProgress
        case .completed: self = .completed
        }
    }
}

extension BarkWalletFFI {

    // MARK: - Wallet Deletion

    func deleteWallet() async throws -> String {
        // Preview mode handling
        if isPreview {
            print("⚠️ Preview mode - wallet deletion skipped")
            return "Mock: Wallet deleted (preview mode)"
        }
        
        let fileManager = FileManager.default
        
        // Safety check: verify the wallet directory path looks correct
        guard walletDir.path.contains("bark-data-ffi") else {
            throw BarkWalletFFIError.configurationError("Invalid wallet directory path: \(walletDir.path)")
        }
        
        // ✅ NEW: Explicit shutdown before deletion
        print("🛑 Step 1: Shutting down wallet...")
        await shutdownWallet()

        // NOTE: This method deliberately does NOT touch the keychain. The
        // mnemonic is iCloud-Keychain-synced shared property of all linked
        // devices; whether it survives a deletion is a policy decision owned
        // by WalletDataCleanupService (strategy-aware: kept on local-only
        // deletion, removed on last-device full wipe). See
        // Wallet_Deletion_And_Rejoin.md.

        // Check if wallet directory exists
        guard fileManager.fileExists(atPath: walletDir.path) else {
            print("⚠️ Wallet directory does not exist at: \(walletDir.path)")
            return "Wallet directory does not exist (already deleted)"
        }

        print("🗑️ Step 2: Deleting wallet directory: \(walletDir.path)")
        
        do {
            // Remove the entire wallet directory and its contents
            try fileManager.removeItem(at: walletDir)
            print("✅ Successfully deleted wallet directory")
            
            // ✅ NEW: Extra verification that directory is gone
            let stillExists = fileManager.fileExists(atPath: walletDir.path)
            if stillExists {
                print("⚠️ Warning: Directory still exists after deletion attempt")
                throw BarkWalletFFIError.configurationError("Failed to fully delete wallet directory")
            }
            
            return "Successfully deleted wallet directory at \(walletDir.path)"
        } catch {
            print("❌ Failed to delete wallet directory: \(error)")
            throw BarkWalletFFIError.configurationError("Failed to delete wallet directory: \(error.localizedDescription)")
        }
    }
    
    // MARK: - Debug Helpers
    
    /// Print detailed wallet state for diagnostics
    func printWalletState(_ wallet: Wallet, context: String) async {
        print("🔍 [WALLET STATE] \(context)")
        let config = await wallet.config()
        print("   Config server: \(config.serverAddress)")
        print("   Config esplora: \(config.esploraAddress ?? "nil")")
        print("   Config network: \(self.ffiNetwork)")
        
        // Try to get properties if available
        do {
            let props = try await wallet.properties()
            print("   Wallet network: \(props.network)")
            print("   Wallet fingerprint: \(props.fingerprint)")
        } catch {
            print("   ⚠️ Could not get wallet properties: \(error)")
        }
        
        // Check if arkInfo is available
        if let arkInfo = await wallet.arkInfo() {
            print("   ✅ Has server connection (arkInfo available)")
            print("      Round interval: \(arkInfo.roundIntervalSecs)s")
            print("      Server pubkey: \(String(arkInfo.serverPubkey.prefix(20)))...")
        } else {
            print("   ❌ No server connection (arkInfo returns nil)")
        }
        
        // Try to get balance (requires server connection)
        do {
            let balance = try await wallet.balance()
            print("   ✅ Can fetch balance (server accessible)")
            print("      Spendable: \(balance.spendableSats) sats")
        } catch {
            print("   ❌ Cannot fetch balance: \(error)")
        }
    }
    
    /// Convert our NetworkConfig networkType string to FFI Network enum
    static func convertToFFINetwork(_ networkType: String) -> Network? {
        switch networkType.lowercased() {
        case "mainnet", "bitcoin":
            return .bitcoin
        case "testnet":
            return .testnet
        case "signet":
            return .signet
        case "regtest":
            return .regtest
        default:
            return nil
        }
    }
}
