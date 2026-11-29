//
//  AppRuntimeOwnershipTests.swift
//  ArkéTests
//
//  One runtime per process, whichever trigger asks first
//  (Features/Launch_Init_Deferral.md §2.4). The foreground root view and the
//  two headless wake paths all call `AppRuntime.obtain`; a second build would
//  mean two WalletManagers and two bark handles on one database.
//  Created by Assistant on 11/25/26.
//

import Testing
import Foundation
import SwiftData

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("App Runtime Ownership", .serialized)
@MainActor
struct AppRuntimeOwnershipTests {

    /// A counting stand-in for the production builder: no CloudKit
    /// container, no bark, so the suite exercises the gate and nothing else.
    /// Installed only inside `withIsolatedStateForTesting`, which restores
    /// the host app's own runtime and builder afterwards.
    @MainActor
    private final class CountingBuilder {
        private(set) var builds = 0
        private(set) var reasons: [AppRuntime.Reason] = []

        func build(_ reason: AppRuntime.Reason) -> AppRuntime {
            builds += 1
            reasons.append(reason)
            return AppRuntime(
                modelContainer: SwiftDataHelper.createAppModelContainer(inMemory: true),
                walletManager: WalletManager(useMock: true)
            )
        }
    }

    @Test("The scene builds once; a later BGTask wake reuses the same instance")
    func sceneFirstThenBackgroundTask() {
        let builder = CountingBuilder()
        AppRuntime.withIsolatedStateForTesting(builder: builder.build) {
            let first = AppRuntime.obtain(reason: .scene)
            let second = AppRuntime.obtain(reason: .backgroundTask)

            #expect(first === second)
            #expect(builder.builds == 1)
            #expect(builder.reasons == [.scene])
        }
    }

    @Test("A BGTask wake builds first; the scene that follows gets the wake's instance")
    func backgroundTaskFirstThenScene() {
        // A BGTask launch that the user then opens into the foreground must
        // hand the root view the manager whose handle the wake already opened
        let builder = CountingBuilder()
        AppRuntime.withIsolatedStateForTesting(builder: builder.build) {
            let fromWake = AppRuntime.obtain(reason: .wakePush)
            let fromScene = AppRuntime.obtain(reason: .scene)

            #expect(fromWake === fromScene)
            #expect(builder.builds == 1)
            #expect(fromScene.walletManager === fromWake.walletManager)
        }
    }

    @Test("Nothing exists before the first obtain, and the headless container is published by it")
    func nothingBeforeFirstObtain() {
        let builder = CountingBuilder()
        AppRuntime.withIsolatedStateForTesting(builder: builder.build) {
            #expect(AppRuntime.current == nil)
            #expect(WalletManager.headlessModelContainer == nil)

            let runtime = AppRuntime.obtain(reason: .scene)

            #expect(AppRuntime.current === runtime)
            #expect(WalletManager.headlessModelContainer === runtime.modelContainer)
        }
    }

    @Test("The isolation seam hands the host its own runtime state back")
    func isolationRestoresHostState() {
        // The test host is the real app: whatever it had built before this
        // suite ran must be there afterwards, or a later suite that drives
        // the access gate silently takes the KV-mirror fallback
        let hostCurrent = AppRuntime.current
        let hostHeadless = WalletManager.headlessModelContainer
        let builder = CountingBuilder()

        AppRuntime.withIsolatedStateForTesting(builder: builder.build) {
            _ = AppRuntime.obtain(reason: .scene)
        }

        #expect(AppRuntime.current === hostCurrent)
        #expect(WalletManager.headlessModelContainer === hostHeadless)
    }
}
