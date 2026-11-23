//
//  Arke__mobileApp.swift
//  Arké mobile
//
//  Created by Christoph on 11/27/25.
//

import SwiftUI
import SwiftData
import OSLog

@main
struct Arke_mobile: App {
    /// Logger for app lifecycle events
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "App")

    /// AppDelegate for handling APNs and notifications
    @UIApplicationDelegateAdaptor(AppDelegate_iOS.self) var appDelegate
    
    /// Scene phase for detecting app lifecycle events
    @Environment(\.scenePhase) private var scenePhase
    
    /// Wallet manager - created during init to ensure single instance
    @State private var walletManager: WalletManager
    
    /// Shared service container for tag and contact management
    let serviceContainer = ServiceContainer.shared
    
    /// Early detection result - whether a wallet exists (based on keychain check)
    /// This is set during init() and can be used by views to avoid redundant checks
    /// Note: Using a let constant since we can't mutate @State in init()
    let initialWalletDetected: Bool
    
    /// CloudKit-enabled model container for syncing data across devices.
    /// The schema comes from SwiftDataHelper.appSchemaModels — the canonical
    /// list shared with ArkeDesktop and the wipe-coverage test.
    let modelContainer: ModelContainer = {
        SwiftDataHelper.createAppModelContainer(
            cloudKitEnabled: true,  // 🌥️ CloudKit sync enabled for alpha
            cloudKitContainerIdentifier: "iCloud.gbks.sigma"  // Explicit container ID
        )
    }()
    
    // MARK: - Early Wallet Detection
    
    /// Performs lightweight wallet check before app initialization
    /// This determines whether to activate services and sync
    init() {
        // Anchor the launch-timing clock before any other work (Background_Execution.md
        // Phase 1 field data: cold launch → wallet ready).
        LaunchTiming.anchor()

        // Early check is a fast-path hint only: a positive result is trustworthy, a
        // negative one is not (keychain may be unavailable at cold launch/prewarming).
        // MainView's deeper detection re-checks with retries whenever this is false.
        let earlyStatus = SecurityService.mnemonicKeychainStatus()
        if case .unavailable(let osStatus) = earlyStatus {
            Self.logger.warning("Early wallet check indeterminate (OSStatus \(osStatus)) - deferring to deeper detection")
        }
        let hasWallet = earlyStatus == .found

        // Store the detection result (must be done before calling serviceContainer.setActive)
        self.initialWalletDetected = hasWallet
        
        // Create WalletManager once during init
        Self.logger.debug("Creating WalletManager (init)")
        let manager = WalletManager()
        self._walletManager = State(initialValue: manager)

        // Wire the manager to the BGTask coordinator before any background
        // wake can fire (a BGTask launch runs this init but never the UI flow)
        BackgroundTaskCoordinator.walletManager = manager
        // Same reason: the access gate's registry read needs a container on a
        // launch that never calls configureServices (contract rule 28)
        WalletManager.headlessModelContainer = modelContainer

        if hasWallet {
            Self.logger.info("Wallet detected - services will be activated")
            serviceContainer.setActive(true)
        } else {
            Self.logger.info("No wallet detected - services will remain passive")
            serviceContainer.setActive(false)
        }

        // Set up push notification observers early (before onAppear)
        // This ensures they're ready even if the app is launched by tapping a notification
        if hasWallet {
            Self.logger.debug("Setting up push notification observers...")
            self.setupPushNotificationObserversEarly()
        }
    }
    
    /// Sets up observers during init
    /// Note: The actual refresh will be handled by WalletManager once it's created
    private func setupPushNotificationObserversEarly() {
        // The mailbox notification observer will be set up by WalletManager
        // when it's initialized. This ensures proper lifecycle management.
        Self.logger.debug("Mailbox observer will be set up by WalletManager")
    }

    var body: some Scene {
        WindowGroup {
            MainView_iOS()
                .environment(walletManager)
                .environment(NotificationTapRouter.shared)
                .environment(\.initialWalletDetected, initialWalletDetected)
                .withServiceContainer(serviceContainer)
                // A tap parked for a wallet that is then deleted must not be
                // applied to whatever wallet comes next
                .onChange(of: walletManager.isInitialized) { _, isInitialized in
                    if !isInitialized { NotificationTapRouter.shared.clear() }
                }
                .onAppear {
                    // Always install observers - they only react once registration actually
                    // happens, and late wallet detection (MainView) relies on them being ready
                    setupPushNotificationObservers()

                    // Start CloudKit sync if wallet exists
                    // This happens when app launches with an existing wallet.
                    // If the early check missed (keychain unavailable), MainView starts
                    // sync itself when deeper detection finds the wallet.
                    if initialWalletDetected {
                        Self.logger.info("Starting CloudKit sync (wallet exists)...")
                        serviceContainer.startCloudKitSync(modelContainer: modelContainer)
                    } else {
                        Self.logger.info("Skipping CloudKit sync (no wallet yet)")
                    }
                }
                .task {
                    // Only register for CloudKit notifications if a wallet exists
                    if initialWalletDetected {
                        Self.logger.info("Registering for remote notifications...")
                        await registerForCloudKitNotifications()

                        // Register for push notifications with relay
                        await registerForPushNotifications()
                    } else {
                        Self.logger.info("Skipping remote notification registration (no wallet yet)")
                    }
                }
                .onDisappear {
                    serviceContainer.cleanup()
                }
        }
        .modelContainer(modelContainer)
        .onChange(of: scenePhase) { oldPhase, newPhase in
            if newPhase == .background {
                // Safety-net BGTask submit: guarantees a pending refresh
                // request exists even if no foreground path scheduled one
                // (Docs/Archive/Implementations/RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md, design item 4).
                // Uses the shared renewal date when a registration is active
                // (a fixed date, so repeated backgrounding re-submits the same
                // request instead of pushing it later each time).
                BackgroundTaskCoordinator.shared.scheduleRefresh(
                    earliestBeginDate: walletManager.relayAuthRenewalDate
                )

                Task {
                    await (walletManager.wallet as? BarkWalletFFI)?.backupWallet()
                }

                // Re-arm exit check-in reminders while exits are in flight —
                // interim fix for the reminder gap in Background_Execution.md
                Task {
                    await walletManager.exitProgressionService?.rescheduleCheckInRemindersIfNeeded()
                }
            } else if newPhase == .active {
                // Trim the background-event journal to its caps — foreground
                // only, so the background wake path stays pure-append
                // (Background_Activity_Journal.md)
                Task { await BackgroundEventJournal.shared.compactIfNeeded() }

                if oldPhase == .background {
                    // User brought app to foreground - check if we have active exits
                    Task {
                        if let service = walletManager.exitProgressionService,
                           await service.hasActiveExits() {
                            await service.userCheckedIn()
                        }
                    }

                    // Proactive relay-auth renewal: a no-op until the mailbox
                    // authorization is past the midpoint of its 30-day life,
                    // then mints and sends a fresh token immediately
                    // (Migrations/Bark-0.24.0-to-0.25.0, Phase 2c)
                    Task {
                        await walletManager.registerForPushNotifications(trigger: .foreground)
                    }

                    // Re-check for free refreshes and recompute the "Time to
                    // Refresh" reminder from a fresh block height, so the
                    // time-interval trigger can't drift against the chain
                    // for longer than one background stretch
                    Task {
                        await walletManager.vtxoRefreshService?.checkAndRescheduleAfterForeground()
                    }
                }
            }
        }
    }
    

    // MARK: - CloudKit Notification Registration
    
    /// Register for remote notifications to receive CloudKit push updates
    /// This allows the app to be notified immediately when changes occur on other devices
    private func registerForCloudKitNotifications() async {
        await MainActor.run {
            UIApplication.shared.registerForRemoteNotifications()
            Self.logger.info("Registered for remote notifications (iOS)")
        }
    }
    
    // MARK: - Push Notification Setup
    
    /// Registers device for push notifications with the relay
    private func registerForPushNotifications() async {
        await walletManager.registerForPushNotifications()
    }
    
    /// Sets up observer for APNs token changes
    /// Note: Mailbox update observer is already set up in init()
    private func setupPushNotificationObservers() {
        // Capture wallet manager reference for observers
        let manager = walletManager
        
        // Observer for when APNs token is received or changed
        Self.logger.debug("Setting up APNs token observer...")
        NotificationCenter.default.addObserver(
            forName: .apnsTokenReceived,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                Self.logger.info("APNs token received, registering with relay...")
                await manager.registerForPushNotifications(trigger: .tokenChange)
            }
        }
    }
}

// MARK: - Environment Key for Initial Wallet Detection

/// Environment key for passing the initial wallet detection result to child views
private struct InitialWalletDetectedKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    var initialWalletDetected: Bool {
        get { self[InitialWalletDetectedKey.self] }
        set { self[InitialWalletDetectedKey.self] = newValue }
    }
}
