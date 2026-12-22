//
//  Arke__mobileApp.swift
//  Arké mobile
//
//  Created by Christoph on 11/27/25.
//

import SwiftUI
import OSLog

@main
struct Arke_mobile: App {
    /// Logger for app lifecycle events
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "App")

    /// AppDelegate for handling APNs and notifications
    @UIApplicationDelegateAdaptor(AppDelegate_iOS.self) var appDelegate

    /// Scene phase for detecting app lifecycle events
    @Environment(\.scenePhase) private var scenePhase

    /// Set when the scene reaches `.background`, consumed when it becomes
    /// `.active` again. SwiftUI reports the return as background → inactive
    /// → active, so `oldPhase == .background` never holds on the `.active`
    /// step; the foreground tasks below were unreachable through this hook
    /// until the 2026-12-11 simulator check (bark 0.9.1 bump).
    @State private var resumedFromBackground = false

    /// Shared service container for tag and contact management
    let serviceContainer = ServiceContainer.shared

    /// Early detection result - whether a wallet exists (based on keychain check)
    /// This is set during init() and can be used by views to avoid redundant checks
    /// Note: Using a let constant since we can't mutate @State in init()
    let initialWalletDetected: Bool

    // MARK: - Early Wallet Detection

    /// Lightweight wallet check only. The model container, the WalletManager
    /// and the bark FFI object are built by `AppRuntime.obtain` when the root
    /// view appears or a headless wake needs them — never here. This
    /// initializer runs before `UIApplicationMain` on every launch, including
    /// prewarms and silent-push launches that are suspended again within a
    /// second, and building the store here is what got those launches killed
    /// (0xdead10cc; Features/Launch_Init_Deferral.md).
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

        if hasWallet {
            Self.logger.info("Wallet detected - services will be activated")
            serviceContainer.setActive(true)
        } else {
            Self.logger.info("No wallet detected - services will remain passive")
            serviceContainer.setActive(false)
        }
    }

    var body: some Scene {
        WindowGroup {
            AppRootView_iOS(
                initialWalletDetected: initialWalletDetected,
                serviceContainer: serviceContainer
            )
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            // The runtime may not exist yet (a launch that never showed the
            // window); every branch below then does what it does with
            // nothing to offer
            let walletManager = AppRuntime.current?.walletManager

            if newPhase == .background {
                resumedFromBackground = true

                // Safety-net BGTask submit: guarantees a pending refresh
                // request exists even if no foreground path scheduled one
                // (Docs/Archive/Implementations/RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md, design item 4).
                // Uses the shared renewal date when a registration is active
                // (a fixed date, so repeated backgrounding re-submits the same
                // request instead of pushing it later each time).
                BackgroundTaskCoordinator.shared.scheduleRefresh(
                    earliestBeginDate: walletManager?.relayAuthRenewalDate
                )

                Task {
                    await (walletManager?.wallet as? BarkWalletFFI)?.backupWallet()
                }

                // Re-arm exit check-in reminders while exits are in flight —
                // interim fix for the reminder gap in Background_Execution.md
                Task {
                    await walletManager?.exitProgressionService?.rescheduleCheckInRemindersIfNeeded()
                }
            } else if newPhase == .active {
                // Trim the background-event journal to its caps — foreground
                // only, so the background wake path stays pure-append
                // (Background_Activity_Journal.md)
                Task { await BackgroundEventJournal.shared.compactIfNeeded() }

                // A plain active ↔ inactive flicker (Control Center, a system
                // alert) never set the flag and runs none of this
                if resumedFromBackground, let walletManager {
                    resumedFromBackground = false
                    Self.logger.info("📲 Scene returned to the foreground from the background")

                    // Restart bark's daemon on a fresh server connection: its
                    // mailbox and round streams may have died while suspended,
                    // and its own keepalive takes over a minute to notice
                    // (bark 0.9.1 `wake_daemon`; Migrations/Bark-0.28.0-to-0.29.0)
                    Task {
                        // Reopens or refreshes too if the wallet was offline
                        await walletManager.reconnectIfNeeded(trigger: "foreground")
                    }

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

                    // Reconcile against bark's refresh schedule and recompute
                    // the "Time to Refresh" reminder from a fresh block
                    // height, so the time-interval trigger can't drift
                    // against the chain for longer than one background stretch
                    Task {
                        await walletManager.vtxoRefreshService?.reconcileAfterForeground()
                    }
                }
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
