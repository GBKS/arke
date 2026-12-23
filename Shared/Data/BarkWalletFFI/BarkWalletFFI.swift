//
//  BarkWalletFFI.swift
//  Ark wallet prototype
//
//  FFI-based implementation of BarkWalletProtocol using Rust library
//
//  ARCHITECTURE:
//  This file contains the core class definition. Functionality is organized into
//  extensions across multiple files for maintainability:
//
//  📁 Core (this file):
//     - Properties: wallet, onchainWallet, feeEstimator, config
//     - Initialization and setup
//     - Utility methods: extractTxFromPsbt(), broadcastTx()
//     - Error types: BarkWalletFFIError
//
//  📁 Extensions (see individual files):
//     - BarkWalletFFI+Balance.swift - Ark & onchain balance, address generation
//     - BarkWalletFFI+Configuration.swift - Config, ArkInfo, network conversion
//     - BarkWalletFFI+Exit.swift - Unilateral exit system (11 methods)
//     - BarkWalletFFI+Fees.swift - Fee estimation (6 methods)
//     - BarkWalletFFI+Lightning.swift - Lightning operations, invoices, BOLT12
//     - BarkWalletFFI+Mailbox.swift - Mailbox ID, authorization, notifications
//     - BarkWalletFFI+Maintenance.swift - Maintenance refresh operations
//     - BarkWalletFFI+Mnemonic.swift - BIP39 generation, validation, secure storage
//     - BarkWalletFFI+Network.swift - Network helpers, block height, diagnostics
//     - BarkWalletFFI+Rounds.swift - Round cancellation, progress, sync
//     - BarkWalletFFI+Server.swift - Server connection, sync, polling
//     - BarkWalletFFI+Transactions.swift - Send, receive, transaction history
//     - BarkWalletFFI+VTXO.swift - VTXO operations, boarding, refresh (15+ methods)
//     - BarkWalletFFI+WalletCreation.swift - Create, import, delete wallet
//     - BarkWalletFFI+WalletLifecycle.swift - Open, shutdown, state management
//
//  IMPLEMENTATION STATUS:
//  ✅ Fully implemented: 100+ wallet operations across 17 files
//  ✅ Exit System: Complete unilateral exit implementation
//  ✅ VTXO Operations: Advanced VTXO management and refresh
//  ✅ Lightning: Full BOLT11/BOLT12 support with invoices
//  ✅ Maintenance: Automated and delegated refresh operations
//  ✅ Boarding: Onchain to Ark conversion
//  ✅ Transactions: Ark, onchain, and offboard payments
//  ✅ Security: Keychain-based mnemonic storage with biometric protection
//
//  ⚠️ Cannot implement (not in FFI):
//     - getUTXOs() - UTXOs managed internally by wallet
//

import Foundation
import Bark
import OSLog

/// FFI-based implementation of BarkWalletProtocol using the Rust bark library
/// This provides better performance and type safety compared to the CLI-based approach
class BarkWalletFFI: BarkWalletProtocol {
    // MARK: - Logging
    
