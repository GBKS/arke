//
//  ReconnectTests.swift
//  Arké
//
//  What brings the wallet back online, and when
//  (Docs/Features/Offline_Experience.md §2.2).
//

import Testing
import Foundation
#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

struct ReconnectTests {
    private func step(failed: Bool, initialized: Bool, connected: Bool) -> WalletManager.ReconnectStep {
        WalletManager.reconnectStep(walletOpenFailed: failed, isInitialized: initialized, isConnected: connected)
    }

    @Test("A wallet that did not open is reopened")
    func reopen() {
        #expect(step(failed: true, initialized: false, connected: false) == .reopen)
    }

    @Test("An open wallet refreshes only after a failed handshake")
    func openWallet() {
        #expect(step(failed: false, initialized: true, connected: false) == .refresh)
        #expect(step(failed: false, initialized: true, connected: true) == .nothing)
    }

    @Test("Onboarding, with no wallet and no failed open, is left alone")
    func onboarding() {
        #expect(step(failed: false, initialized: false, connected: false) == .nothing)
    }

    @Test("Only a database that outranks every slot copy may be reopened without a relaunch")
    func reopenIsLimited() {
        let early = Date(timeIntervalSince1970: 1_000)
        let late = Date(timeIntervalSince1970: 2_000)
        #expect(WalletManager.mayReopen(after: .decide(localModified: late, primaryTenureStart: early)))
        // Frozen from an earlier tenure: the slot may still win
        #expect(!WalletManager.mayReopen(after: .decide(localModified: early, primaryTenureStart: late)))
        // No database yet: a synced slot must be restored, not skipped
        #expect(!WalletManager.mayReopen(after: .decide(localModified: nil, primaryTenureStart: early)))
        #expect(!WalletManager.mayReopen(after: nil))
    }

    /// Which of these path updates count as the network coming back
    private func returns(_ updates: [Bool]) -> [Bool] {
        var detector = NetworkReturnDetector()
        return updates.map { detector.returned(isSatisfied: $0) }
    }

    @Test("The first path update is a baseline, not a return")
    func baseline() {
        #expect(returns([true, true]) == [false, false])
    }

    @Test("Each loss of the network ends in one return")
    func offlineAndBack() {
        #expect(returns([false, false, true, true]) == [false, false, true, false])
        #expect(returns([true, false, true]) == [false, false, true])
    }
}
