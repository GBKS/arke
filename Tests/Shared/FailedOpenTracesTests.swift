//
//  FailedOpenTracesTests.swift
//  Arké
//
//  A wallet open that failed must not change which database a later launch
//  picks (Docs/Features/Backup_Restore.md §2.16, contract rule 29). Runs the
//  real `Wallet.open` against addresses nothing listens on. In the app the
//  onchain wallet opens first and already fails without internet, so what
//  reaches this state in the field is a reachable chain source with an
//  unreachable Ark server, not airplane mode.
//

import Testing
import Foundation
import SQLite3
import Bark
#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@MainActor
struct FailedOpenTracesTests {
    /// The BIP39 all-zero test vector, never a real wallet
    private static let testPhrase = Array(repeating: "abandon", count: 11).joined(separator: " ") + " about"
    private static let longAgo = Date(timeIntervalSince1970: 1_700_000_000)
    private static let tenureStart = Date(timeIntervalSince1970: 1_750_000_000)

    private let directory: URL
    private var service: WalletBackupService { WalletBackupService(walletDirectory: directory) }
    private var live: URL { directory.appendingPathComponent(WalletBackupService.currentDatabaseFileName) }
    private var unused: URL { directory.appendingPathComponent(WalletBackupService.unusedDatabaseFileName) }

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FailedOpenTracesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private var marker: URL { directory.appendingPathComponent(WalletBackupService.unfinishedCreationMarkerFileName) }

    /// The smallest database that counts as a wallet: an identity, no state
    private func makeWallet() throws {
        try run("CREATE TABLE bark_properties (id INTEGER); INSERT INTO bark_properties VALUES (1)")
    }