    /// Logger for BarkWalletFFI operations
    nonisolated static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "BarkWalletFFI")

    /// Bridges bark's internal Rust logs (round streams, mailbox subscription,
    /// esplora calls) into the unified logging system under the
    /// "tech.second.bark" subsystem, so they appear in debug log exports.
    /// Installed once per process, hence the lazily-evaluated static.
    ///
    /// `redactMessages: false`: bindings v0.26.0 made the OS logger
    /// interpolate every record as `.private` by default, which turns bark's
    /// lines (recovery, sync, rounds) into `<private>` in device exports and
    /// sysdiagnose — the lines support requests are read for. Keep them in
    /// clear until the debug export stops depending on the unified log
    /// (DECIDED 2026-10-25, `Docs/Migrations/Bark-0.25.0-to-0.26.0/`).
    private static let barkRustLoggerInstalled: Bool = {
        do {
            try barkAttachOSLogger(maxLevel: .debug, redactMessages: false)
            logger.info("Bark Rust logger attached (subsystem: tech.second.bark)")
            return true
        } catch {
            logger.warning("Could not attach bark Rust logger: \(error)")
            return false
        }
    }()
    
    // MARK: - Properties
    
    /// The underlying FFI wallet object (nil until wallet is created/opened)
    var wallet: Wallet?
    
    /// The onchain wallet (managed internally, created alongside main wallet)
    var onchainWallet: OnchainWallet?
    
    /// Shadow BDK wallet for send-flow fee estimation only. Created lazily
    /// on first use (`ensureFeeEstimator()`) — never at wallet startup.
    var feeEstimator: BDKFeeEstimator?

    /// Resolves block timestamps for onchain history — bark's `BlockRef`
    /// carries no block time. Created lazily on the first history fetch.
    var blockTimestampService: BlockTimestampService?

    /// Txid set from the last completed onchain sync, nil until the
    /// first one after an open. Seeds the sync-until-stable loop so a
    /// steady-state refresh costs one sync while post-import discovery keeps
    /// syncing until the chain walk completes.
    var knownOnchainTxids: Set<String>?

    /// The onchain database was never scanned for the wallet's whole history,
    /// or not since this device became primary. A balance of 0 proves nothing
    /// then (`getOnchainBalance`).
    var isOnchainScanOwed = false

    /// Derived once and kept, see `revealKnownOnchainAddresses`
    var onchainAddressPositions: OnchainAddressPositions?

    /// The onchain database was created or scanned by this very create or
    /// import, which registers the device as primary only afterwards
    var isOnchainStoreFresh = false
    
    /// FFI configuration object, always derived from the current `networkConfig`.
    /// Computed (not stored) so that `updateNetworkConfig()` propagates to every
    /// FFI call - a snapshot taken at init would keep the launch-time network
    /// (e.g. the mainnet default) and make `Wallet.open` fail with a network
    /// mismatch after creating a wallet on another network.
    var config: Config {
        Self.makeConfig(from: networkConfig)
    }

    /// FFI network (no longer carried by `Config` as of Bark 0.11 — passed
    /// separately to `initWallet` / `Wallet.open` / `OnchainWallet.default`).
    /// Derived from `networkConfig` for the same reason as `config`.
    var ffiNetwork: Network {
        Self.convertToFFINetwork(networkConfig.networkType) ?? .signet
    }

    /// Network configuration (our app's model)
    var networkConfig: NetworkConfig
    
    /// Wallet directory URL
    let walletDir: URL
    
    /// Data directory path string (for FFI calls)
    let datadir: String
    
    /// Cached mnemonic (stored securely in production)
    var cachedMnemonic: String?

    /// Set by `WalletManager.setWalletDeletionInProgress(_:)` for the duration
    /// of a wallet deletion: `backupWallet()` (app background hook, manual
    /// button) refuses while this is true, so nothing refills the iCloud
    /// Drive backup slot the cleanup service has just emptied. The shutdown's
    /// own final backup bypasses it via `runBackupNow()`.
    var opportunisticBackupsSuspended = false

    /// The shutdown in progress, which later callers wait for
    var runningShutdown: Task<Void, Never>?

    /// Closes in progress, from their first step on; a shutdown is only the
    /// last part of one. While any runs, `backupWallet()` refuses: a user who
    /// leaves the app during a hand-over would otherwise back up before the
    /// calls in flight have ended, and the other phone would take that copy.
    private(set) var closesInProgress = 0

    /// One of the closes in progress must not back up, so none does: the slot
    /// may belong to another account by then (launch contract rule 28)
    private(set) var isFinalBackupCalledOff = false

    func beginClose(backingUp: Bool) {
        closesInProgress += 1
        if !backingUp { isFinalBackupCalledOff = true }
    }

    func endClose() {
        closesInProgress -= 1
        if closesInProgress == 0 { isFinalBackupCalledOff = false }
    }

    /// Whether this is a preview/mock instance
    let isPreview: Bool
    
    /// Security service for secure mnemonic storage and biometric authentication
    let securityService: SecurityService?
    
    /// Fallback fee rate (sat/vB) for bark's internal fee estimation.
    /// Without it, bark seeds its fee cache at 1 sat/vB (broadcast minimum)
    /// and errors on fee estimation whenever the Esplora backend is unreachable.
    static let defaultFallbackFeeRateSatPerVb: UInt64 = 10

    /// Placeholder payment hash for the preview-mode `LightningSend` fixtures
    /// (`LightningSend.paymentHash` is required as of bindings v0.26.0).
    static let previewPaymentHash = String(repeating: "0", count: 64)

    /// User agent reported to the Ark server, e.g. "arke-ios/17".
    /// The number is the app's build number (CFBundleVersion).
    static var userAgent: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        #if os(iOS)
        return "arke-ios/\(build)"
        #else
        return "arke-macos/\(build)"
        #endif
    }

    // MARK: - Initialization

    init?(networkConfig: NetworkConfig = .signet, securityService: SecurityService? = nil) {
        self.networkConfig = networkConfig
        self.isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        self.securityService = securityService

        // Route bark's internal Rust logs into the unified log (once per process)
        _ = Self.barkRustLoggerInstalled
        
        // Set up wallet directory
        self.walletDir = Self.getWalletDirectory()
        self.datadir = walletDir.path

        // Validate the network type (config/ffiNetwork are derived on access)
        guard Self.convertToFFINetwork(networkConfig.networkType) != nil else {
            Self.logger.error("Invalid network type: \(networkConfig.networkType)")
            return nil
        }

        // Normalize a pre-0.11 bark.sqlite to db.sqlite before anything
        // checks for or opens the wallet database
        WalletBackupService.migrateLegacyDatabaseFileIfNeeded()

        Self.logger.info("BarkWalletFFI initialized - Network: \(networkConfig.name, privacy: .public)")
        Self.logger.debug("Wallet dir: \(self.walletDir.path)")
        
        // Note: Wallet opening is now explicit via openWalletIfNeeded()
        // This prevents uncoordinated background opening during init
    }
    
    // MARK: - Utilities
    
    func extractTxFromPsbt(psbtBase64: String) throws -> String {
        Self.logger.debug("Extracting transaction from PSBT")
        
        do {
            // Call FFI method on onchain wallet to extract transaction hex from PSBT
            let txHex = try Bark.extractTxFromPsbt(psbtBase64: psbtBase64)
            
            Self.logger.info("Transaction extracted from PSBT")
            Self.logger.debug("Tx hex length: \(txHex.count) characters")
            
            return txHex
            
        } catch let error as Bark.Error {
            Self.logger.error("FFI Error extracting transaction from PSBT: \(error)")
            throw BarkWalletFFIError.configurationError("Failed to extract transaction: \(error.localizedDescription)")
        } catch {
            Self.logger.error("Unexpected error extracting transaction from PSBT: \(error)")
            throw error
        }
    }
    
    func broadcastTx(txHex: String) async throws -> String {
        // Ensure wallet is initialized
        guard let wallet = wallet else {
            throw BarkWalletFFIError.walletNotInitialized
        }
        
        Self.logger.debug("Broadcasting transaction on network: \(self.networkConfig.name, privacy: .public)")
        
        do {
            // Call FFI method to broadcast transaction
            let txid = try await wallet.broadcastTx(txHex: txHex)
            
            Self.logger.info("Transaction broadcast successfully - Txid: \(txid)")
            
            return txid
            
        } catch let error as Bark.Error {
            Self.logger.error("FFI Error broadcasting transaction: \(error)")
            throw BarkWalletFFIError.configurationError("Failed to broadcast transaction: \(error.localizedDescription)")
        } catch {
            Self.logger.error("Unexpected error broadcasting transaction: \(error)")
            throw error
        }
    }
    
    // MARK: - Private Helpers
    
    private static func getWalletDirectory() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        
        let walletDir = appSupport
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "GBKS.Arke")
            .appendingPathComponent("bark-data-ffi")
        
        // Create directory if it doesn't exist
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: walletDir.path) {
            do {
                // Create directory with explicit permissions that allow file creation
                #if os(macOS)
                let attributes: [FileAttributeKey: Any] = [
                    .posixPermissions: NSNumber(value: 0o755)
                ]
                try fileManager.createDirectory(
                    at: walletDir,
                    withIntermediateDirectories: true,
                    attributes: attributes
                )
                #else
                try fileManager.createDirectory(
                    at: walletDir,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
                #endif
                
                logger.debug("Created wallet directory: \(walletDir.path)")
                
                // Verify directory is writable by attempting to create a test file
                let testFile = walletDir.appendingPathComponent(".test")
                do {
                    try "test".write(to: testFile, atomically: true, encoding: .utf8)
                    try fileManager.removeItem(at: testFile)
                    logger.debug("Wallet directory is writable")
                } catch {
                    logger.warning("Wallet directory may not be writable: \(error)")
                }
                
            } catch {
                logger.error("Failed to create wallet directory: \(error)")
            }
        } else {
            // Deliberately no writability probe here. This runs on *every*
            // BarkWalletFFI.init, which `AppRuntime.obtain` runs on the first
            // demand — including headless wake launches, where the process
            // can be suspended mid-write and killed for holding a file lock
            // (RUNNINGBOARD 0xdead10cc; TestFlight build 23 died in exactly
            // this frame, 1.8s into a background launch, while CloudKit was
            // setting up its store on another thread). An existing directory
            // was already probed when it was created, and a genuinely
            // unwritable one surfaces as a wallet-open error anyway.
            logger.debug("FFI Wallet directory exists: \(walletDir.path)")
        }
        
        return walletDir
    }
}

