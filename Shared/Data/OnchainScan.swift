//
//  OnchainScan.swift
//  Arké
//
//  When a device has to look for the wallet's onchain history from scratch,
//  and how far its addresses have to be revealed afterwards. The iCloud backup
//  has no onchain database, so a device that becomes primary starts with an
//  empty one, or with one that missed what the other device did.
//  Docs/Features/Onchain_Scan_After_Handover.md
//

import Foundation
import BitcoinDevKit
import Bark

/// What this device's onchain database covers, in a file beside it so that
/// both are deleted together
nonisolated struct OnchainScanRecord: Codable, Equatable {
    /// Last successful scan of the whole history
    var lastScan: Date?
    /// bark's sync looks at the addresses up to this position, at least
    var revealedThrough: UInt32?

    static let fileName = "onchain-scan.json"

    /// Empty when missing or unreadable, which only means one more scan
    static func load(from directory: URL) -> OnchainScanRecord {
        (try? Data(contentsOf: directory.appendingPathComponent(fileName)))
            .flatMap { try? JSONDecoder().decode(OnchainScanRecord.self, from: $0) } ?? OnchainScanRecord()
    }

    func save(to directory: URL) {
        try? JSONEncoder().encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
    }

    /// Owed for a database never scanned, and once per primary tenure: another
    /// device was the wallet's only writer until then. An unknown tenure (the
    /// registry could not be read) says nothing against an earlier scan.
    func owesScan(primaryTenureStart: Date?) -> Bool {
        guard let lastScan else { return true }
        guard let primaryTenureStart else { return false }
        return lastScan < primaryTenureStart
    }
}

/// Positions of the wallet's onchain addresses, derived like bark derives them
/// (BIP86, external path, no passphrase). bark does not say which position an
/// address has, and `PersistentAddress.derivationIndex` is only a count.
nonisolated struct OnchainAddressPositions {
    private let descriptor: Descriptor
    private let network: BitcoinDevKit.Network
    private var positions: [String: UInt32] = [:]
    private var derivedCount: UInt32 = 0

    init(mnemonic: String, network: Bark.Network) throws {
        let network = try BDKFeeEstimator.convertToBDKNetwork(network)
        let kind: NetworkKind = network == .bitcoin ? .main : .test
        self.network = network
        descriptor = Descriptor.newBip86(
            secretKey: DescriptorSecretKey(
                networkKind: kind,
                mnemonic: try Mnemonic.fromString(mnemonic: mnemonic),
                password: nil
            ),
            keychainKind: .external,
            networkKind: kind
        )
    }

    func address(at position: UInt32) throws -> String {
        try descriptor.deriveAddress(index: position, network: network).description
    }

    /// Far more than a wallet hands out; deriving them all takes well under a
    /// second and happens once per process
    static let searchLimit: UInt32 = 2000

    /// Nil when it is not among the first `searchLimit` addresses, for example
    /// a row left by another wallet
    mutating func position(of address: String) throws -> UInt32? {
        while positions[address] == nil, derivedCount < Self.searchLimit {
            positions[try self.address(at: derivedCount)] = derivedCount
            derivedCount += 1
        }
        return positions[address]
    }

    /// Reveals until bark covers the highest of the known addresses.
    /// - Parameter through: how far bark is, nil when that is not known; one
    ///   more address is then the only way to find out
    /// - Parameter atMost: per call; the next one goes on from there
    /// - Returns: how many were revealed, and how far bark is now
    mutating func reveal(
        _ known: [String], through: UInt32?, atMost limit: Int = 200,
        newAddress: () async throws -> String
    ) async throws -> (count: Int, through: UInt32?) {
        var through = through
        var count = 0
        while let highest = try highestPosition(of: known), through.map({ $0 < highest }) ?? true, count < limit {
            // Beyond the search limit is beyond every known address
            through = try position(of: await newAddress()) ?? Self.searchLimit
            count += 1
        }
        return (count, through)
    }

    mutating func highestPosition(of addresses: [String]) throws -> UInt32? {
        var highest: UInt32?
        for address in addresses {
            guard let position = try position(of: address) else { continue }
            highest = max(highest ?? 0, position)
        }
        return highest
    }
}
