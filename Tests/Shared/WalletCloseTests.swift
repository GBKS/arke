//
//  WalletCloseTests.swift
//  Arké
//
//  Closing the wallet: the marker that lets the next import remove what an
//  interrupted full wipe left, the wait before the hand-over's backup, and
//  overlapping closes (Docs/Features/Wallet_Close_Silent_Server.md §4). The
//  daemon stop itself needs a running bark wallet and was run in a harness.
//

import Testing
import Foundation
#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

/// Serialized: the marker lives in the app's own defaults
@Suite(.serialized)
@MainActor
final class WalletCloseTests {
    private struct Failed: Swift.Error {}

    /// Records what an app quit during the file step would leave behind
    private final class DeletingWallet: MockBarkWallet {
        var fails = false
        private(set) var markedDuringDelete: Bool?
        override func deleteWallet() async throws -> String {
            markedDuringDelete = SecurityService.hasStaleWalletDirectory()
            if fails { throw Failed() }
            return ""
        }
    }

    init() { SecurityService.clearStaleWalletDirectory() }
    deinit { SecurityService.clearStaleWalletDirectory() }

    private func manager(_ wallet: DeletingWallet) -> WalletManager {
        let manager = WalletManager(useMock: true)
        manager.wallet = wallet
        return manager
    }

    @Test("A full wipe marks the folder before the files go, and clears the marker after")
    func fullWipe() async throws {
        let wallet = DeletingWallet()
        _ = try await manager(wallet).deleteWallet(scope: .everywhere)
        #expect(wallet.markedDuringDelete == true)
        #expect(!SecurityService.hasStaleWalletDirectory())
    }

    @Test("A full wipe that cannot remove the files leaves the marker")
    func failedFullWipe() async {
        let wallet = DeletingWallet()
        wallet.fails = true
        await #expect(throws: Failed.self) { try await self.manager(wallet).deleteWallet(scope: .everywhere) }
        #expect(SecurityService.hasStaleWalletDirectory())
    }

    @Test("A local-only deletion never marks the folder: the account keeps that wallet")
    func localOnly() async throws {
        let wallet = DeletingWallet()
        _ = try await manager(wallet).deleteWallet(scope: .localOnly)
        #expect(wallet.markedDuringDelete == false)
    }

    @Test("Only a successful open clears the marker")
    func openClearsMarker() async throws {
        let wallet = try #require(BarkWalletFFI(networkConfig: .signet))
        SecurityService.recordStaleWalletDirectory()
        await #expect(throws: Failed.self) { try await wallet.openLeavingNoTraces { throw Failed() } as Int }
        #expect(SecurityService.hasStaleWalletDirectory())

        _ = try await wallet.openLeavingNoTraces { 1 }
        #expect(!SecurityService.hasStaleWalletDirectory())
    }

    @Test("The final backup waits for a running server call, but not without end")
    func waitsBeforeBackup() async {
        let manager = WalletManager(useMock: true)
        #expect(await manager.waitForDatabaseWriters(upTo: .zero))

        manager.runningServerCalls = 1
        #expect(await !manager.waitForDatabaseWriters(upTo: .milliseconds(150)))

        Task {
            try? await Task.sleep(for: .milliseconds(150))
            manager.runningServerCalls = 0
        }
        #expect(await manager.waitForDatabaseWriters(upTo: .seconds(5)))
    }

    @Test("A second close waits for the running one")
    func overlappingCloses() async throws {
        let wallet = try #require(BarkWalletFFI(networkConfig: .signet))
        var isFinished = false
        wallet.runningShutdown = Task {
            try? await Task.sleep(for: .milliseconds(150))
            isFinished = true
        }
        await wallet.shutdownWallet()
        #expect(isFinished)
        #expect(wallet.closesInProgress == 0)
    }

    @Test("A close without a backup calls off the one a slower hand-over has yet to write")
    func backupCalledOff() throws {
        let wallet = try #require(BarkWalletFFI(networkConfig: .signet))
        wallet.beginClose(backingUp: true)
        #expect(!wallet.isFinalBackupCalledOff)

        wallet.beginClose(backingUp: false)
        // The hand-over reaches its shutdown only now
        wallet.beginClose(backingUp: true)
        #expect(wallet.isFinalBackupCalledOff)

        // Still off after the other close is done, but not for the next wallet
        wallet.endClose()
        wallet.endClose()
        #expect(wallet.isFinalBackupCalledOff)
        wallet.endClose()
        #expect(!wallet.isFinalBackupCalledOff)
    }
}