// MARK: - Error Types

enum BarkWalletFFIError: Swift.Error, LocalizedError {
    case notImplemented(String)
    case notSupported(String)
    case walletNotInitialized
    case invalidMnemonic
    case configurationError(String)
    /// Existing wallet data on disk belongs to a different network than the
    /// one requested, so bark refused to open it.
    case networkMismatch(String)
    /// Existing wallet data on disk was created from a different recovery
    /// phrase; bark compares the seed fingerprint on open ("incorrect
    /// mnemonic", `Wallet::open`, bark-0.8.0).
    case mnemonicMismatch(String)
    /// bark checkpointed an offboard (send from the Payments balance to an
    /// onchain address) but a transient error parked it before broadcast.
    /// The checkpoint survives and the next wallet sync drives it on, so
    /// the funds may still move; callers must not report "nothing sent".
    case offboardPending(String)

    var errorDescription: String? {
        switch self {
        case .notImplemented(let method):
            return "Method not yet implemented: \(method)"
        case .notSupported(let method):
            return "Method not supported in FFI implementation: \(method)"
        case .walletNotInitialized:
            return "Wallet has not been created or opened"
        case .invalidMnemonic:
            return "Invalid mnemonic phrase"
        case .configurationError(let message):
            return "Configuration error: \(message)"
        case .networkMismatch(let message):
            return "Wallet data belongs to a different network: \(message)"
        case .mnemonicMismatch(let message):
            return "Wallet data belongs to a different recovery phrase: \(message)"
        case .offboardPending(let message):
            return "Offboard pending, retried on the next sync: \(message)"
        }
    }
}