    private func date() throws -> Date? {
        try FileManager.default.attributesOfItem(atPath: live.path)[.modificationDate] as? Date
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: directory) }

    private func openOffline(createIfNotExists: Bool = true) async -> Bool {
        var config = BarkWalletFFI.makeConfig(from: .signet)
        config.serverAddress = "http://127.0.0.1:9"
        config.esploraAddress = "http://127.0.0.1:9"
        do {
            _ = try await Wallet.open(
                network: .signet,
                mnemonicOrSeed: Self.testPhrase,
                config: config,
                args: WalletOpenArgs(datadir: directory.path, onchain: nil, createIfNotExists: createIfNotExists)
            )
            return true
        } catch {
            return false
        }
    }

    private func run(_ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(live.path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    private func setDate(_ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: live.path)
    }

    @Test("bark leaves an empty database behind offline, and it would outrank the backup")
    func barkLeavesATrace() async throws {
        defer { cleanUp() }
        #expect(await openOffline() == false)
        #expect(FileManager.default.fileExists(atPath: live.path))
        #expect(WalletBackupService.holdsNoWallet(live))
        guard case .localIsAuthoritative = service.slotRestoreDecision(primaryTenureStart: Self.tenureStart) else {
            Issue.record("The hazard is gone; the repair may no longer be needed")
            return
        }
    }

    @Test("A failed creation leaves the device without a database, so the backup is restored")
    func newFileIsMovedAside() async throws {
        defer { cleanUp() }
        let attempt = service.beginOpen()
        #expect(await openOffline() == false)
        service.endOpen(attempt, succeeded: false)
        #expect(!FileManager.default.fileExists(atPath: live.path))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(FileManager.default.fileExists(atPath: unused.path))
    }

    @Test("A frozen database keeps its date through a failed open that migrates it")
    func frozenDatabaseKeepsItsDate() async throws {
        defer { cleanUp() }
        try run("CREATE TABLE placeholder (id INTEGER)")
        try setDate(Self.longAgo)
        let attempt = service.beginOpen()
        #expect(await openOffline() == false)
        // Otherwise the open wrote nothing and this test proves nothing
        #expect(try date() != Self.longAgo)

        service.endOpen(attempt, succeeded: false)
        guard case .localPredatesTenure = service.slotRestoreDecision(primaryTenureStart: Self.tenureStart) else {
            Issue.record("The frozen database reads as written in this tenure")
            return
        }
    }

    @Test("Only a readable database without an identity counts as no wallet")
    func whatHoldsAWallet() throws {
        defer { cleanUp() }
        #expect(!service.setAsideDatabaseWithoutWallet())

        try run("CREATE TABLE bark_properties (id INTEGER)")
        #expect(WalletBackupService.holdsNoWallet(live))
        try run("INSERT INTO bark_properties VALUES (1)")
        #expect(!WalletBackupService.holdsNoWallet(live))
        #expect(!service.setAsideDatabaseWithoutWallet())

        // Damaged is not absent, not even with a marker beside it
        try Data(repeating: 0x41, count: 4096).write(to: live)
        try Data().write(to: marker)
        #expect(!service.setAsideDatabaseWithoutWallet())
        #expect(FileManager.default.fileExists(atPath: live.path))
    }

    @Test("A process killed during the creation: the next launch moves the file aside")
    func killedCreation() async throws {
        defer { cleanUp() }
        #expect(await openOffline() == false)
        #expect(service.setAsideDatabaseWithoutWallet())
        #expect(!FileManager.default.fileExists(atPath: live.path))

        // Killed later, after the identity but before the recovery ran
        try makeWallet()
        try Data().write(to: marker)
        #expect(service.setAsideDatabaseWithoutWallet())
        #expect(!FileManager.default.fileExists(atPath: live.path))
    }

    @Test("A wallet in use is never moved, even beside a stale marker")
    func staleMarker() throws {
        defer { cleanUp() }
        try makeWallet()
        try run("CREATE TABLE bark_vtxo_key (id INTEGER); INSERT INTO bark_vtxo_key VALUES (0)")
        try Data().write(to: marker)
        #expect(!service.setAsideDatabaseWithoutWallet())
        #expect(FileManager.default.fileExists(atPath: live.path))
    }

    @Test("Nothing is moved while an open is using the directory")
    func openInFlight() throws {
        defer { cleanUp() }
        let attempt = service.beginOpen()
        try run("CREATE TABLE bark_properties (id INTEGER)")
        #expect(!service.setAsideDatabaseWithoutWallet())
        service.endOpen(attempt, succeeded: false)
        #expect(!FileManager.default.fileExists(atPath: live.path))
    }

    @Test("A wallet imported while an older open was failing is neither moved nor re-dated")
    func replacedDuringOpen() async throws {
        defer { cleanUp() }
        let backup = directory.appendingPathComponent("picked.sqlite")
        try makeWallet()
        try FileManager.default.moveItem(at: live, to: backup)

        // The open found nothing
        var attempt = service.beginOpen()
        _ = try await service.restoreFromUserBackup(sourceFileURL: backup)
        service.endOpen(attempt, succeeded: false)
        #expect(FileManager.default.fileExists(atPath: live.path))

        // The open found an older database
        try setDate(Self.longAgo)
        attempt = service.beginOpen()
        _ = try await service.restoreFromUserBackup(sourceFileURL: backup)
        let imported = try date()
        service.endOpen(attempt, succeeded: false)
        #expect(try date() == imported)
    }

    @Test("A finished open clears the marker")
    func finishedOpen() throws {
        defer { cleanUp() }
        let attempt = service.beginOpen()
        #expect(FileManager.default.fileExists(atPath: marker.path))
        try makeWallet()
        service.endOpen(attempt, succeeded: true)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(!service.setAsideDatabaseWithoutWallet())
    }

    @Test("Picking a file that is no wallet leaves this device's own database to come back")
    func wrongFilePicked() async throws {
        defer { cleanUp() }
        // Another app's database: right header, nothing of bark's
        try run("CREATE TABLE notes (id INTEGER)")
        let picked = directory.appendingPathComponent("picked.sqlite")
        try FileManager.default.moveItem(at: live, to: picked)

        try makeWallet()
        let own = try Data(contentsOf: live)
        _ = try await service.restoreFromUserBackup(sourceFileURL: picked)
        // The open that follows must be able to refuse this file, so it has
        // to be live and not quietly replaced by a new wallet
        #expect(FileManager.default.fileExists(atPath: live.path))
        #expect(WalletBackupService.holdsNoWallet(live))

        try service.rollBackUserBackupRestore()
        #expect(try Data(contentsOf: live) == own)
    }

    @Test("bark refuses to open a file without a wallet when it may not create one")
    func barkRefusesWithoutCreating() async throws {
        defer { cleanUp() }
        try run("CREATE TABLE notes (id INTEGER)")
        #expect(await openOffline(createIfNotExists: false) == false)
        #expect(WalletBackupService.holdsNoWallet(live))
    }

    @Test("A half-created database is moved aside, not parked, when a backup is imported over it")
    func unfinishedIsNotParked() async throws {
        defer { cleanUp() }
        let picked = directory.appendingPathComponent("picked.sqlite")
        try makeWallet()
        try FileManager.default.copyItem(at: live, to: picked)
        try Data().write(to: marker)

        _ = try await service.restoreFromUserBackup(sourceFileURL: picked)
        #expect(FileManager.default.fileExists(atPath: unused.path))
        try service.rollBackUserBackupRestore()
        #expect(!FileManager.default.fileExists(atPath: live.path))
    }

    @Test("A database put back after a failed restore keeps its date")
    func rollbackKeepsTheDate() async throws {
        defer { cleanUp() }
        let picked = directory.appendingPathComponent("picked.sqlite")
        try makeWallet()
        try FileManager.default.copyItem(at: live, to: picked)
        try setDate(Self.longAgo)
        _ = try await service.restoreFromUserBackup(sourceFileURL: picked)
        try service.rollBackUserBackupRestore()
        #expect(try date() == Self.longAgo)
    }

    @Test("After an import killed with a wrong file live, the parked original is found and put back")
    func killedImportOfWrongFile() async throws {
        defer { cleanUp() }
        try run("CREATE TABLE notes (id INTEGER)")
        let picked = directory.appendingPathComponent("picked.sqlite")
        try FileManager.default.moveItem(at: live, to: picked)
        try makeWallet()
        let own = try Data(contentsOf: live)
        _ = try await service.restoreFromUserBackup(sourceFileURL: picked)
        // Killed here; the wrong file hides the original from the check
        #expect(!service.hasStrandedParkedDatabase)

        #expect(service.setAsideDatabaseWithoutWallet())
        #expect(service.hasStrandedParkedDatabase)
        try service.rollBackUserBackupRestore()
        #expect(try Data(contentsOf: live) == own)
    }
}
