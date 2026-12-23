//
//  WalletManager.swift
//  Ark wallet prototype
//
//  Created by Christoph on 10/16/25.
//

import Foundation
import SwiftUI
import SwiftData
import Bark
import ArkeUI
import OSLog

// MARK: - Export Data Structure
struct WalletExportData: Codable {
    let addresses: AddressData
    let balances: BalanceData
    let transactions: [ExportTransactionData]
    let vtxos: [VTXOModel]
    let utxos: [UTXOModel]
    let configuration: ArkConfigModel
    let arkInfo: ArkInfoModel
    let blockHeight: Int
    let exportTimestamp: Date
    
    struct AddressData: Codable {
        let arkAddress: String
        let onchainAddress: String
    }
    
    struct BalanceData: Codable {
        let arkBalance: ArkBalanceResponse?
        let onchainBalance: OnchainBalanceResponse?
        // Note: TotalBalanceModel is computed from the above, not stored
    }
    
    struct ExportTransactionData: Codable {
        let txid: String
        let movementId: Int?
        let recipientIndex: Int?
        let type: String
        let amount: Int
        let date: Date
        let status: String
        let address: String?
        let notes: String?
        
        init(from transactionModel: TransactionModel) {
            self.txid = transactionModel.txid
            self.movementId = transactionModel.movementId
            self.recipientIndex = transactionModel.recipientIndex
            // Convert enum to string
            self.type = transactionModel.type.displayName.lowercased()
            self.amount = transactionModel.amount
            self.date = transactionModel.date
            // Convert enum to string
            self.status = transactionModel.status.displayName.lowercased()
            self.address = transactionModel.address
            self.notes = transactionModel.notes
        }
    }
}

