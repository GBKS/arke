//
//  ServerWaitTests.swift
//  Arké
//
//  A refresh stops waiting for a server that never answers, and the call it
//  leaves behind is still accounted for
//  (Docs/Features/Offline_Experience.md §2.3).
//

import Testing
import Foundation
#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@MainActor
struct ServerWaitTests {
    /// A call that ends only when told to, like a server that never answers
    private final class HeldCall {
        private var continuation: CheckedContinuation<Int, Never>?
        func run() async -> Int { await withCheckedContinuation { continuation = $0 } }
        func answer(_ value: Int) { continuation?.resume(returning: value); continuation = nil }
    }

    private func settle(until done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test("An answer in time is returned and leaves nothing behind")
    func inTime() async {
        let manager = WalletManager(useMock: true)
        var late: [Int] = []
        let result = await manager.waitForServer(upTo: .seconds(5)) {
            // Deletion must not start under a call that is still waited for
            #expect(manager.isWalletBusy)
            return 7
        } onLate: { late.append($0) }
        #expect(result == 7)
        #expect(late.isEmpty)
        #expect(manager.runningServerCalls == 0)
    }

    @Test("A hanging call ends the wait, blocks deletion, and reports late")
    func hanging() async {
        let manager = WalletManager(useMock: true)
        let call = HeldCall()
        var late: [Int] = []
        let result = await manager.waitForServer(upTo: .milliseconds(20)) { await call.run() } onLate: {
            // Deletion must stay blocked while the late result is written
            #expect(manager.isWalletBusy)
            late.append($0)
        }
        #expect(result == nil)
        #expect(!manager.isLoadingWalletData)
        #expect(manager.isWalletBusy)

        call.answer(7)
        await settle { !manager.isWalletBusy }
        #expect(late == [7])
        #expect(!manager.isWalletBusy)
    }

    @Test("A second call succeeds beside a hanging one")
    func besideHanging() async {
        let manager = WalletManager(useMock: true)
        let calls = [HeldCall(), HeldCall()]
        for call in calls {
            _ = await manager.waitForServer(upTo: .milliseconds(20)) { await call.run() } onLate: { _ in }
        }
        #expect(manager.runningServerCalls == 2)
        #expect(await manager.waitForServer(upTo: .seconds(5)) { 1 } onLate: { _ in } == 1)

        calls[1].answer(0)
        await settle { manager.runningServerCalls == 1 }
        #expect(manager.isWalletBusy)
        calls[0].answer(0)
        await settle { manager.runningServerCalls == 0 }
        #expect(!manager.isWalletBusy)
    }

    @Test("Only a synced wallet has its connected sync cut short")
    func syncLimits() {
        func limit(_ connected: Bool, _ synced: Bool) -> Duration {
            WalletManager.arkSyncWaitLimit(handshakeSucceeded: connected, hasSyncedBefore: synced)
        }
        #expect(limit(true, false) > limit(true, true))
        #expect(limit(false, false) > limit(false, true))
        #expect(limit(false, true) < limit(true, true))
    }

    @Test("A retry while a pass runs on without a server dials at once and queues one refresh")
    func retryBesideOfflinePass() async {
        let manager = WalletManager(useMock: true)
        manager.isRefreshing = true
        manager.refreshContinuesOffline = true

        await manager.refreshOrReopen()
        #expect(manager.lateHandshakes == 1)
        #expect(manager.isFollowUpRefreshQueued)

        // Once the pass has ended, the queued refresh loads the data
        manager.refreshContinuesOffline = false
        manager.isRefreshing = false
        await settle { !manager.isFollowUpRefreshQueued }
        #expect(!manager.isFollowUpRefreshQueued)
    }

    @Test("An Activity pull ends with the Ark data, other callers wait for the whole pass")
    func pullEndsWithArkData() async {
        let manager = WalletManager(useMock: true)
        await manager.refreshOrReopen(returnsOnArkData: true)
        #expect(manager.isRefreshing)
        #expect(!manager.isArkBalanceRefreshing)

        // Joins the pass the pull left behind
        await manager.refreshOrReopen()
        #expect(!manager.isRefreshing)
        #expect(!manager.refreshHasPublishedArkData)
    }

    private final class CountingWallet: MockBarkWallet {
        struct Unreachable: Swift.Error {}
        var isReachable = true
        var hasChain = true
        private(set) var historyReads = 0
        var onReconnect: () async -> Void = {}
        private(set) var arkSyncs = 0
        private(set) var onchainSyncs = 0
        private(set) var isWalkingHistory = false
        private(set) var balanceReads: [(afterSyncs: Int, duringWalk: Bool)] = []
        override func reconnectServer() async throws {
            await onReconnect()
            if !isReachable { throw Unreachable() }
        }
        override func syncArk() async throws { arkSyncs += 1 }
        override func syncOnchain() async throws {
            onchainSyncs += 1
            // The balance overcounts during a history walk, so no read may
            // land inside it
            isWalkingHistory = true
            defer { isWalkingHistory = false }
            try await Task.sleep(for: .milliseconds(50))
            if !hasChain { throw Unreachable() }
        }
        override func getOnchainTransactions() async throws -> [OnchainTransactionModel] {
            historyReads += 1
            return try await super.getOnchainTransactions()
        }
        override func getOnchainBalance() async throws -> OnchainBalanceResponse {
            balanceReads.append((onchainSyncs, isWalkingHistory))
            return try await super.getOnchainBalance()
        }
    }

    @Test("A pull during the onchain steps dials and syncs Ark only", arguments: [true, false])
    func pullBesideOnchainSteps(isReachable: Bool) async {
        let manager = WalletManager(useMock: true)
        let wallet = CountingWallet()
        wallet.isReachable = isReachable
        manager.wallet = wallet
        manager.isRefreshing = true
        manager.refreshHasPublishedArkData = true

        await manager.refreshOrReopen(returnsOnArkData: true)
        #expect(wallet.arkSyncs == (isReachable ? 1 : 0))
        #expect(wallet.onchainSyncs == 0)
        // The running pass must not report "connected" over a newer failure
        #expect((manager.dialFailureBesidePass == nil) == isReachable)
        #expect(manager.runningServerCalls == 0)
    }

    @Test("Opening Balance refreshes, but never beside a running pass", arguments: [true, false])
    func refreshUnlessLoading(isLoading: Bool) async {
        let manager = WalletManager(useMock: true)
        let wallet = CountingWallet()
        manager.wallet = wallet
        manager.onchainTransactionService = OnchainTransactionService(wallet: wallet, taskManager: TaskDeduplicationManager())
        manager.isInitialized = true
        manager.isRefreshing = isLoading

        await manager.refreshUnlessLoading()
        #expect(wallet.onchainSyncs == (isLoading ? 0 : 1))
    }

    @Test("A dial that gives up after a newer handshake succeeded changes nothing")
    func outdatedDialFailure() async {
        let manager = WalletManager(useMock: true)
        let wallet = CountingWallet()
        wallet.isReachable = false
        wallet.onReconnect = {
            #expect(manager.dialsBesidePass == 1)
            manager.lastHandshakeAt = .now
        }
        manager.wallet = wallet
        manager.isRefreshing = true
        manager.refreshHasPublishedArkData = true

        await manager.refreshOrReopen(returnsOnArkData: true)
        #expect(manager.dialFailureBesidePass == nil)
        #expect(manager.dialsBesidePass == 0)
    }

    @Test("A failed onchain sync keeps the last known history and recovers")
    func failedSyncKeepsHistory() async {
        let wallet = CountingWallet()
        let service = OnchainTransactionService(wallet: wallet, taskManager: TaskDeduplicationManager())
        await service.syncWallet()
        await service.refreshTransactions()
        let known = service.onchainTransactions
        #expect(!known.isEmpty)

        // Without the chain a read would come back without tip and block times
        wallet.hasChain = false
        await service.syncWallet()
        await service.refreshTransactions()
        #expect(wallet.historyReads == 1)
        #expect(service.onchainTransactions == known)
        #expect(service.error != nil)

        wallet.hasChain = true
        await service.syncWallet()
        await service.refreshTransactions()
        #expect(wallet.historyReads == 2)
        #expect(service.error == nil)
    }

    @Test("Every full refresh syncs the onchain wallet once and reads its balance afterwards")
    func oneOnchainSyncPerRefresh() async {
        let manager = WalletManager(useMock: true)
        let wallet = CountingWallet()
        let tasks = TaskDeduplicationManager()
        manager.wallet = wallet
        manager.onchainTransactionService = OnchainTransactionService(wallet: wallet, taskManager: tasks)
        manager.balanceService = BalanceService(wallet: wallet, taskManager: tasks, cacheManager: WalletCacheManager())

        // The second one follows at once: it must not be answered from memory
        await manager.refresh()
        await manager.refresh()
        #expect(wallet.onchainSyncs == 2)
        #expect(wallet.balanceReads.map(\.afterSyncs) == [1, 2])
        #expect(!wallet.balanceReads.contains { $0.duringWalk })
    }

    @Test("A hanging first handshake after an open is not repeated")
    func launchDoesNotRepeatHangingHandshake() {
        #expect(WalletManager.handshakeWaitLimit >= WalletManager.openHandshakeRetryBudget)
    }
}
