//
//  AppRuntime.swift
//  Arké
//
//  The app's long-lived core — the CloudKit model container and the
//  WalletManager — built on first demand instead of in the App initializer.
//  Features/Launch_Init_Deferral.md.
//

import Foundation
import SwiftData
import OSLog
#if canImport(UIKit) && os(iOS)
import UIKit
#endif

/// Owns the model container and the wallet manager for the life of the
/// process. Nothing builds them except `obtain(reason:)`, which the
/// foreground root view and the two headless wake paths all call, so a
/// launch nobody asked for (prewarm, a CloudKit silent push) builds nothing,
/// and a launch that does build does so inside the window iOS granted for
/// it. Before this existed the App initializer built all of it before
/// `UIApplicationMain`, and six of the eleven 0xdead10cc kills on record
/// were that initializer suspended mid-build (Background_Execution.md §4).
@MainActor
final class AppRuntime {

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "AppRuntime")

    /// Who asked for the runtime. Recorded in the fingerprint log line so a
    /// later crash report can be correlated with the launch kind.
    enum Reason: String {
        /// The window scene's root view appeared (a foreground launch)
        case scene
        /// A `BGAppRefreshTask` wake
        case backgroundTask
        /// The relay's `mailbox_auth_refresh` silent push
        case wakePush
    }

    /// CloudKit-enabled container. The schema is `SwiftDataHelper.appSchemaModels`,
    /// the canonical list shared with ArkeDesktop and the wipe-coverage test.
    let modelContainer: ModelContainer

    /// Single instance per process; views receive it through the environment.
    let walletManager: WalletManager

    /// The runtime, once built. Readers that can live without one (the
    /// scene-phase handlers) read this; readers that need one call `obtain`.
    private(set) static var current: AppRuntime?

    init(modelContainer: ModelContainer, walletManager: WalletManager) {
        self.modelContainer = modelContainer
        self.walletManager = walletManager
    }

    /// Returns the runtime, building it on the first call. Synchronous on
    /// the main actor with no suspension point, so two callers cannot
    /// interleave: whichever trigger comes first builds, the second sees
    /// `current` set. The same instance serves a BGTask launch that later
    /// becomes a foreground session and the reverse.
    static func obtain(reason: Reason) -> AppRuntime {
        if let current {
            return current
        }

        let buildStart = Date()
        let runtime = builder(reason)
        current = runtime

        // The headless access gate (contract rule 28) reads this device's
        // registry row through the app's container on launches that never
        // configure the services. Set before any caller can reach the gate.
        WalletManager.headlessModelContainer = runtime.modelContainer

        let buildSeconds = String(format: "%.2f", Date().timeIntervalSince(buildStart))
        logger.notice("🏗️ App runtime built (reason: \(reason.rawValue, privacy: .public), prewarmed: \(LaunchTiming.isPrewarmed, privacy: .public), appState: \(Self.applicationStateDescription, privacy: .public), build \(buildSeconds, privacy: .public)s, \(LaunchTiming.secondsSinceAnchor, privacy: .public)s after launch anchor)")

        return runtime
    }

    // MARK: - Production build

    /// What `obtain` calls on a miss. A stored closure only so
    /// `AppRuntimeOwnershipTests` can count builds without constructing the
    /// real container; production never reassigns it.
    static var builder: (Reason) -> AppRuntime = { _ in
        AppRuntime(
            modelContainer: makeAppModelContainer(),
            walletManager: WalletManager()
        )
    }

    /// The app's CloudKit container, exactly as the App initializers built it.
    static func makeAppModelContainer() -> ModelContainer {
        SwiftDataHelper.createAppModelContainer(
            cloudKitEnabled: true,
            cloudKitContainerIdentifier: "iCloud.gbks.sigma"
        )
    }

    /// Test seam: runs `body` with no runtime, no published headless
    /// container and the given builder, then restores all three — the test
    /// host is the real app, whose own runtime and gate state must survive
    /// the suite. Used by `AppRuntimeOwnershipTests` only.
    static func withIsolatedStateForTesting<T>(
        builder testBuilder: @escaping (Reason) -> AppRuntime,
        _ body: () throws -> T
    ) rethrows -> T {
        let savedBuilder = builder
        let savedCurrent = current
        let savedHeadless = WalletManager.headlessModelContainer
        defer {
            builder = savedBuilder
            current = savedCurrent
            WalletManager.headlessModelContainer = savedHeadless
        }
        builder = testBuilder
        current = nil
        WalletManager.headlessModelContainer = nil
        return try body()
    }

    // MARK: - Fingerprint

    private static var applicationStateDescription: String {
        #if canImport(UIKit) && os(iOS)
        switch UIApplication.shared.applicationState {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
        #else
        return "n/a"
        #endif
    }
}