@MainActor
@Observable
class WalletManager {
    /// Logger for WalletManager operations
    nonisolated static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "WalletManager")

    /// Remembered bark verdicts on which Ark addresses this wallet's server
    /// can deliver to, scoped to the current server so a wallet re-created
    /// on another server starts clean (`canPayArkAddress`).
    @ObservationIgnored
    private(set) lazy var arkReachability = ArkAddressReachability(
        scope: { [weak self] in self?.networkConfig?.arkServerURL ?? "" },
        probe: { [weak self] address in await self?.canPayArkAddress(address) }
    )

    // MARK: - Coordinator State
    var isInitialized: Bool = false
    var error: String?
    var isRefreshing: Bool = false
    var hasLoadedOnce: Bool = false
    /// Set by each wallet open, consumed by the refresh that follows it:
    /// that pass may retry its handshake while the network comes up
    var isFirstRefreshAfterOpen = false
    /// Counts wallet closes (deletion, demotion, unlink), so work that waited
    /// on the network can tell its wallet went away meanwhile
    var closeGeneration = 0
    /// The last `initialize()` could not open a database this device already
    /// had. bark checks its chain source inside the open, so a launch without
    /// internet always ends here; `refreshOrReopen()` tries again. False when
    /// a second pass could restore something else (`mayReopen(after:)`).
    var walletOpenFailed = false
    /// One reconnect at a time; later triggers are counted, not dropped, so
    /// a network that returns mid-attempt gets its own attempt
    @ObservationIgnored var isReconnecting = false
    @ObservationIgnored var reconnectRequests = 0
    /// A background relay wake is opening the database without `initialize()`;
    /// a reopen must not start a second open beside it
    @ObservationIgnored var isHeadlessOpenInFlight = false
    /// Watches for the network coming back while the app is open; started by
    /// the first `initialize()`, so a headless relay wake never runs it
    @ObservationIgnored
    var networkReturnTask: Task<Void, Never>?
    /// Per-source halves of a running refresh, for the balance details
    /// view's two totals (Open_Follow_Ups "Loading wave on the balance
    /// details totals", DECIDED 2026-10-19). Both rise with `isRefreshing`.
    /// The Ark half clears once Step 2b has published the Ark balance, the
    /// onchain half once Step 3 has read the onchain balance after the
    /// BDK sync, and the end of the refresh clears both, so a skipped or
    /// failed refresh cannot leave a wave running. Display signals only;
    /// nothing gates on them.
    var isArkBalanceRefreshing: Bool = false
    var isOnchainBalanceRefreshing: Bool = false
    /// True while `initialize()` runs. The launch wraps the refresh in this
    /// step and keeps writing after it (exit cache, default-data seeding),
    /// so `isRefreshing` alone understates how long wallet data is loading.
    /// Stored, not computed from the dedup registry, so observers re-render
    /// when it flips.
    var isInitializing: Bool = false
    /// Set by the delete screen for the whole deletion, whatever the outcome
    /// (`setWalletDeletionInProgress`). `performRefresh` skips and the
    /// seeding funnels return while it is set, so nothing re-creates the rows
    /// the cleanup service is deleting (contract rule 17).
    var isDeletionInProgress: Bool = false
    /// Wallet data is being loaded or re-read. Destructive actions wait on
    /// this *before* they start (DECIDED 2026-10-15,
    /// `Features/Wallet_Deletion_Partial_Failure.md`): the delete screen
    /// hides its button while it is true, and the cleanup service re-checks
    /// it at its first step.
    var isLoadingWalletData: Bool {
        isRefreshing || isInitializing
    }

    /// Server calls started through `waitForServer` that bark is still
    /// running, whether or not the app still waits for them
    var runningServerCalls = 0
    /// Handshakes that landed after the app stopped waiting for them. A pass
    /// compares it with its own start, so its "disconnected" never overwrites
    /// the newer news
    @ObservationIgnored var lateHandshakes = 0
    /// The running pass failed its handshake and is on its local and chain
    /// steps. With a dead network those wait out Esplora's timeouts for
    /// minutes, so nobody has to wait for them (`refreshOrReopen`)
    @ObservationIgnored var refreshContinuesOffline = false
    /// The running pass is connected, finished its Ark sync and published it
    /// in Step 2b; only its onchain and local steps are left. A pull on
    /// Activity does not wait for those (`refreshOrReopen`)
    @ObservationIgnored var refreshHasPublishedArkData = false
    /// Why the latest handshake made beside the running pass failed. Newer
    /// than the pass's own handshake, so Step 4 must not overwrite it
    @ObservationIgnored var dialFailureBesidePass: String?
    /// Handshakes beside the pass that are still being waited for
    @ObservationIgnored var dialsBesidePass = 0
    /// When bark last connected; a dial that started earlier and gives up
    /// later says nothing about the connection
    @ObservationIgnored var lastHandshakeAt: ContinuousClock.Instant?
    @ObservationIgnored var isFollowUpRefreshQueued = false
    /// `closeGeneration` of the wallet an onchain scan runs for; one left over
    /// from a closed wallet does not stand in the way of the next
    @ObservationIgnored private var onchainScanGeneration: Int?

    /// Whether this install has ever completed a refresh that reached the server.
    /// Persisted so app relaunches can trust an empty local cache: if we synced
    /// before and stored no transactions, the wallet is genuinely empty and the
    /// transaction list shows its empty state directly instead of a skeleton.
    var hasEverSyncedSuccessfully: Bool = UserDefaults.standard.bool(forKey: UserDefaults.initialSyncCompletedKey)
    
    /// Whether this device is in read-only mode (not the primary device)
    /// When true, wallet operations like send/receive are unavailable
    var isReadOnlyMode: Bool = false

    /// How the wallet entered the app during onboarding, if it did this session.
    /// Drives the first-sync UI: a freshly created wallet cannot have history, so the
    /// transaction list shows its empty state immediately (no skeleton), while an
    /// imported wallet may have history, so the skeleton shows from the moment the
    /// wallet UI appears until the first sync completes.
    /// Also drives default-data seeding: `.created` proves there is nothing to
    /// import (creation refuses when any account wallet signal exists), so a
    /// created wallet seeds immediately while every other launch waits for the
    /// first CloudKit import (see `defaultDataSeedingDecision`).
    // `nonisolated`: compared inside the nonisolated `defaultDataSeedingDecision`;
    // the synthesized Equatable would otherwise inherit main-actor isolation
    // (a Swift 6 error).
    nonisolated enum FreshWalletOrigin {
        case created
        case imported
    }
    var freshWalletOrigin: FreshWalletOrigin?

    /// Latches when the first CloudKit import pass completes. Created in
    /// `init` so the observer is installed before MainView starts CloudKit
    /// sync — no early import can be missed.
    let cloudKitFirstImportGate = CloudKitFirstImportGate()

    /// Whether default tags/contacts may be seeded right now, and how.
    ///
    /// The hazard is *store-not-yet-imported*, not device role: the seeding
    /// condition is "no local rows", which is briefly true on ANY fresh
    /// install of an existing account — including a reinstalled primary,
    /// which the role-based guard (92e47f8) didn't cover and which seeded
    /// account-wide duplicates (2026-09-24 review finding).
    enum DefaultDataSeedingDecision: Equatable {
        case seedNow
        case waitForFirstImport
        case doNotSeed
    }

    nonisolated static func defaultDataSeedingDecision(
        isReadOnlyMode: Bool,
        origin: FreshWalletOrigin?,
        firstImportCompleted: Bool
    ) -> DefaultDataSeedingDecision {
        if isReadOnlyMode { return .doNotSeed }
        // A created wallet provably has nothing to import: createWallet
        // refuses when any account wallet signal exists
        if origin == .created { return .seedNow }
        return firstImportCompleted ? .seedNow : .waitForFirstImport
    }
    
    /// Counter for active refresh calls (used to track concurrent refresh attempts)
    private var activeRefreshCount: Int = 0
    
    /// Increments whenever persistent relationships change (contacts, tags, etc.)
    /// Views can observe this to refresh when relationship data changes
    var dataVersion: Int = 0
    
    /// Increments whenever transactions are updated
    /// Views can observe this to react to transaction list changes (e.g., refresh status indicators)
    var transactionVersion: Int = 0

    /// Increments when the refresh service records or prunes a server
    /// verdict (Refresh_Deduplication.md §10, D5). The balance card reloads
    /// on it: the service's post-error refetch bumps `transactionVersion`
    /// *before* the verdict is recorded, so without this signal the card
    /// reloads once too early and keeps offering "Refresh now".
    var refreshStatusVersion: Int = 0

    // MARK: - Services
    // WARNING: These properties are internal (not private) only to allow access from extension files.
    // DO NOT access these directly from outside WalletManager and its extensions.
    // Always use the public API methods instead.
    var wallet: BarkWalletProtocol?
    let taskManager = TaskDeduplicationManager()
    let cacheManager = WalletCacheManager()
    var modelContext: ModelContext?
    
    var transactionService: TransactionService?
    var balanceService: BalanceService?
    var readOnlyBalanceService: ReadOnlyBalanceService?
    var addressService: AddressService?
    var readOnlyAddressService: ReadOnlyAddressService?
    var walletOperationsService: WalletOperationsService?
    var processStateService: ProcessStateService?
    var exitProgressionService: ExitProgressionService?
    var roundProgressionService: RoundProgressionService?
    var vtxoRefreshService: VTXORefreshService?
    var lightningClaimService: LightningClaimService?
    var onchainTransactionService: OnchainTransactionService?
    var unifiedTransactionService: UnifiedTransactionService?  // Unified ark + onchain transactions
    var transactionLinkingService: TransactionLinkingService?  // Movement-onchain linking
    var relayRegistrationService: RelayRegistrationService?
    var walletNotificationService: WalletNotificationService?
    var feeRateService: FeeRateService?
    
    // Services from ServiceContainer (internal for extension access)
    var securityService: SecurityService { ServiceContainer.shared.securityService }
    var tagService: TagService { ServiceContainer.shared.tagService }
    var contactService: ContactService { ServiceContainer.shared.contactService }
    var contactAddressService: ContactAddressService { ServiceContainer.shared.contactAddressService }
    
    /// Single owner of unilateral-exit state (live exits, statuses, blocked
    /// records, persistent history). The exit members on WalletManager are
    /// a facade over this store — see WalletManager+Exits.swift.
    let exitStore = ExitStore()
    
    // MARK: - Network Info Properties
    var currentNetworkName: String {
        wallet?.currentNetworkName ?? "Unknown"
    }
    
    var isMainnet: Bool {
        wallet?.isMainnet ?? false
    }

    /// Whether the signet faucet applies to this wallet. The faucet at
    /// `arke.cash` pays through Second's signet server, and an Ark address
    /// embeds its server's key, so a wallet on any other signet server could
    /// not receive from it. Server-shaped, unlike `isMainnet`, which is
    /// chain-shaped (Features/Ark_Server_Selection.md §4.7).
    var hasSignetFaucet: Bool {
        networkConfig?.serverKind == .secondSignet
    }

    /// Set when the push relay answered that it does not serve this wallet's
    /// Ark server (`RelayError.arkServerNotServed`). Registration stops
    /// retrying for the rest of the session and the Notifications setting
    /// explains why. In-memory: a wallet never changes server, and a relaunch
    /// is the right moment to ask again after an allowlist change.
    var pushUnavailableForServer: Bool = false

    /// Whether the launch-time network config came from a resolvable local
    /// cache (true) or from `load()`'s mainnet fallback (false). Only a
    /// resolved config says anything about the wallet database on disk, so
    /// only it may be kept against the account's value
    /// (`NetworkConfigPersistence.reapplyDecision`).
    private(set) var networkConfigResolvedFromCacheAtLaunch: Bool = false

    var networkConfig: NetworkConfig? {
        wallet?.networkConfig
    }
    
    // MARK: - Address & Balance Properties
    // Convenience properties that delegate to respective services
    
    var arkAddress: String {
        if isReadOnlyMode {
            return readOnlyAddressService?.arkAddress ?? ""
        } else {
            return addressService?.arkAddress ?? ""
        }
    }
    
    var onchainAddress: String {
        if isReadOnlyMode {
            return readOnlyAddressService?.onchainAddress ?? ""
        } else {
            return addressService?.onchainAddress ?? ""
        }
    }
    
    var arkBalance: ArkBalanceModel? {
        isReadOnlyMode ? readOnlyBalanceService?.arkBalance : balanceService?.arkBalance
    }
    
    var onchainBalance: OnchainBalanceModel? {
        isReadOnlyMode ? readOnlyBalanceService?.onchainBalance : balanceService?.onchainBalance
    }
    
    var totalBalance: TotalBalanceModel? {
        isReadOnlyMode ? readOnlyBalanceService?.totalBalance : balanceService?.totalBalance
    }
    

    
    // Note: Tag properties moved to WalletManager+Tags.swift
    // Note: Contact properties moved to WalletManager+Contacts.swift
    
    // MARK: - Formatted Balance Properties
    var formattedSpendableBalance: String {
        let spendableAmount = totalBalance?.totalSpendableSat ?? 0
        return BitcoinFormatter.shared.formatAmount(spendableAmount)
    }
    
    var formattedTotalBalance: String {
        let totalAmount = totalBalance?.grandTotalSat ?? 0
        return BitcoinFormatter.shared.formatAmount(totalAmount)
    }
    
    var formattedArkSpendableBalance: String {
        let arkSpendable = arkBalance?.spendableSat ?? 0
        return BitcoinFormatter.shared.formatAmount(arkSpendable)
    }
    
    var formattedOnchainSpendableBalance: String {
        let onchainSpendable = onchainBalance?.spendableSat ?? 0
        return BitcoinFormatter.shared.formatAmount(onchainSpendable)
    }
    
    // MARK: - State Check Properties
    var hasPendingBalance: Bool {
        isReadOnlyMode ? (readOnlyBalanceService?.hasPendingBalance ?? false) : (balanceService?.hasPendingBalance ?? false)
    }
    
    var hasSpendableBalance: Bool {
        isReadOnlyMode ? (readOnlyBalanceService?.hasSpendableBalance ?? false) : (balanceService?.hasSpendableBalance ?? false)
    }

    /// A secondary device that hasn't received its first CloudKit import yet.
    /// Only ever true in read-only mode — a primary reads bark directly, so
    /// "no rows yet" there means an empty wallet, not a pending sync.
    var isWaitingForInitialCloudKitSync: Bool {
        guard isReadOnlyMode else { return false }
        return readOnlyBalanceService?.isWaitingForInitialSync ?? true
    }

    var isInitialLoading: Bool {
        guard !hasLoadedOnce && !(transactionService?.hasLoadedTransactions ?? false) else {
            return false
        }
        switch freshWalletOrigin {
        case .created:
            return false
        case .imported:
            return true
        case nil:
            return isRefreshing && !hasEverSyncedSuccessfully
        }
    }
    
    /// A refresh is running while the card shows an amount. Drives the
    /// balance card's "still loading" indicator. The card renders an amount
    /// whenever `totalBalance` is non-nil, which `setModelContext` makes true
    /// from the first render on (persisted rows or synthesised zero models),
    /// so in practice this is `isRefreshing` from that point; the guard only
    /// matters before the balance service exists. The earlier
    /// `isRefreshing && hasLoadedOnce` was false for the whole launch
    /// refresh, since `hasLoadedOnce` flips when the first `performRefresh`
    /// returns — 27 s later on a mainnet wallet (device log 2026-10-12).
    var isRefreshingWithData: Bool {
        isRefreshing && totalBalance != nil
    }
    
    var arkInfo: ArkInfoModel? {
        balanceService?.arkInfo
    }

    /// Fetches `arkInfo` when the cache is empty or expired. The cache lives
    /// five minutes, so a screen that needs a server limit (the boarding
    /// minimum) must call this on open rather than hope a refresh or an X-Ray
    /// visit left a value behind. No-op before the wallet is open.
    func cacheArkInfoIfNeeded() async {
        await balanceService?.cacheArkInfoIfNeeded()
    }

    var estimatedBlockHeight: Int? {
        balanceService?.estimatedBlockHeight
    }
    
    // MARK: - Initialization
    init(useMock: Bool = false, networkConfig: NetworkConfig? = nil) {
        #if DEBUG
        // Auto-enable mock mode if wallet opening is skipped for debugging
        let skipWalletOpen = ProcessInfo.processInfo.environment["SKIP_WALLET_OPEN"] == "1" ||
                             CommandLine.arguments.contains("-skipWalletOpen")
        let shouldUseMock = useMock || skipWalletOpen
        #else
        let shouldUseMock = useMock
        #endif
        
        // Load network config with priority:
        // 1. Explicit parameter (for testing/overrides)
        // 2. Saved config from iCloud/UserDefaults (via NetworkConfigPersistence)
        // 3. Default to mainnet (handled by NetworkConfigPersistence.load())
        let config: NetworkConfig
        if let explicitConfig = networkConfig {
            config = explicitConfig
            networkConfigResolvedFromCacheAtLaunch = true
            Self.logger.info("Using explicit network config: \(config.name, privacy: .public)")
        } else {
            // Remember whether load() resolved the cache or fell back to
            // mainnet: the pre-open reconciliation treats the two differently
            // (`NetworkConfigPersistence.reapplyDecision`)
            networkConfigResolvedFromCacheAtLaunch = NetworkConfigPersistence.localCacheResolves()
            config = NetworkConfigPersistence.load()
            // Notice, not info: a launch marker the debug export must keep
            // (info entries from the launch window are purged first)
            Self.logger.notice("Network config loaded: \(config.name, privacy: .public) (resolved from cache: \(self.networkConfigResolvedFromCacheAtLaunch, privacy: .public))")
        }
        
        setupWallet(useMock: shouldUseMock, networkConfig: config)
        initializeServices()
        
        // Set up notification observer for mailbox updates (iOS only)
        #if os(iOS)
        setupMailboxNotificationObserver()
        #endif
        
        // Observe migration notifications
        observeMigrationNotifications()
        
        #if DEBUG
        if skipWalletOpen && !useMock {
            Self.logger.debug("🎭 [DEBUG] Auto-enabled mock wallet for fast debugging")
        }
        #endif
    }
    
    /// Convenience initializer for different networks
    static func forNetwork(_ networkConfig: NetworkConfig, useMock: Bool = false) -> WalletManager {
        return WalletManager(useMock: useMock, networkConfig: networkConfig)
    }
    
    private func setupWallet(useMock: Bool, networkConfig: NetworkConfig) {
        #if DEBUG
        if useMock {
            wallet = MockBarkWallet()
            return
        }
        #endif
        wallet = BarkWalletFFI(networkConfig: networkConfig, securityService: securityService)
        if wallet == nil {
            Self.logger.error("❌ Failed to initialize BarkWalletFFI with network config: \(networkConfig.name, privacy: .public)")
        } else {
            Self.logger.info("✅ Using BarkWalletFFI implementation")
        }
    }
    
    private func initializeServices() {
        guard let wallet = wallet else { return }
        
        // Initialize all services with shared task manager and cache manager
        transactionService = TransactionService(wallet: wallet, taskManager: taskManager)
        balanceService = BalanceService(wallet: wallet, taskManager: taskManager, cacheManager: cacheManager)
        feeRateService = FeeRateService(
            taskManager: taskManager,
            esploraBaseURL: { [weak self] in
                self?.networkConfig?.esploraBaseURL
            },
            maxRateSatPerVb: { [weak self] in
                // Mainnet keeps the loose sanity ceiling; worthless-coin
                // networks get the tight spam cap. Never uncapped.
                guard let self, !self.isMainnet else { return FeeRateService.mainnetMaxRateSatPerVb }
                return FeeRateService.nonMainnetMaxRateSatPerVb
            }
        )
        // AddressService requires ModelContext, so it will be initialized later in setModelContext()
        addressService = nil
        processStateService = ProcessStateService()

        buildWalletScopedServices(wallet: wallet)
    }

    /// The services `closeWalletForMigration` tears down. Built once at init
    /// and again when a device demoted in this session is promoted again:
    /// the re-promotion reopens bark but, without this, left every one of
    /// them nil, so X-Ray showed "Wallet operations service not initialized"
    /// until a relaunch (device run 2026-11-15, Device_Linking.md §14.3).
    private func buildWalletScopedServices(wallet: BarkWalletProtocol) {
        walletOperationsService = WalletOperationsService(wallet: wallet, taskManager: taskManager)
        
        // Initialize exit progression service
        exitProgressionService = ExitProgressionService(wallet: wallet)
        exitProgressionService?.setWalletManager(self)
        
        // Initialize round progression service
        roundProgressionService = RoundProgressionService(wallet: wallet)
        roundProgressionService?.setWalletManager(self)
        
        // Initialize VTXO auto-refresh service
        vtxoRefreshService = VTXORefreshService(wallet: wallet)
        vtxoRefreshService?.setWalletManager(self)
        
        // Initialize Lightning claim service
        // lightningClaimService = LightningClaimService(wallet: wallet)
        // lightningClaimService?.setWalletManager(self)
        
        // Initialize onchain transaction service
        onchainTransactionService = OnchainTransactionService(wallet: wallet, taskManager: taskManager)
        
        // Initialize transaction linking service (for movement-onchain linking)
        transactionLinkingService = TransactionLinkingService(walletManager: self)

        // Set linking service on transaction service
        transactionService?.setLinkingService(transactionLinkingService)

        // Give the exit store wallet access now that the wallet exists
        exitStore.hooks = ExitStore.WalletHooks(
            fetchExitVtxos: { [weak self] in
                try await self?.getExitVtxos() ?? []
            },
            fetchExitStatus: { [weak self] vtxoId in
                try await self?.getExitStatus(vtxoId: vtxoId, includeHistory: true, includeTransactions: true)
            },
            relinkMovements: { [weak self] in
                guard let self, let context = self.modelContext,
                      let linkingService = self.transactionLinkingService else { return }
                await linkingService.relinkExitMovements(context: context)
            }
        )
        
        // Initialize unified transaction service (merges ark + onchain)
        if let transactionService = transactionService,
           let onchainService = onchainTransactionService {
            unifiedTransactionService = UnifiedTransactionService(
                arkService: transactionService,
                onchainService: onchainService,
                walletManager: self
            )
            Self.logger.info("🔗 [WalletManager] UnifiedTransactionService initialized")
        }
        
        // Initialize relay registration service for APNs notifications
        #if os(iOS)
        let relayAPIToken = Bundle.main.object(forInfoDictionaryKey: "RelayAPIToken") as? String
        relayRegistrationService = RelayRegistrationService(relayAPIToken: relayAPIToken)
        relayRegistrationService?.onNeedsRefresh = { [weak self] in
            await self?.registerForPushNotifications(trigger: .timer)
        }
        Self.logger.info("📮 [WalletManager] RelayRegistrationService initialized\(relayAPIToken != nil ? " with API token" : " without API token")")
        #endif
        
        // Initialize wallet notification service for real-time movement updates
        walletNotificationService = WalletNotificationService(wallet: wallet)
        walletNotificationService?.setWalletManager(self)
        Self.logger.info("🔔 [WalletManager] WalletNotificationService initialized")
        
        // TagService and ContactService are initialized in init(), not here
        
        // Configure post-transaction callback
        walletOperationsService?.setTransactionCompletedCallback { [weak self] in
            // Refresh balances and reschedule VTXO notifications after transaction
            await self?.refreshAfterVTXOChange()
            // Increment backup transaction count after each transaction
            self?.processStateService?.incrementBackupTransactionCount()
            Self.logger.info("📊 DataVersion incremented to \(self?.dataVersion ?? 0) after transaction")
        }

        // At init the context is not set yet and setModelContext() wires it
        // later; on a rebuild after a migration close it already is, and
        // nothing else would apply it to the new instances
        wireModelContextIntoRebuiltServices()
    }

    /// `setModelContext` runs once, at launch. Services rebuilt after a
    /// migration close (demote → promote in one session) came back without
    /// a context, so `UnifiedTransactionService.mergeTransactions` returned
    /// early and the stored merge behind `transactions` stayed empty for
    /// the rest of the session. Its readers are the refresh-state signals
    /// `hasActiveRefresh` and `vtxoIdsBeingRefreshed`: Guard C in
    /// `VTXORefreshService`, the balance refresh status, the exit view, the
    /// fee summary (range review 2026-11-16, H1, narrowed by the pass on
    /// the fix 2026-11-17: the iOS activity list is a `@Query`, not this
    /// merge, and onchain persistence is dead code regardless). The onchain
    /// service gets the context too, for parity with launch.
    private func wireModelContextIntoRebuiltServices() {
        guard let context = modelContext else { return }
        unifiedTransactionService?.setModelContext(context)
        Self.logger.info("🔧 [WalletManager] Model context re-applied to rebuilt wallet services")
    }
    
    func setModelContext(_ context: ModelContext, caller: String = #function, file: String = #file, line: Int = #line) {
        let fileName = (file as NSString).lastPathComponent
        Self.logger.info("🔧 [WalletManager] 📞 setModelContext() CALLED")
        Self.logger.info("   ├─ From: \(fileName):\(line)")
        Self.logger.info("   └─ Function: \(caller)")
        
        self.modelContext = context
        
        // Initialize AddressService now that we have a ModelContext
        if isReadOnlyMode {
            // Read-only mode: Use ReadOnlyAddressService (no wallet required)
            if readOnlyAddressService == nil {
                readOnlyAddressService = ReadOnlyAddressService(modelContext: context)
                Self.logger.info("📍 [WalletManager] Initialized ReadOnlyAddressService for read-only mode")
            }
            // Initialize ReadOnlyBalanceService
            if readOnlyBalanceService == nil {
                readOnlyBalanceService = ReadOnlyBalanceService()
                Self.logger.info("💰 [WalletManager] Initialized ReadOnlyBalanceService for read-only mode")
            }
            readOnlyBalanceService?.setModelContext(context)
        } else if let wallet = wallet, addressService == nil {
            // Primary mode: Use full AddressService
            addressService = AddressService(wallet: wallet, taskManager: taskManager, modelContext: context)
            Self.logger.info("📍 [WalletManager] Initialized AddressService for primary mode")
        }
        
        transactionService?.setModelContext(context)
        transactionService?.setAddressService(addressService)  // ✅ Phase 3: Wire address service
        balanceService?.setModelContext(context)
        processStateService?.setModelContext(context)
        unifiedTransactionService?.setModelContext(context)  // Set context on unified service
        // Services are configured through ServiceContainer
        ServiceContainer.shared.configureServices(with: context)

        exitStore.modelContext = context
        exitStore.onStateChange = { [weak self] in
            self?.dataVersion += 1
        }

        // Load exit cache from persistent storage (before wallet initialization)
        // This allows UI to render with cached exit data immediately
        Task {
            await loadExitCacheFromDisk()
        }
    }
    
    // MARK: - Coordination Methods
    func initialize(forceReadOnly: Bool? = nil, caller: String = #function, file: String = #file, line: Int = #line) async {
        let fileName = (file as NSString).lastPathComponent
        Self.logger.info("🔧 [WalletManager] 📞 initialize() CALLED")
        Self.logger.info("   ├─ Time: \(Date())")
        Self.logger.info("   ├─ From: \(fileName):\(line)")
        Self.logger.info("   └─ Function: \(caller)")
        if let forced = forceReadOnly {
            Self.logger.info("   ├─ forceReadOnly: \(forced)")
        }
        
        // Joined callers set and clear the flag together with the task they
        // join; they all return when the one task finishes
        isInitializing = true
        defer { isInitializing = false }
        startWatchingForNetworkReturn()

        await taskManager.execute(key: "initialize") {
            Self.logger.info("🔧 [WalletManager] initialize execute at \(Date())")
            await self.performInitialization(forceReadOnly: forceReadOnly)
            Self.logger.info("🔧 [WalletManager] initialize execute done at \(Date())")
            LaunchTiming.logWalletReady(initialized: self.isInitialized)
        }
    }
    
    /// Why this device is read-only. A missing seed beats not-primary as the
    /// explanation, because the seed is the actionable gap (wait for iCloud
    /// Keychain sync, or enter the recovery phrase).
    private func currentReadOnlyReason() -> ReadOnlyReason {
        securityService.hasMnemonic() ? .notPrimary : .seedNotSynced
    }

    /// Checks if this device is in read-only mode (not the primary device)
    private func checkReadOnlyMode() async {
        let deviceService = ServiceContainer.shared.deviceRegistrationService

        do {
            if let currentDevice = try await deviceService.getCurrentDevice() {
                isReadOnlyMode = !currentDevice.isPrimaryDevice

                // Update process state service with read-only mode status
                processStateService?.updateReadOnlyMode(isReadOnly: isReadOnlyMode, reason: isReadOnlyMode ? currentReadOnlyReason() : nil)
                
                if isReadOnlyMode {
                    Self.logger.info("🔒 [WalletManager] Device is in read-only mode (not primary device)")
                } else {
                    Self.logger.info("✅ [WalletManager] Device is primary - full wallet mode")
                }
            } else {
                // No row for this device. Primary is claimed by an explicit
                // action that writes the row first (create, import, promote),
                // so a missing row is "unknown", and unknown is read-only
                // (Device_Linking.md §2.3, contract rule 28). Recovery when
                // this is wrong: the Devices screen offers promotion while no
                // primary row is visible.
                isReadOnlyMode = true
                processStateService?.updateReadOnlyMode(isReadOnly: true, reason: currentReadOnlyReason())
                Self.logger.error("🔒 [WalletManager] No device registration yet — read-only until this device registers")
            }
        } catch {
            // Same rule: an unreadable registry is not evidence of primary
            isReadOnlyMode = true
            processStateService?.updateReadOnlyMode(isReadOnly: true, reason: currentReadOnlyReason())
            Self.logger.error("🔒 [WalletManager] Failed to check device status: \(error). Read-only until the registry answers")
        }
    }
    
    /// Points the wallet object at the network the account says this wallet is on,
    /// before any path opens the wallet database (contract rule 22).
    ///
    /// The wallet is built in `init` from the local UserDefaults cache, which can be
    /// missing (reinstall, local deletion + rejoin) or stale-but-present (a network
    /// switch that reached iCloud but not this device). Either way bark then opens on
    /// the wrong network: a whole session against the wrong chain, and on the next
    /// launch — cache corrected by then — the network-mismatch refusal that looked
    /// like total data loss in the 2026-08-20 incident.
    ///
    /// Gating this on "no local config" is what let it happen: `syncFromiCloud()`
    /// writes the same UserDefaults key the guard read, so MainView's `.task` sync
    /// disarmed the recovery seconds before `initialize()` ran (2026-09-23), and the
    /// stale-but-present case was never covered at all.
    ///
    /// Reconciling only *before* an open matters as much as reconciling at all: the
    /// create/import paths set the network, save it locally, and mirror to iCloud
    /// asynchronously, then call `initialize()` with the wallet already open. There
    /// the local value is the newer one, so syncing would overwrite the just-saved
    /// config with a stale iCloud id and re-point a live wallet.
    ///
    /// Internal, not private: the background wake path in
    /// `WalletManager+Notifications` opens the wallet too and must reconcile first.
    func reconcileNetworkConfigBeforeWalletOpen() async {
        guard let wallet else { return }

        if (wallet as? BarkWalletFFI)?.isWalletOpen == true {
            Self.logger.info("🌐 Network config: wallet already open on \(wallet.networkConfig.name, privacy: .public) — leaving it alone")
            return
        }

        await NetworkConfigPersistence.syncFromiCloud()

        switch NetworkConfigPersistence.reconciliation(
            walletNetworkId: wallet.networkConfig.id,
            cachedConfigId: NetworkConfigPersistence.savedConfigId(),
            storedConfig: NetworkConfigPersistence.storedConfig()
        ) {
        case .inSync:
            Self.logger.info("🌐 Network config in sync before wallet open: \(wallet.networkConfig.name, privacy: .public)")

        case .reapply(let config):
            // Re-check after the awaits above: the guard at the top goes
            // stale across suspension points, and the background wake path
            // isn't serialized with the "initialize" funnel — re-pointing a
            // wallet that opened mid-reconcile is exactly what rule 22 forbids
            if (wallet as? BarkWalletFFI)?.isWalletOpen == true {
                Self.logger.warning("🌐 Network config mismatch, but the wallet opened during reconciliation — leaving it alone (rule 22)")
                return
            }
            let databaseExists = ["db.sqlite", "bark.sqlite"].contains {
                FileManager.default.fileExists(atPath: wallet.walletDir.appendingPathComponent($0).path)
            }
            switch NetworkConfigPersistence.reapplyDecision(
                current: wallet.networkConfig,
                currentResolvedFromCache: networkConfigResolvedFromCacheAtLaunch,
                cached: config,
                walletDatabaseExists: databaseExists
            ) {
            case .reapply:
                Self.logger.warning("🌐 Network config mismatch before wallet open — wallet was built on \(wallet.networkConfig.name, privacy: .public), account says \(config.name, privacy: .public); re-applying")
                wallet.updateNetworkConfig(config)
            case .keepCurrent(let reason):
                // The sync above already wrote the account's value into the
                // local cache; put this device's config back locally so the
                // next launch does not open the database with the other
                // server's config. The account's value is left alone: two
                // devices on different servers must not fight over it.
                Self.logger.error("🌐 Network config: account says \(config.name, privacy: .public) but keeping \(wallet.networkConfig.name, privacy: .public): \(reason, privacy: .public)")
                NetworkConfigPersistence.saveLocally(wallet.networkConfig)
            }

        case .noUsableConfig:
            // Normal on a first install: onboarding sets the network. Only a problem
            // when a wallet exists that the default network could fail to open.
            if securityService.hasMnemonic() {
                Self.logger.error("❌ No usable network config locally or in iCloud — wallet open will use \(wallet.networkConfig.name, privacy: .public) and may fail with a network mismatch")
            } else {
                Self.logger.notice("🌐 No network config yet — onboarding will set one (wallet object on \(wallet.networkConfig.name, privacy: .public))")
            }
        }
    }

    private func performInitialization(forceReadOnly: Bool? = nil) async {
        Self.logger.info("🔧 [WalletManager] Starting initialization...")
        let generation = closeGeneration

        // A background relay wake may be opening the database right now. A
        // second open of the same directory is refused by bark, and the steps
        // below must not judge or move files that open is using
        while isHeadlessOpenInFlight {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        }

        // A database that never became a wallet counts as none, for the
        // network reconcile, the restore decision and the open alike
        if let ffiWallet = wallet as? BarkWalletFFI, !ffiWallet.isWalletOpen {
            WalletBackupService(walletDirectory: ffiWallet.walletDir).setAsideDatabaseWithoutWallet()
        }

        // Step 0-pre: Reconcile the wallet's network against the account BEFORE
        // anything opens the wallet (contract rule 22).
        await reconcileNetworkConfigBeforeWalletOpen()

        // Step 0a: CRITICAL - Check the access evidence BEFORE opening wallet
        // (contract rules 14 and 28): demotion, a secondary row, or no
        // evidence at all each keep bark closed
        let access = await walletAccessVerdict()
        if case .block(let reason) = access {
            Self.logger.warning("🔒 [WalletManager] Wallet access blocked (\(String(describing: reason), privacy: .public)) - switching to read-only mode")
            isReadOnlyMode = true
            processStateService?.updateReadOnlyMode(isReadOnly: true, reason: currentReadOnlyReason())
            
            // Initialize in read-only mode instead
            await initializeReadOnlyMode()
            return
        }
        
        // Step 0b: Determine read-only mode
        if let forced = forceReadOnly {
            // Caller explicitly specified read-only mode (from SecurityService detection)
            isReadOnlyMode = forced
            processStateService?.updateReadOnlyMode(isReadOnly: forced, reason: forced ? currentReadOnlyReason() : nil)
            Self.logger.info("✅ [WalletManager] Read-only mode set explicitly: \(forced)")
        } else {
            // Fallback: Check device registration (may have race conditions)
            await checkReadOnlyMode()
        }
        
        // Step 0c: CRITICAL - For primary devices, check if wallet backup needs to be restored
        var slotRestoreParkedLocalDatabase = false
        var mayReopen = false
        if !isReadOnlyMode {
            // Judged before the restore and the open can touch the files, but
            // on this device's own database, not a slot copy a kill left live
            if let ffiWallet = wallet as? BarkWalletFFI, !ffiWallet.isWalletOpen {
                putBackStrandedDatabaseIfAny(walletDirectory: ffiWallet.walletDir)
            }
            mayReopen = Self.mayReopen(after: (wallet as? BarkWalletFFI)?.slotRestoreDecision(
                primaryTenureStart: await ServiceContainer.shared.deviceRegistrationService.currentPrimaryTenureStart()
            ))
            slotRestoreParkedLocalDatabase = await restoreWalletIfNeeded()
        }
        
        // Closed while the steps above awaited (account mismatch, demotion,
        // unlink): step 0b may have undone the close's read-only mode, so ask
        // the counter, and open nothing behind the screen that replaced this
        guard closeGeneration == generation else {
            Self.logger.warning("🔒 [WalletManager] Wallet closed during initialization — not opening it")
            isInitialized = false
            return
        }

        // Step 1: Branch based on read-only mode
        if isReadOnlyMode {
            await initializeReadOnlyMode()
        } else {
            await initializePrimaryMode(
                slotRestoreParkedLocalDatabase: slotRestoreParkedLocalDatabase,
                mayReopen: mayReopen,
                generation: generation
            )
        }
    }
    
    /// Initialize wallet in full mode (primary device with ASP connection)
    /// - Parameter slotRestoreParkedLocalDatabase: `restoreWalletIfNeeded`
    ///   replaced this device's database with the slot copy and parked the
    ///   original; the open below decides which one stays.
    /// - Parameter mayReopen: whether a failed open may be retried without a
    ///   relaunch (`mayReopen(after:)`).
    /// - Parameter generation: `closeGeneration` when initialization started.
    private func initializePrimaryMode(slotRestoreParkedLocalDatabase: Bool, mayReopen: Bool, generation: Int) async {
        guard let wallet = wallet else {
            error = "Wallet not available"
            return
        }
        
        Self.logger.info("🔧 [WalletManager] Initializing in PRIMARY mode (full wallet access)")

        // A demotion earlier in this session tore the wallet-scoped services
        // down; a re-promotion needs them back before anything below uses them
        if walletOperationsService == nil {
            Self.logger.notice("🔧 [WalletManager] Rebuilding wallet services after a migration close")
            buildWalletScopedServices(wallet: wallet)
        }
        
        // Step 1: Explicitly open the wallet if it exists (FFI only)
        if let ffiWallet = wallet as? BarkWalletFFI {
            // The slot copy may have replaced this device's own database a
            // moment ago. Keep whichever one opens: the original is dropped
            // the moment the copy has opened (before anything else, so a
            // kill in that window cannot roll back what bark already wrote),
            // and a copy that fails to open is put back out of the way and the
            // original reopened (range review 2026-11-16, D2). The import
            // flows do the same with the same helpers.
            let backupService = WalletBackupService(walletDirectory: ffiWallet.walletDir)
            var confirmSlotRestore: (@MainActor () -> Void)?
            if slotRestoreParkedLocalDatabase {
                confirmSlotRestore = { backupService.discardPreservedDatabase() }
            }
            var opened = await ffiWallet.openWalletIfNeeded(onOpened: confirmSlotRestore)
            if slotRestoreParkedLocalDatabase, !opened {
                do {
                    Self.logger.error("❌ [WalletManager] The database restored from the backup slot did not open — putting this device's own database back")
                    try backupService.rollBackUserBackupRestore()
                    opened = await ffiWallet.openWalletIfNeeded()
                    Self.logger.notice("↩️ [WalletManager] Own database put back after the slot copy failed to open (reopened: \(opened))")
                } catch {
                    Self.logger.error("❌ [WalletManager] Could not put this device's own database back: \(error.localizedDescription)")
                }
            }
            if !opened {
                if securityService.hasMnemonic() {
                    // A seed exists but the wallet database could not be opened -
                    // this is an error state (e.g. network/database mismatch),
                    // not a first-launch situation
                    Self.logger.error("❌ Wallet failed to open despite mnemonic in Keychain")
                    error = "Wallet could not be opened. Please restart the app or contact support."
                    walletOpenFailed = mayReopen && closeGeneration == generation
                    // No handshake can run without the wallet, so this is the
                    // connection verdict, with the reason most launches have
                    processStateService?.updateConnectionStatus(
                        connected: false,
                        error: String(localized: "connection_error_wallet_not_open", defaultValue: "Your wallet couldn’t be opened. Check your internet connection and try again.")
                    )
                } else {
                    Self.logger.info("ℹ️ No existing wallet to open - user needs to create or import")
                }
                isInitialized = false
                return
            }
            walletOpenFailed = false
            Self.logger.notice("✅ Wallet opened successfully")

            // A demotion or live unlink can land while the open was awaiting
            // the FFI; `closeWalletForMigration` then found no handle to shut
            // and only flipped the mode. Honour it here, or the daemon would
            // run under a read-only UI for the rest of the session.
            if isReadOnlyMode || closeGeneration != generation {
                Self.logger.warning("🔒 [WalletManager] Mode changed to read-only during the open — shutting the wallet down again")
                await ffiWallet.shutdownWallet(backingUp: false)
                isInitialized = false
                return
            }
            
            ffiWallet.checkOnchainScan(
                primaryTenureStart: await ServiceContainer.shared.deviceRegistrationService.currentPrimaryTenureStart()
            )

            // The daemon is already running: every `Wallet.open` in the app
            // leaves `WalletOpenArgs.runDaemon` at its default `true`, and
            // bark starts the daemon inside `open` (bark-0.9.3 `lib.rs`,
            // `if args.run_daemon { ret.start_daemon() }`). A second
            // `runDaemon()` here hit bark's "already running" warning on
            // every launch while the wrapper logged success. No path stops
            // the daemon and keeps the handle: `stopDaemonWait` runs only
            // from shutdown and from the import rollback that deletes the
            // database (`Initialization/Launch_Performance.md` §2).
            Self.logger.info("🤖 Wallet daemon running (started by Wallet.open)")
        }
        
        // Step 2: Check wallet existence using SecurityService (Keychain)
        let walletExists = securityService.hasMnemonic()
        
        if walletExists {
            Self.logger.info("✅ Wallet mnemonic found in Keychain - wallet exists on \(self.currentNetworkName)")
            isInitialized = true
            isFirstRefreshAfterOpen = true
            
            #if DEBUG
            Self.logger.debug("📍 [ADDRESS TRACE] performInitialization() about to call refresh()")
            Self.logger.debug("   This will trigger address generation")
            #endif
            
            // Load all wallet data for existing wallet
            await refresh()

            // A demotion, unlink or deletion can land while the refresh waits
            // on the network; its reset stopped the services started below
            guard !walletClosed(since: generation) else {
                Self.logger.warning("🔒 [WalletManager] Wallet closed during the launch refresh — not starting services")
                return
            }
            
            // Refresh exit cache now that wallet is initialized
            // This updates the persistent cache loaded earlier with fresh data
            await refreshExitCache()
            
            // Seed default tags/contacts if appropriate (after data is
            // loaded): created wallets seed now, everything else waits for
            // the first CloudKit import so a reinstall can't duplicate the
            // account's existing defaults
            await seedDefaultDataIfAppropriate()
            
            // Ensure arkInfo is loaded before starting services that depend on it
            if arkInfo == nil {
                Self.logger.info("ℹ️ [WalletManager] arkInfo not yet loaded, caching now...")
                await balanceService?.cacheArkInfoIfNeeded()
                if arkInfo != nil {
                    Self.logger.info("✅ [WalletManager] arkInfo cached successfully")
                } else {
                    Self.logger.warning("⚠️ [WalletManager] Failed to cache arkInfo")
                }
            }
            
            // Start background progression services
            exitProgressionService?.start()
            roundProgressionService?.start()
            vtxoRefreshService?.start()
            lightningClaimService?.start()
            
            // Start wallet notification service for real-time updates
            if let transactionService = transactionService {
                walletNotificationService?.setTransactionService(transactionService)
                walletNotificationService?.start()
            }
            
            // Register for push notifications now that wallet is initialized
            #if os(iOS)
            Task {
                await registerForPushNotifications()
            }
            #endif
        } else {
            Self.logger.warning("⚠️ No mnemonic found in Keychain - wallet needs to be created or imported on \(self.currentNetworkName)")
            isInitialized = false
        }
    }
    
    /// Seed default tags/contacts per `defaultDataSeedingDecision`: created
    /// wallets seed immediately (provably nothing to import), read-only
    /// devices never seed, and every other launch — imports, reinstalls,
    /// ordinary launches with an empty-looking store — waits for the first
    /// CloudKit import (90 s timeout so an iCloud-signed-out import doesn't
    /// starve; insert-time dedup is the backstop for the timeout residual).
    func seedDefaultDataIfAppropriate() async {
        switch Self.defaultDataSeedingDecision(
            isReadOnlyMode: isReadOnlyMode,
            origin: freshWalletOrigin,
            firstImportCompleted: cloudKitFirstImportGate.firstImportCompleted
        ) {
        case .doNotSeed:
            Self.logger.info("🌱 Default-data seeding: read-only device — not seeding")

        case .seedNow:
            await runSeedingFunnels()

        case .waitForFirstImport:
            Self.logger.info("🌱 Default-data seeding: waiting for the first CloudKit import before deciding")
            Task { [weak self] in
                guard let self else { return }
                _ = await self.cloudKitFirstImportGate.waitForFirstImport(timeout: .seconds(90))
                // The role can flip while we wait (demotion mid-launch)
                guard !self.isReadOnlyMode else { return }
                await self.runSeedingFunnels()
            }
        }
    }

    private func runSeedingFunnels() async {
        // The `.waitForFirstImport` branch reaches here from a free task up to
        // 90 s after launch; a full wipe inside that window must not get the
        // defaults re-seeded into the wiped account (contract rule 17)
        guard !isDeletionInProgress, isInitialized else {
            Self.logger.notice("🌱 Default-data seeding skipped — wallet deleted or closed while waiting")
            return
        }
        await createDefaultTagsIfNeeded()
        // The default contact is the faucet, which pays through Second's signet
        // server only (not "any non-mainnet chain")
        if hasSignetFaucet {
            await createDefaultContactsIfNeeded()
        }
    }

    /// Initialize wallet in read-only mode (secondary device with CloudKit sync only)
    private func initializeReadOnlyMode() async {
        Self.logger.info("🔒 [WalletManager] Initializing in READ-ONLY mode (CloudKit sync only)")
        
        // Initialize ReadOnlyAddressService if not already done
        // (It might not exist if setModelContext was called before isReadOnlyMode was set)
        if readOnlyAddressService == nil, let context = modelContext {
            readOnlyAddressService = ReadOnlyAddressService(modelContext: context)
            Self.logger.info("📍 [WalletManager] Initialized ReadOnlyAddressService in initializeReadOnlyMode")
        }
        
        // Initialize ReadOnlyBalanceService if not already done
        if readOnlyBalanceService == nil {
            readOnlyBalanceService = ReadOnlyBalanceService()
            if let context = modelContext {
                readOnlyBalanceService?.setModelContext(context)
            }
            Self.logger.info("💰 [WalletManager] Initialized ReadOnlyBalanceService in initializeReadOnlyMode")
        }
        
        // Check if wallet data exists via CloudKit sync
        // We don't check for local wallet file or mnemonic since this is a secondary device
        let deviceService = ServiceContainer.shared.deviceRegistrationService
        
        do {
            // Verify we have a valid device registration with wallet info
            if let currentDevice = try await deviceService.getCurrentDevice(),
               !currentDevice.walletHash.isEmpty {
                Self.logger.info("✅ [WalletManager] Device registered with wallet hash - enabling read-only access")
                isInitialized = true

                // No default tags or contacts here: seeding is the primary
                // device's job (see createDefaultTagsIfNeeded), and the
                // primary's copies arrive over CloudKit.

                // Load addresses from database (CloudKit-synced)
                await readOnlyAddressService?.loadAddresses()
                Self.logger.info("📍 [WalletManager] Loaded addresses from database in read-only mode")
                
                Self.logger.info("✅ [WalletManager] Read-only mode initialized successfully")
            } else {
                Self.logger.info("ℹ️ [WalletManager] No wallet data available yet - user needs to set up wallet on primary device")
                isInitialized = false
            }
        } catch {
            Self.logger.error("❌ [WalletManager] Failed to initialize read-only mode: \(error)")
            isInitialized = false
            self.error = "Failed to initialize read-only mode: \(error.localizedDescription)"
        }
    }
    
    /// Centralized refresh - orchestrates all services
    func refresh(caller: String = #function, file: String = #file, line: Int = #line) async {
        let fileName = (file as NSString).lastPathComponent
        Self.logger.notice("🔄 [WalletManager] 📞 refresh() CALLED")
        Self.logger.info("   ├─ From: \(fileName):\(line)")
        Self.logger.info("   └─ Function: \(caller)")

        // A refresh that starts inside the wipe window (a mailbox push is the
        // only caller reachable from the delete screen) would re-insert every
        // row the cleanup service just deleted (contract rule 17). The delete
        // screen already waits for a running refresh before it offers the
        // button; this closes the gap for one that starts afterwards. Checked
        // before the counter, so the skipped call never flips `isRefreshing`
        // and the cleanup service's own re-check cannot abort on it (review
        // 2026-10-15).
        if isDeletionInProgress {
            Self.logger.notice("⏭️ [Refresh] Skipped — wallet deletion in progress")
            return
        }

        // Increment counter and set isRefreshing if this is the first active call
        activeRefreshCount += 1
        let refreshNumber = activeRefreshCount
        Self.logger.info("🔄 [REFRESH STATE] Active refresh count: \(self.activeRefreshCount), refresh #\(refreshNumber)")
        
        if activeRefreshCount == 1 {
            Self.logger.info("🔄 [REFRESH STATE] Setting isRefreshing = true (first active refresh)")
            isRefreshing = true
            isArkBalanceRefreshing = true
            isOnchainBalanceRefreshing = true
        } else {
            Self.logger.info("🔄 [REFRESH STATE] Additional concurrent refresh call (not changing isRefreshing)")
        }
        
        defer {
            // Decrement counter and clear isRefreshing only when all calls complete
            activeRefreshCount -= 1
            Self.logger.info("🔄 [REFRESH STATE] Refresh #\(refreshNumber) completed. Active count now: \(self.activeRefreshCount)")
            
            if activeRefreshCount == 0 {
                Self.logger.info("🔄 [REFRESH STATE] Setting isRefreshing = false (all refreshes complete)")
                isRefreshing = false
                isArkBalanceRefreshing = false
                isOnchainBalanceRefreshing = false
            }
        }
        
        await taskManager.execute(key: "refresh") {
            await self.performRefresh()
        }
        
        Self.logger.info("🔄 [REFRESH STATE] refresh() #\(refreshNumber) returning")
    }
    
    /// The whole pass under one task assertion. Step 2b and Step 3 save
    /// movement rows and the balance cache, and bark's own sync writes its
    /// database; a foreground refresh the user walks away from used to run
    /// those writes bare, and a process suspended mid-commit is killed
    /// (0xdead10cc). No kill on record is traced to this path; the span
    /// closes the shape the writer audit found open. On a push wake this
    /// nests inside the `mailbox-push-refresh` span; independent begin/end
    /// pairs are allowed to overlap. Best-effort, like every assertion: a
    /// refused one runs the pass unprotected, as before
    /// (`Features/Background_Execution.md` §4 writer audit, DECIDED 2026-12-19).
    private func performRefresh() async {
        await withBackgroundActivityAssertion("wallet-refresh") {
            await performRefreshSteps()
        }
    }

    private func performRefreshSteps() async {
        Self.logger.info("WalletManager.performRefresh")

        #if DEBUG
        Self.logger.debug("📍 [ADDRESS TRACE] WalletManager.performRefresh() starting address load")
        Self.logger.debug("   📞 Called from:")
        Thread.callStackSymbols.prefix(6).enumerated().forEach { index, symbol in
            Self.logger.debug("      \(index): \(symbol)")
        }
        #endif

        // `hasLoadedOnce` ends Activity's loading skeleton, so it flips only
        // after a pass that read data: the read-only re-read below, or the
        // full pass past the two skips. It used to sit in a `defer` above
        // them, and a mailbox push during launch (skipped, database not
        // open) showed the empty state before the first sync (code review
        // 2026-10-21, fixed 2026-12-19).

        // A read-only device has no server session: every step below would fail
        // and leave an error banner behind. Its data arrives over CloudKit, so
        // pull-to-refresh means "re-read what has synced".
        if isReadOnlyMode {
            Self.logger.info("🔒 [Refresh] Read-only mode — re-reading CloudKit-synced data")
            readOnlyBalanceService?.refreshBalances()
            await readOnlyAddressService?.loadAddresses()
            hasLoadedOnce = true
            return
        }

        guard wallet != nil else {
            error = "Wallet not initialized"
            return
        }

        // The wallet object exists long before bark's database is open (launch
        // opens it in initializePrimaryMode). A refresh in that window — e.g. a
        // mailbox push during startup — would fail every FFI read with
        // walletNotInitialized. Skip quietly: the launch path runs its own
        // refresh() right after the open (contract rule 7b).
        if let ffiWallet = wallet as? BarkWalletFFI, !ffiWallet.isWalletOpen {
            Self.logger.notice("⏭️ [Refresh] Skipped — wallet database not open yet")
            return
        }

        let generation = closeGeneration
        defer {
            refreshContinuesOffline = false
            refreshHasPublishedArkData = false
            dialFailureBesidePass = nil
            // A pass whose wallet was closed under it loaded nothing for the
            // next wallet; the close has already cleared the flag
            if closeGeneration == generation { hasLoadedOnce = true }
        }

        // The one server signal this pass trusts: Step 1's handshake
        // (`reconnectServer`, which fails when the server does not answer).
        // Step 2a's `sync()` never throws — bark swallows its errors and the
        // FFI returns `Ok(())` — so counting it made every refresh that
        // reached Step 2 "connected" and the app could never show
        // disconnected once the wallet was open (CONFIRMED, adversarial pass
        // 2026-10-12; fixed 2026-12-21, `Features/Offline_Experience.md` §2).
        // A failed handshake stays on screen until the next refresh, which is
        // the retry: launch, pull-to-refresh, a mailbox push, the takeover
        // reconcile, the exit and pending-rounds views (DECIDED 2026-12-21:
        // no extra timer). A foreground return runs no refresh today
        // (adversarial pass 2026-12-21, F1); the Tier 1 reconnect item owns
        // that path.
        var handshakeSucceeded = false
        var handshakeError: String?
        let lateHandshakesAtStart = lateHandshakes

        // The step markers below log at notice level, not info: on device,
        // info-level entries live in memory buffers whose oldest entries are
        // purged as they fill, and the launch is the noisiest window, so the
        // debug export lost every launch marker three times on 2026-10-14.
        // Notice-level entries go to the data store (OSLogType docs). Keep
        // the markers free of private interpolations.

        // Step 1: Ensure server connection is fresh
        Self.logger.notice("🔄 [Refresh] Step 1: Refreshing server connection...")
        // The first pass after an open retries for a few seconds: the server
        // poll at the open used to absorb a first dial that failed because
        // the radio or DNS was not up yet. Every other pass makes one attempt;
        // the next refresh is its retry (Offline_Experience.md §2.1).
        let retriesHandshake = isFirstRefreshAfterOpen
        isFirstRefreshAfterOpen = false
        let connected = retriesHandshake ? await refreshServerAfterOpen() : await refreshServer()
        // Closed while dialling: the reset has cleared the verdict and stopped
        // the services, so this pass must not write either back
        guard !walletClosed(since: generation) else {
            Self.logger.notice("⏭️ [Refresh] Stopped after Step 1 — wallet closed meanwhile")
            return
        }
        if connected {
            handshakeSucceeded = true
            Self.logger.notice("✅ [Refresh] Server connection successful \(LaunchTiming.secondsSinceAnchor, privacy: .public)s after launch anchor")
            // Publish "connected" now, not at Step 4: the onchain steps
            // took ~25 s on a launch, and until Step 4 wrote the
            // flag the Activity screen showed "no Ark connection" for that
            // whole window although the server had answered in ~1 s
            // (device log 2026-10-12). Both verdicts are written here and
            // again at Step 4: with the handshake the only signal there is
            // nothing left for Step 4 to learn, and waiting for it would
            // keep a stale "connected" on screen while Steps 2–3 ran their
            // network calls to failure (adversarial pass 2026-12-21, F3).
            processStateService?.updateConnectionStatus(connected: true)
        } else {
            // `refreshServer` put the handshake failure into `error`; keep it
            // here because the service-error pass below resets `error`
            handshakeError = error
            if lateHandshakes == lateHandshakesAtStart {
                processStateService?.updateConnectionStatus(connected: false, error: handshakeError)
            }
            refreshContinuesOffline = true
            Self.logger.warning("⚠️ [Refresh] Server handshake failed \(LaunchTiming.secondsSinceAnchor, privacy: .public)s after launch anchor, continuing with the local reads; status shows disconnected until the next refresh")
        }
        
        // Step 2a: Ark sync — mailbox, pending rounds/boards/sends, Lightning
        // claims, fee rates. bark's `Wallet::sync` does not touch the onchain
        // wallet (tag `bark-0.7.1`, `bark/src/lib.rs:1980`, verified
        // 2026-10-14), so it runs first: new movements are written here,
        // seconds before the onchain BDK sync would have let Step 3 read them
        // (Features/Launch_Ark_First_Refresh.md).
        Self.logger.notice("🔄 [Refresh] Step 2a: Syncing Ark wallet state with server...")
        // Failed or cut short, the pass continues: the reads below show the
        // last-known local state
        let arkSyncFinished = await syncArkForRefresh(handshakeSucceeded: handshakeSucceeded)

        // Step 2b: early Ark publish. Both are local reads of bark's database.
        // The movements upsert saves into SwiftData, which is what the iOS
        // Activity list renders; the Ark balance publishes through the balance
        // service beside the persisted onchain figure. Step 3 repeats both
        // reads a second time (idempotent upsert, second balance read). Runs
        // even when Step 2a failed, as Step 3 always did on that path.
        //
        // The movements read is the read-your-own-writes variant: Step 2a
        // just wrote, and the joining `refreshTransactions()` could attach to
        // a notification-path read that started before the sync and publish
        // the pre-sync list as the early publish (adversarial pass
        // 2026-10-14). The Ark balance read has only the joining form, so on a
        // non-launch refresh it may publish a pre-sync figure that Step 3
        // corrects; accepted, see the plan's review record.
        Self.logger.notice("🔄 [Refresh] Step 2b: Early Ark publish (movements + Ark balance)...")
        await publishArkData()
        Self.logger.notice("✅ [Refresh] Step 2b: Early Ark publish done \(LaunchTiming.secondsSinceAnchor, privacy: .public)s after launch anchor")
        // The Ark total on the balance details view settles here; the
        // onchain one keeps its wave through the BDK sync below
        isArkBalanceRefreshing = false
        refreshHasPublishedArkData = handshakeSucceeded && arkSyncFinished

        // Before the addresses: a database behind the shared list would hand
        // out one that is already in it
        do {
            try await (wallet as? BarkWalletFFI)?.revealKnownOnchainAddresses(addressService?.knownOnchainAddresses() ?? [])
        } catch {
            Self.logger.error("❌ [Refresh] Could not reveal the known onchain addresses: \(error.localizedDescription, privacy: .public)")
        }

        // Step 2c: the pass's one onchain sync.
        // Addresses first: on a fresh import, loading them reveals the wallet's
        // first onchain address, and bark's revealed-SPK sync scans nothing
        // until at least one is revealed (contract rule 7).
        #if DEBUG
        Self.logger.debug("📍 [ADDRESS TRACE] Refresh calling addressService.loadAddresses()")
        #endif
        await addressService?.loadAddresses()
        // On its own, not in the Step 3 group: while a fresh import walks its
        // history the balance overcounts (a change output looks unspent until
        // its spending tx is found). Only a walk that fails halfway or hits
        // the round limit still leaves such a balance, until the next refresh.
        // A failure lands in the service's `error`, checked below.
        Self.logger.notice("🔄 [Refresh] Step 2c: Syncing onchain wallet...")
        await onchainTransactionService?.syncWallet()
        // Closed while syncing: the reads below would fail and leave an error
        // on a device that no longer owns the wallet
        guard !walletClosed(since: generation) else {
            Self.logger.notice("⏭️ [Refresh] Stopped after Step 2c — wallet closed meanwhile")
            return
        }

        // Step 3: Coordinate service refreshes in parallel where possible
        Self.logger.notice("🔄 [Refresh] Step 3: Refreshing wallet data (balances, transactions, block height)...")

        await withTaskGroup(of: Void.self) { group in
            // Balance service handles its own coordination
            group.addTask {
                await self.balanceService?.refreshAllBalances()
            }

            // Transaction refresh (Ark transactions)
            group.addTask {
                await self.transactionService?.refreshTransactions()
            }
            
            // Onchain history: a local read plus block times over the network
            group.addTask {
                await self.onchainTransactionService?.refreshTransactions()
            }

            // Block height fetch (needed for VTXO expiry calculations)
            group.addTask {
                do {
                    _ = try await self.getLatestBlockHeight()
                } catch {
                    Self.logger.warning("⚠️ [Refresh] Failed to fetch block height: \(error)")
                }
            }

            // Onchain fee rate refresh (best effort, keeps last-known-good on failure)
            group.addTask {
                await self.feeRateService?.refresh()
            }
        }
        // The onchain balance was read after the sync; its total settles
        isOnchainBalanceRefreshing = false

        // Merge transactions from both sources after refresh
        Self.logger.notice("🔄 [Refresh] Step 3.1: Merging ark + onchain transactions...")
        await unifiedTransactionService?.mergeTransactions()
        
        // Check for errors from services and log them for debugging
        if let addressError = addressService?.error {
            Self.logger.warning("⚠️ [Refresh] AddressService error: \(addressError)")
            self.error = addressError
        }
        else if let transactionError = transactionService?.error {
            Self.logger.warning("⚠️ [Refresh] TransactionService error: \(transactionError)")
            self.error = transactionError
        }
        else if let balanceError = balanceService?.error {
            Self.logger.warning("⚠️ [Refresh] BalanceService error: \(balanceError)")
            self.error = balanceError
        }
        else if let onchainTxError = onchainTransactionService?.error {
            Self.logger.warning("⚠️ [Refresh] OnchainTransactionService error: \(onchainTxError)")
            self.error = onchainTxError
        } else {
            error = nil
        }
        
        // Step 4: After successful refresh, update process state service and exit cache
        Self.logger.notice("🔄 [Refresh] Step 4: Updating process states and exit cache (handshake \(handshakeSucceeded ? "ok" : "failed", privacy: .public))...")
        await refreshProcessStates(connectionError: dialFailureBesidePass ?? handshakeError) {
            self.dialFailureBesidePass == nil
                && (handshakeSucceeded || self.lateHandshakes != lateHandshakesAtStart)
        }
        await refreshExitCache()
        
        if error == nil && handshakeSucceeded {
            Self.logger.info("✅ All wallet data refreshed successfully on \(self.currentNetworkName)")
        } else if error == nil {
            Self.logger.warning("⚠️ Wallet data re-read locally on \(self.currentNetworkName); the server handshake failed")
        } else {
            Self.logger.warning("⚠️ Wallet refresh completed with errors on \(self.currentNetworkName)")
        }

        // Not after a sync that was cut short: an empty cache proves nothing then
        if handshakeSucceeded && arkSyncFinished && !hasEverSyncedSuccessfully {
            hasEverSyncedSuccessfully = true
            UserDefaults.standard.set(true, forKey: UserDefaults.initialSyncCompletedKey)
            Self.logger.info("📌 First successful sync recorded - future launches will trust an empty transaction cache")
        }
        
        startOnchainScanIfOwed()

        // CRITICAL: Always increment dataVersion to trigger UI updates, even if there were errors
        // This ensures the UI shows whatever data we did manage to fetch
        dataVersion += 1
        Self.logger.notice("📊 DataVersion incremented to \(self.dataVersion) after refresh (triggers UI update)")
    }
    
    /// Scans the onchain history once after this device became primary, beside
    /// the app: it takes seconds, and nobody has to wait for it. The refresh
    /// before it has already found what the listed addresses hold. After a
    /// failure the next refresh starts it again.
    private func startOnchainScanIfOwed() {
        let generation = closeGeneration
        guard let ffiWallet = wallet as? BarkWalletFFI, ffiWallet.isOnchainScanOwed, onchainScanGeneration != generation else { return }
        onchainScanGeneration = generation
        // Counted: bark writes the result by path, and a deletion plus a new
        // wallet in the meantime would get it
        runningServerCalls += 1
        Task {
            Self.logger.notice("🔎 [OnchainScan] First look at the whole onchain history on this device since it became primary")
            do {
                try await withBackgroundActivityAssertion("onchain-scan") {
                    try await ffiWallet.scanOnchainHistory()
                }
            } catch {
                Self.logger.error("❌ [OnchainScan] Failed, the next refresh tries again: \(error.localizedDescription, privacy: .public)")
            }
            runningServerCalls -= 1
            if onchainScanGeneration == generation { onchainScanGeneration = nil }
            guard !ffiWallet.isOnchainScanOwed, !walletClosed(since: generation) else { return }
            // One that runs already may have read the onchain side before
            while isLoadingWalletData {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
            guard !walletClosed(since: generation) else { return }
            await refresh()
        }
    }

    /// Refresh process states after wallet data is loaded
    /// - Parameters:
    ///   - connectionError: the handshake's message when it failed; shown as
    ///     the red row of the Connection Info sheet
    ///   - isConnected: the handshake verdict, asked after the VTXO read
    ///     because a late handshake can land during it
    private func refreshProcessStates(connectionError: String?, isConnected: () -> Bool) async {
        guard let processStateService = processStateService else { return }
        
        // Get VTXOs from wallet operations
        let vtxos: [VTXOModel]
        do {
            vtxos = try await getVTXOs()
        } catch {
            Self.logger.warning("⚠️ Could not fetch VTXOs for process state update: \(error)")
            vtxos = []
        }
        
        let blockHeight = balanceService?.estimatedBlockHeight ?? 0
        let isConnected = isConnected()
        
        // Update all process states
        processStateService.refreshAll(
            vtxos: vtxos,
            blockHeight: blockHeight,
            isConnected: isConnected,
            connectionError: isConnected ? nil : connectionError
        )
    }
    
    // MARK: - Extension References
    // See WalletManager+Tags.swift for tag operations
    // See WalletManager+Contacts.swift for contact operations
    // See WalletManager+ContactAddresses.swift for contact address operations
    // See WalletManager+Transactions.swift for transaction operations
    
    // MARK: - Preview Support (Remove when no longer needed)
    /// Set model context for preview environments
    func setPreviewContext(_ context: ModelContext) {
        ServiceContainer.shared.configureServices(with: context)
    }
    
    // See WalletManager+Operations.swift for wallet operations
    // See WalletManager+Fees.swift for fee estimation
    // See WalletManager+Wallet.swift for wallet lifecycle
    // See WalletManager+Lightning.swift for Lightning operations
    // See WalletManager+Exits.swift for exit operations
    // See WalletManager+Refresh.swift for refresh helpers
    // See WalletManager+Export.swift for data export
    // See WalletManager+Data.swift for data retrieval
    // See WalletManager+ProcessState.swift for process state
    // See WalletManager+CustomCommands.swift for custom commands
    // See WalletManager+Notifications.swift for push notifications (iOS)
    // See WalletManager+PaymentDestination.swift for payment context helpers
    
    // MARK: - Device Migration Support
    
    /// Close wallet gracefully for migration (device demotion)
    /// This is a lightweight version of closeWallet() that:
    /// - Stops all background services
    /// - Unregisters from push notifications (iOS)
    /// - Backs up and shuts down wallet FFI
    /// - PRESERVES SwiftData (transactions, tags, contacts)
    /// 
    /// Unlike closeWallet(), this does NOT clear transaction history
    /// because secondary devices need to display synced transaction data
    /// - Parameter reason: why the wallet closes; it decides whether the final
    ///   backup is written (`MigrationCloseReason.writesBackup`) and whether
    ///   the main view re-runs detection afterwards (`leavesWallet`). Only
    ///   the guided hand-over backs up: every other close must not land this
    ///   device's state in the account's backup slot, which the next primary
    ///   restores from as "newest" and a wipe elsewhere may have emptied.
    func closeWalletForMigration(reason: MigrationCloseReason) async throws {
        // All of it: the device already counts as secondary, and a user who
        // switches to the other phone would suspend this one before the backup
        try await withBackgroundActivityAssertion("wallet-migration-close") {
            try await performMigrationClose(reason: reason)
        }
    }

    private func performMigrationClose(reason: MigrationCloseReason) async throws {
        guard let wallet = wallet else {
            throw BarkErrorArke.commandFailed("Wallet not initialized")
        }
        let backingUp = reason.writesBackup
        // From the first step, not only once the shutdown is reached seconds
        // later: it stops other backups, and calls off a hand-over's
        let closingWallet = wallet as? BarkWalletFFI
        closingWallet?.beginClose(backingUp: backingUp)
        defer { closingWallet?.endClose() }

        Self.logger.info("🔄 [WalletManager] Closing wallet for migration (\(reason.rawValue, privacy: .public), backup: \(backingUp))...")
        
        // Step 1: Reset manager state (lightweight - preserves SwiftData)
        Self.logger.info("Step 1: Resetting manager state (preserving SwiftData)...")
        await resetManagerStateForMigration()

        // Step 2: Switch to read-only mode immediately
        Self.logger.info("Step 2: Switching to read-only mode...")
        isReadOnlyMode = true
        processStateService?.updateReadOnlyMode(isReadOnly: true, reason: currentReadOnlyReason())
        Self.logger.info("🔒 [WalletManager] Device switched to read-only mode")
        
        // Step 3: Unregister from push notifications
        #if os(iOS)
        Self.logger.info("Step 3: Unregistering from push notifications...")
        await unregisterFromPushNotifications(upTo: Self.relayUnregisterLimit)
        #endif

        // Step 4: Give services time to settle
        Self.logger.info("Step 4: Waiting for services to settle...")
        try? await Task.sleep(nanoseconds: 500_000_000) // 500ms

        if backingUp { await waitBeforeFinalBackup() }

        // Step 5: Shutdown wallet (FFI cleanup, backup, resource release)
        Self.logger.info("Step 5: Shutting down wallet FFI (backup: \(backingUp))...")
        if let ffiWallet = wallet as? BarkWalletFFI {
            await ffiWallet.shutdownWallet(backingUp: backingUp)
        } else {
            // Mock wallet - just clear the reference
            Self.logger.debug("Mock wallet detected - skipping FFI shutdown")
        }
        
        // Clear service references
        walletOperationsService = nil
        exitProgressionService = nil
        roundProgressionService = nil
        vtxoRefreshService = nil
        lightningClaimService = nil
        onchainTransactionService = nil
        unifiedTransactionService = nil
        transactionLinkingService = nil
        relayRegistrationService = nil
        walletNotificationService = nil
        
        Self.logger.info("✅ Wallet closed successfully for migration (SwiftData preserved)")

        if reason.leavesWallet {
            // Removed by another device: the main view re-runs detection and
            // lands on the link screen (Device_Linking.md §12.1)
            NotificationCenter.default.post(name: .walletClosedAfterUnlink, object: nil)
        }
    }
    
    /// Observe migration notifications
    private func observeMigrationNotifications() {
        // Demotion notification. The poster says whether this is the guided
        // hand-over (final backup written) or a lost primary conflict (no
        // backup: range review 2026-11-16, H2)
        NotificationCenter.default.addObserver(
            forName: .deviceDemotedFromPrimary,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let reason = notification.migrationCloseReason
            Task { @MainActor in
                try? await self?.closeWalletForMigration(reason: reason)
                // The close resets `isInitialized`; a device that started this
                // session as a secondary is shown by the main view's secondary
                // branch, which displays the loading screen until the manager
                // is initialised again. Re-enter read-only mode so the wallet
                // UI comes back (device run 2026-11-15: a hand-over-and-back
                // left the phone on "Hi"). The live-unlink closure does not do
                // this: the main view re-routes to the link screen instead.
                await self?.initialize(forceReadOnly: true)
            }
        }
        
        // Unlinked or wiped by another device while running (registry
        // observer, Device_Linking.md §11.6): close like a demotion, no backup
        NotificationCenter.default.addObserver(
            forName: .deviceUnlinkedWhileRunning,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await self?.closeWalletForMigration(reason: .leavingWallet)
            }
        }

        // Promotion notification
        NotificationCenter.default.addObserver(
            forName: .devicePromotedToPrimary,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // Re-initialize as primary device
                // This will:
                // 1. Open the wallet (via openWalletIfNeeded)
                // 2. Restore wallet from backup if needed (via restoreWalletIfNeeded)
                // 3. Load all wallet data (via refresh)
                // 4. Start all background services (exit, round, vtxo progression)
                // 5. Start wallet notification service
                // 6. Register for push notifications (iOS)
                await self?.initialize(forceReadOnly: false)
            }
        }
    }
    
    /// What the iCloud KVS primary-flag mirror says about this device, for
    /// `shouldBlockWalletAccess` layer 2.
    ///
    /// The layer exists to catch a demotion faster than the CloudKit-backed
    /// registry can report it, but the flag it reads is only ever written by the
    /// device that reads it (`DeviceRegistrationService.writeOwnPrimaryFlag` —
    /// nothing writes another device's flag). A fresh secondary therefore read
    /// back the `false` its own registration had just written and logged
    /// "🛑 Blocked: iCloud KV store indicates demotion": the right outcome for
    /// the wrong reason. Splitting the cases keeps the outcome and fixes the
    /// claim; no case asserts *who* demoted this device, because nothing in the
    /// codebase can currently tell us that.
    nonisolated enum MirrorPrimaryVerdict: Equatable {
        /// No flag written yet (fresh install before registration). The mirror
        /// has no opinion and must not be read as one.
        case noOpinion
        /// The mirror says this device holds primary.
        case primary
        /// The mirror says this device does not hold primary. `selfWritten` is
        /// true when this device's own registration wrote that — an ordinary
        /// secondary, not a demotion.
        case notPrimary(selfWritten: Bool)

        var blocksWalletAccess: Bool {
            switch self {
            case .noOpinion, .primary:
                return false
            case .notPrimary:
                return true
            }
        }
    }

    /// Pure decision behind layer 2, extracted for testability.
    ///
    /// A missing breadcrumb (`selfWroteValue == nil`) resolves to
    /// `selfWritten: false`: installs that predate the breadcrumb have no record
    /// either way, and claiming they wrote the flag themselves would be a guess.
    /// Blocking is unaffected — only the log line differs.
    nonisolated static func mirrorPrimaryVerdict(
        mirrorValue: Bool?,
        selfWroteValue: Bool?
    ) -> MirrorPrimaryVerdict {
        guard let mirrorValue else { return .noOpinion }
        guard !mirrorValue else { return .primary }
        return .notPrimary(selfWritten: selfWroteValue == false)
    }

    /// Why bark stays closed on this launch, if it does (contract rule 28).
    nonisolated enum AccessBlockReason: Equatable, Sendable {
        /// The local demotion flag is set, or the mirror says another device's
        /// state demoted this one
        case demoted
        /// This device's own row (or its own mirror write) says secondary
        case secondary
        /// The registry answered and has no row for this device
        case noRegistration
        /// The device-ID keychain item could not be read (locked keychain,
        /// I/O). Not evidence either way, so not primary.
        case deviceIdUnreadable
        /// The registry could not be asked (no model context on a headless
        /// launch, or a fetch error) and the mirror had no positive answer
        case registryUnavailable

        /// Blocks that describe a settled role, where retrying later cannot
        /// change the answer. The others are "unknown right now".
        var isSettled: Bool {
            switch self {
            case .demoted, .secondary: return true
            case .noRegistration, .deviceIdUnreadable, .registryUnavailable: return false
            }
        }
    }

    nonisolated enum AccessVerdict: Equatable, Sendable {
        case allow
        case block(AccessBlockReason)

        var blocks: Bool {
            if case .block = self { return true }
            return false
        }
    }

    /// Pure decision behind `walletAccessVerdict`, extracted for testability
    /// (Device_Linking.md §11.2). Unknown is read-only: the only path to
    /// `.allow` is positive evidence that this device holds primary. When the
    /// registry cannot be asked at all (headless background launch), the KVS
    /// mirror's own `primary` write stands in for the row; every registration
    /// writes it before its row, so an existing primary always has it.
    nonisolated static func accessVerdict(
        deviceIdReadable: Bool,
        wasDemoted: Bool,
        mirror: MirrorPrimaryVerdict,
        ownRow: OwnRowEvidence
    ) -> AccessVerdict {
        guard deviceIdReadable else { return .block(.deviceIdUnreadable) }
        if wasDemoted { return .block(.demoted) }
        switch mirror {
        case .notPrimary(selfWritten: true): return .block(.secondary)
        case .notPrimary(selfWritten: false): return .block(.demoted)
        case .primary, .noOpinion: break
        }
        switch ownRow {
        case .primary: return .allow
        case .secondary: return .block(.secondary)
        case .absent, .otherWallet: return .block(.noRegistration)
        case .unavailable: return mirror == .primary ? .allow : .block(.registryUnavailable)
        }
    }

    /// After a primary takeover from another device's backup (flow 4.3 branch
    /// B), the restored database may still list VTXOs the lost device spent.
    /// bark's recovery pass re-fetches each id and stores the server's spend
    /// state, spent included (verified at lib-0.8.0, Device_Linking.md §14.1),
    /// so one pass over the locally spendable ids stops the balance from
    /// overstating. Non-fatal: a failure leaves today's behaviour, where the
    /// server rejects the stale inputs at spend time.
    func reconcileAfterTakeover() async {
        guard let wallet, isInitialized, !isReadOnlyMode else {
            Self.logger.info("Takeover reconcile skipped — wallet not open as primary")
            return
        }
        do {
            let ids = try await wallet.spendableVtxos().map(\.id)
            guard !ids.isEmpty else {
                Self.logger.info("Takeover reconcile: no spendable VTXOs to check")
                return
            }
            let report = try await wallet.recoverVtxos(vtxoIds: ids, gapLimit: nil)
            Self.logger.notice("Takeover reconcile over \(ids.count) VTXO(s): \(report.skipped.vtxoIds.count) no longer spendable, \(report.failed.vtxoIds.count) undecided")
            if !report.skipped.vtxoIds.isEmpty || !report.recovered.vtxoIds.isEmpty {
                await refresh()
            }
        } catch {
            Self.logger.warning("Takeover reconcile failed (non-fatal): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The app's model container, for registry reads on launches that never
    /// configure the services (BGTask and wake-push launches). Set by
    /// `AppRuntime.obtain` when the runtime is built; nil on desktop and
    /// before the first build, where the gate then falls back to the KV mirror.
    nonisolated(unsafe) static var headlessModelContainer: ModelContainer?

    /// Multi-layered check whether this device may open bark. Runs BEFORE
    /// wallet initialization on the launch path and before the headless
    /// background open (contract rules 14 and 28).
    func shouldBlockWalletAccess() async -> Bool {
        await walletAccessVerdict().blocks
    }

    func walletAccessVerdict() async -> AccessVerdict {
        guard let deviceId = try? ServiceContainer.shared.deviceRegistrationService.getOrCreateDeviceId() else {
            Self.logger.warning("🔒 [WalletManager] Blocked: device ID keychain item unreadable — not evidence of primary")
            return .block(.deviceIdUnreadable)
        }
        
        // Layer 1: Check local UserDefaults (instant, <1ms)
        let wasDemoted = UserDefaults.standard.bool(forKey: DeviceRegistrationService.demotionBreadcrumbKey(deviceId: deviceId))
        if wasDemoted {
            Self.logger.info("🛑 [WalletManager] Blocked: UserDefaults indicates demotion")
            return .block(.demoted)
        }
        
        // Layer 2: Check iCloud KV store (local cache).
        // Access off the main actor — the first touch of NSUbiquitousKeyValueStore.default
        // can block on I/O, which on the launch path can trip the watchdog (SIGKILL 0xdead10cc).
        let mirrorVerdict = await Task.detached(priority: .utility) { () -> MirrorPrimaryVerdict in
            let kvStore = NSUbiquitousKeyValueStore.default
            let flagKey = "device_\(deviceId)_isPrimary"
            // bool(forKey:) returns false for both "false" and "absent", and those
            // are different answers: absent means the mirror has no opinion
            let mirrorValue: Bool? = kvStore.object(forKey: flagKey) != nil
                ? kvStore.bool(forKey: flagKey)
                : nil
            let selfWroteValue = UserDefaults.standard.object(
                forKey: DeviceRegistrationService.selfWrotePrimaryFlagKey(deviceId: deviceId)
            ) as? Bool

            return Self.mirrorPrimaryVerdict(mirrorValue: mirrorValue, selfWroteValue: selfWroteValue)
        }.value

        if mirrorVerdict.blocksWalletAccess {
            switch mirrorVerdict {
            case .notPrimary(selfWritten: true):
                // The common, boring case: this device registered as a secondary
                // and mirrored its own status. Read-only is correct and nothing
                // was taken away, so don't cry demotion.
                Self.logger.info("🔒 [WalletManager] Read-only: this device is registered as a secondary (iCloud KV mirror)")
            default:
                Self.logger.info("🛑 [WalletManager] Blocked: iCloud KV mirror says this device is not primary, and this device didn't write that")
            }
        }
        
        // Layer 3: this device's own row (no network call, local SwiftData
        // store). "No row" and "could not ask" are different answers. The
        // headless background launch never configures the registry's model
        // context, so the service falls back to a fresh context on the app's
        // container, published by AppRuntime.obtain when the runtime is built. The
        // row counts only for the wallet this install linked (the record's
        // hash, else the account's): a primary row left by a wallet that was
        // wiped and replaced elsewhere is not evidence for the replacement.
        let expectedWalletHash = DeviceLinkStore.record()?.walletHash ?? securityService.getUbiquitousHash()
        let ownRow = await ServiceContainer.shared.deviceRegistrationService.ownRowEvidence(
            fallbackContainer: Self.headlessModelContainer,
            walletHash: expectedWalletHash
        )
        if ownRow == .unavailable {
            Self.logger.info("ℹ️ [WalletManager] Registry unavailable for the access check; relying on the KV mirror")
        }
        if ownRow == .otherWallet {
            Self.logger.notice("🔒 [WalletManager] This device's registration row belongs to another wallet than the one linked here — not evidence of primary")
        }

        let verdict = Self.accessVerdict(deviceIdReadable: true, wasDemoted: false, mirror: mirrorVerdict, ownRow: ownRow)
        switch verdict {
        case .allow:
            break
        case .block where mirrorVerdict.blocksWalletAccess:
            break  // already logged by the mirror layer above
        case .block(.secondary):
            Self.logger.info("🔒 [WalletManager] Read-only: this device's registration says secondary")
        case .block(.noRegistration):
            Self.logger.error("🔒 [WalletManager] Blocked: no registration row for this device — read-only until it registers (contract rule 28)")
        case .block(.registryUnavailable):
            Self.logger.warning("🔒 [WalletManager] Blocked: registry unavailable and the KV mirror has no primary answer — not opening bark on no evidence")
        case .block(let reason):
            Self.logger.info("🛑 [WalletManager] Blocked: \(String(describing: reason), privacy: .public)")
        }
        return verdict
    }
    
    /// A parked database stranded by a process kill (between a restore's park
    /// and copy, or between a slot copy and the open that would have
    /// confirmed it) is this device's own database: put it back before
    /// anything opens or compares, or the slot would be copied over an empty
    /// directory, a headless open would create a fresh wallet beside it, or
    /// the next restore would clear it as stale (adversarial pass 2026-11-17
    /// on the D2 fix, F1 and F2). Runs before every primary open.
    func putBackStrandedDatabaseIfAny(walletDirectory: URL) {
        let backupService = WalletBackupService(walletDirectory: walletDirectory)
        guard backupService.hasStrandedParkedDatabase else { return }
        Self.logger.warning("⚠️ [WalletManager] Stranded parked database found — putting this device's own database back before the open")
        do {
            try backupService.rollBackUserBackupRestore()
        } catch {
            Self.logger.error("❌ [WalletManager] Could not put the stranded database back: \(error.localizedDescription)")
        }
    }

    /// Restores wallet from iCloud backup if needed
    /// Called when device becomes primary and needs to sync with latest wallet state
    /// Order of decision when both a local database and a slot exist: tenure
    /// first (contract rule 29: a local database written during this device's
    /// current primary tenure is never replaced), then the date rule with its
    /// identical-bytes guard for a database frozen from an earlier tenure.
    /// - Returns: whether a local database was parked and the slot copy put
    ///   in its place; `initializePrimaryMode` then keeps whichever opens.
    private func restoreWalletIfNeeded() async -> Bool {
        guard let ffiWallet = wallet as? BarkWalletFFI else {
            Self.logger.warning("⚠️ [WalletManager] Cannot restore - wallet is not BarkWalletFFI")
            return false
        }

        // An open wallet is authoritative - restoring a backup over it would
        // shut it down and pair the keychain mnemonic with a foreign database
        // (e.g. right after wallet creation, when a stale backup may still
        // exist in iCloud from a previously deleted wallet)
        guard ffiWallet.wallet == nil else {
            Self.logger.info("ℹ️ [WalletManager] Wallet is open - skipping backup restore check")
            return false
        }

        putBackStrandedDatabaseIfAny(walletDirectory: ffiWallet.walletDir)
        // The one put back may itself be an empty leftover
        WalletBackupService(walletDirectory: ffiWallet.walletDir).setAsideDatabaseWithoutWallet()

        let walletFileExists = WalletBackupService.hasLocalWalletFile()
        let hasBackup = ffiWallet.hasBackupAvailable()
        
        if !walletFileExists {
            // No local file - restore from backup if available
            if hasBackup {
                Self.logger.info("📥 [WalletManager] No local wallet file - restoring from backup")
                
                do {
                    let restored = try await ffiWallet.restoreWalletFromBackup()
                    if restored {
                        Self.logger.info("✅ [WalletManager] Wallet state restored from backup")
                    } else {
                        Self.logger.warning("⚠️ [WalletManager] Failed to restore wallet from backup")
                    }
                } catch {
                    Self.logger.error("❌ [WalletManager] Error restoring wallet: \(error.localizedDescription)")
                }
            } else {
                Self.logger.info("ℹ️ [WalletManager] No backup available - wallet will start fresh")
            }
            return false  // nothing local to park
        } else if hasBackup {
            let localDate = WalletBackupService.getLocalWalletFileModificationDate()
            let backupInfo = await ffiWallet.getBackupInfo()

            // Both local file and backup exist. Tenure first: the slot's date
            // is the writer's clock at backup time, so a lost primary that is
            // still alive after a takeover, or a clock that was ahead when a
            // backup was stamped, makes an older copy read "newer"; bark
            // opens it and the D2 discard then drops this device's newer
            // database. A local database written after this device became
            // primary was written by this device as the current primary and
            // is never replaced; one frozen from an earlier tenure (this
            // device being promoted again) goes on to the date rule
            // (contract rule 29, Backup_Restore.md §2.14).
            let tenureStart = await ServiceContainer.shared.deviceRegistrationService.currentPrimaryTenureStart()
            switch ffiWallet.slotRestoreDecision(primaryTenureStart: tenureStart) {
            case .localIsAuthoritative(let localModified, let tenure):
                Self.logger.notice("⏭️ [WalletManager] Local database written during this device's primary tenure (local \(localModified.description, privacy: .public), primary since \(tenure.description, privacy: .public); slot date \(backupInfo?.lastBackupDate?.description ?? "unknown", privacy: .public)) — keeping the local file")
                return false
            case .localPredatesTenure(let localModified, let tenure):
                Self.logger.info("ℹ️ [WalletManager] Local database predates this device's primary tenure (local \(localModified.description, privacy: .public), primary since \(tenure.description, privacy: .public)) — the date rule decides")
            case .undetermined(let reason):
                Self.logger.warning("⚠️ [WalletManager] Could not judge the local database against this device's primary tenure (\(reason, privacy: .public)) — falling back to the date rule")
            }

            if let localDate = localDate,
               let backupDate = backupInfo?.lastBackupDate {
                
                if backupDate > localDate, await ffiWallet.backupMatchesLocal() {
                    // The slot's date is the backup time (stamped on write), so
                    // this device's own last backup always reads newer than
                    // the file it was copied from. Identical bytes: nothing to
                    // restore (Device_Linking.md §14.3).
                    Self.logger.info("✅ [WalletManager] Backup is newer by date but identical to the local file - no restore")
                } else if backupDate > localDate {
                    Self.logger.warning("⚠️ [WalletManager] Backup is newer than local file")
                    Self.logger.warning("   Local:  \(localDate)")
                    Self.logger.warning("   Backup: \(backupDate)")
                    Self.logger.warning("   Restoring from backup; the local file is parked until the restored copy opens")
                    
                    do {
                        let restored = try await ffiWallet.restoreWalletFromBackup()
                        if restored {
                            Self.logger.info("✅ [WalletManager] Restored newer backup over the local file (parked)")
                            return true
                        } else {
                            Self.logger.error("❌ [WalletManager] Failed to restore newer backup")
                        }
                    } catch {
                        Self.logger.error("❌ [WalletManager] Error restoring backup: \(error.localizedDescription)")
                    }
                } else {
                    Self.logger.info("✅ [WalletManager] Local wallet file is up to date")
                    Self.logger.debug("   Local:  \(localDate)")
                    Self.logger.debug("   Backup: \(backupDate)")
                }
            } else {
                Self.logger.warning("⚠️ [WalletManager] Could not determine file timestamps - using local file")
            }
        } else {
            Self.logger.info("ℹ️ [WalletManager] Local wallet file exists, no backup available")
        }
        return false
    }
}

/// Why `WalletManager.closeWalletForMigration` closes the wallet. The case
/// decides the two things a close does besides shutting bark down: whether
/// the final backup goes to the account's slot, and whether this install
/// leaves the wallet UI afterwards.
nonisolated enum MigrationCloseReason: String, Sendable {
    /// The guided demote (`MakeSecondaryView`): the final backup is the
    /// hand-over copy the next primary restores from.
    case handover
    /// This device lost a primary conflict (`reconcilePrimaryConflicts`) and
    /// stays a linked secondary. No backup: the slot's date is the backup
    /// time, so the loser's copy would read "newest" and the winner's next
    /// relaunch would restore it over its own (range review 2026-11-16, H2).
    case primaryConflict
    /// This install is leaving the wallet: unlinked or wiped by another
    /// device, iCloud account mismatch mid-session, or the launch-check
    /// remove. No backup, and the main view re-runs detection afterwards.
    case leavingWallet

    var writesBackup: Bool { self == .handover }
    var leavesWallet: Bool { self == .leavingWallet }
}

enum BarkErrorArke: Swift.Error, LocalizedError {
    case binaryNotFound
    case commandFailed(String)
    case walletAlreadyOnAccount
    /// This install's link record still names a wallet (launch-check cases)
    case walletStillOnDevice
    /// The account names a custom Ark server whose details have not synced to
    /// this device yet; creating or importing with another server would
    /// replace it account-wide (Ark_Server_Selection.md §4.2).
    case customServerConfigPending(host: String)
    /// A restored backup database belongs to a different Ark server than the
    /// one selected; bark pins the server key in the database.
    case backupBelongsToAnotherServer
    /// A restored backup database was created from a different recovery
    /// phrase than the one typed; bark compares the seed fingerprint on open.
    case backupBelongsToAnotherPhrase
    /// The wallet database already on this device belongs to another network
    /// than the one selected, and this install still links it, so it is not
    /// wiped (launch-check restore exit, range review I3)
    case existingWalletOnAnotherNetwork(networkName: String)
    /// The phrase typed is not the one of the wallet this install still
    /// links; nothing was opened or written (launch-check restore exit)
    case phraseNotThisWallets
    /// Between the launch check and the restore tap the account gained a
    /// wallet signal again (hash or seed); the restore must not write over it
    case accountChangedSinceLaunchCheck

    var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "bark binary not found in app bundle"
        case .commandFailed(let message):
            return message
        case .walletAlreadyOnAccount:
            return String(localized: "error_wallet_already_on_account", defaultValue: "This iCloud account already has a wallet. Rejoin it or import its recovery phrase — creating a second wallet would overwrite the existing one.")
        case .walletStillOnDevice:
            return String(localized: "error_wallet_still_on_device", defaultValue: "This device still holds a wallet. Restore it with its recovery phrase, or remove it from this device first.")
        case .accountChangedSinceLaunchCheck:
            return String(localized: "error_account_changed_since_check", defaultValue: "Your iCloud account's wallet changed since this screen was shown. Arké is checking again.")
        case .phraseNotThisWallets:
            return String(localized: "error_phrase_not_this_wallets", defaultValue: "This is not the recovery phrase of the wallet on this device. Nothing was changed; check the words and try again.")
        case .existingWalletOnAnotherNetwork(let networkName):
            return String(format: String(localized: "error_existing_wallet_other_network", defaultValue: "The wallet on this device is not a %@ wallet. Nothing was changed; check the network setting and try again."), networkName)
        case .customServerConfigPending(let host):
            return String(format: String(localized: "error_custom_server_pending", defaultValue: "Your iCloud account uses the server %@, but its details have not synced to this device yet. Wait a moment and try again, or enter that server under Custom server."), host)
        case .backupBelongsToAnotherServer:
            return String(localized: "error_backup_other_server", defaultValue: "This backup belongs to a different Ark server than the one selected. Choose the server the wallet was created with and try again.")
        case .backupBelongsToAnotherPhrase:
            return String(localized: "error_backup_other_phrase", defaultValue: "This backup file belongs to a different recovery phrase. Check the file, or go back and check the phrase.")
        }
    }
}

