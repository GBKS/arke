//
//  AppRootView_iOS.swift
//  Arké mobile
//
//  The window's root: builds the app runtime on first appearance and then
//  hosts MainView_iOS with everything the App body used to attach.
//  Features/Launch_Init_Deferral.md §2.2.
//

import SwiftUI
import SwiftData
import OSLog

struct AppRootView_iOS: View {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "App")

    /// Early keychain hint from the App initializer (see `Arke_mobile.init`)
    let initialWalletDetected: Bool

    let serviceContainer: ServiceContainer

    @Environment(\.scenePhase) private var scenePhase

    /// Nil until the first appearance in a window. Never reset: the runtime
    /// lives as long as the process.
    @State private var runtime: AppRuntime?

    var body: some View {
        if let runtime {
            MainView_iOS()
                .environment(runtime.walletManager)
                .environment(NotificationTapRouter.shared)
                .environment(\.initialWalletDetected, initialWalletDetected)
                .withServiceContainer(serviceContainer)
                .modelContainer(runtime.modelContainer)
                // A tap parked for a wallet that is then deleted must not be
                // applied to whatever wallet comes next
                .onChange(of: runtime.walletManager.isInitialized) { _, isInitialized in
                    if !isInitialized { NotificationTapRouter.shared.clear() }
                }
                .onAppear {
                    // Always install observers - they only react once registration actually
                    // happens, and late wallet detection (MainView) relies on them being ready
                    setupPushNotificationObservers(manager: runtime.walletManager)

                    // Start CloudKit sync if wallet exists
                    // This happens when app launches with an existing wallet.
                    // If the early check missed (keychain unavailable), MainView starts
                    // sync itself when deeper detection finds the wallet.
                    if initialWalletDetected {
                        Self.logger.info("Starting CloudKit sync (wallet exists)...")
                        serviceContainer.startCloudKitSync(modelContainer: runtime.modelContainer)
                    } else {
                        Self.logger.info("Skipping CloudKit sync (no wallet yet)")
                    }
                }
                .task {
                    // Only register for CloudKit notifications if a wallet exists
                    if initialWalletDetected {
                        Self.logger.info("Registering for remote notifications...")
                        UIApplication.shared.registerForRemoteNotifications()
                        Self.logger.info("Registered for remote notifications (iOS)")

                        // Register for push notifications with relay
                        await runtime.walletManager.registerForPushNotifications()
                    } else {
                        Self.logger.info("Skipping remote notification registration (no wallet yet)")
                    }
                }
                .onDisappear {
                    serviceContainer.cleanup()
                }
        } else {
            // The pre-runtime placeholder. On a foreground launch the build
            // runs inside this view's first layout pass, so the launch screen
            // covers it and this view is never seen. On a process that was
            // launched in the background and later opened, the build runs on
            // the scene-phase trigger after the first frame, so this is
            // visible for the build: a plain background, not LoadingView_iOS,
            // whose wallpaper-and-"Hi" reveal would flash once here and once
            // again in MainView_iOS's own loading state.
            Color.clear
                .ignoresSafeArea()
                .onAppear { buildRuntimeIfForeground(trigger: "onAppear") }
                .onChange(of: scenePhase) { _, newPhase in
                    // Second trigger, in case the root appeared while the app
                    // was still in the background state (a launch that
                    // connects a scene without showing it)
                    if newPhase == .active {
                        buildRuntimeIfForeground(trigger: "scenePhase.active")
                    }
                }
        }
    }

    // MARK: - Runtime

    /// Builds the runtime unless the process is in the background state. A
    /// background launch (BGTask, silent push) must not build here: the
    /// headless wake paths build under their own window and assertion, and
    /// a launch that is neither (prewarm, a CloudKit push) builds nothing.
    private func buildRuntimeIfForeground(trigger: String) {
        guard runtime == nil else { return }
        let state = UIApplication.shared.applicationState
        guard state != .background else {
            Self.logger.notice("App root \(trigger, privacy: .public) while in the background state - not building the runtime")
            return
        }
        runtime = AppRuntime.obtain(reason: .scene)
    }

    // MARK: - Push Notification Setup

    /// Observer for when the APNs token is received or changed
    private func setupPushNotificationObservers(manager: WalletManager) {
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
