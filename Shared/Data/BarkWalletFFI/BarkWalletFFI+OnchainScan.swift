//
//  BarkWalletFFI+OnchainScan.swift
//  Arké
//
//  Finding the wallet's onchain funds with a database that has not seen them
//  (Docs/Features/Onchain_Scan_After_Handover.md)
//

import Foundation
import Bark
import OSLog

/// Not an error to show: the scan that settles it runs after the refresh
nonisolated struct OnchainBalanceUnknown: Swift.Error {}

extension BarkWalletFFI {
    private var onchainDirectory: URL {
        walletDir.appendingPathComponent("bdk", isDirectory: true)
    }

    func checkOnchainScan(primaryTenureStart: Date?) {
        isOnchainScanOwed = OnchainScanRecord.load(from: onchainDirectory)
            .owesScan(primaryTenureStart: primaryTenureStart)
    }

    /// After a create or import has registered this device: only then does the
    /// tenure begin that the scan has to be newer than
    func recordFreshOnchainStore() {
        guard isOnchainStoreFresh else { return }
        isOnchainStoreFresh = false
        var record = OnchainScanRecord.load(from: onchainDirectory)
        record.lastScan = Date()
        record.save(to: onchainDirectory)
    }

    /// Before every onchain sync. bark looks only at addresses this database
    /// has revealed, but the address list is shared: one that another device
    /// handed out is shown here too, and a payment to it would stay unseen.
    /// Usually there is nothing to do and bark is not called.
    /// - Parameter known: the onchain addresses of the shared list
    func revealKnownOnchainAddresses(_ known: [String]) async throws {
        guard let onchainWallet, let mnemonic = cachedMnemonic, !known.isEmpty else { return }
        let network = ffiNetwork
        let through = OnchainScanRecord.load(from: onchainDirectory).revealedThrough
        let cached = onchainAddressPositions

        let (positions, revealed) = try await Task.detached {
            var positions = try cached ?? OnchainAddressPositions(mnemonic: mnemonic, network: network)
            let revealed = try await positions.reveal(known, through: through) { try await onchainWallet.newAddress() }
            return (positions, revealed)
        }.value
        // Closed meanwhile: the folder may hold another wallet by now
        guard self.onchainWallet === onchainWallet else { return }
        onchainAddressPositions = positions
        guard revealed.count > 0 else { return }
        saveRevealed(through: revealed.through)
        Self.logger.notice("Revealed \(revealed.count) onchain address(es), up to position \(revealed.through ?? 0)")
    }

    /// For an address this device hands out itself. Without it the next refresh
    /// would reveal one more only to learn how far bark is, and unused
    /// addresses add up to gaps that end a scan too early.
    func noteRevealedOnchainAddress(_ address: String) {
        guard let mnemonic = cachedMnemonic else { return }
        do {
            var positions = try onchainAddressPositions ?? OnchainAddressPositions(mnemonic: mnemonic, network: ffiNetwork)
            let position = try positions.position(of: address)
            onchainAddressPositions = positions
            saveRevealed(through: position)
        } catch {
            Self.logger.warning("Position of the new onchain address unknown: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Reads the record again first: a scan may have saved its date meanwhile
    private func saveRevealed(through position: UInt32?) {
        guard let position else { return }
        var record = OnchainScanRecord.load(from: onchainDirectory)
        record.revealedThrough = max(record.revealedThrough ?? 0, position)
        record.save(to: onchainDirectory)
    }

    /// Looks for the wallet's whole onchain history, also beyond the addresses
    /// anyone has listed (change, exit claims)
    func scanOnchainHistory() async throws {
        guard isOnchainScanOwed, let onchainWallet else { return }
        let start = ContinuousClock.now
        let sats = try await onchainWallet.initialScan(birthdayHeight: nil)
        // Closed meanwhile: the next open decides anew
        guard self.onchainWallet === onchainWallet else { return }

        var record = OnchainScanRecord.load(from: onchainDirectory)
        record.lastScan = Date()
        record.save(to: onchainDirectory)
        isOnchainScanOwed = false
        knownOnchainTxids = nil
        discardFeeEstimator()
        let seconds = (ContinuousClock.now - start) / .seconds(1)
        Self.logger.notice("Scanned the whole onchain history: \(sats) sats, \(String(format: "%.1f", seconds), privacy: .public)s")
    }

    /// Its database is as old as bark's was; the next fee estimate starts a
    /// new one with a scan of its own
    private func discardFeeEstimator() {
        feeEstimator = nil
        let database = onchainDirectory.appendingPathComponent(BDKFeeEstimator.databaseFileName).path
        for path in [database, database + "-wal", database + "-shm", database + "-journal"] {
            try? FileManager.default.removeItem(atPath: path)
        }
    }
}
