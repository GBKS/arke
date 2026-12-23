//
//  OnchainScanTests.swift
//  Arké
//
//  When a device that became primary has to scan for the wallet's onchain
//  history, and where the wallet's addresses are
//  (Docs/Features/Onchain_Scan_After_Handover.md)
//

import Testing
import Foundation
import Bark
#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@MainActor
struct OnchainScanTests {
    private static let phrase = Array(repeating: "abandon", count: 11).joined(separator: " ") + " about"
    private static let tenure = Date(timeIntervalSince1970: 1_750_000_000)

    @Test("A scan is owed for a database never scanned, and once per tenure")
    func owed() {
        func owes(_ lastScan: Date?, _ tenure: Date?) -> Bool {
            OnchainScanRecord(lastScan: lastScan).owesScan(primaryTenureStart: tenure)
        }
        #expect(owes(nil, Self.tenure))
        #expect(owes(nil, nil))
        // Primary again after a hand-back: the database is there but old
        #expect(owes(Self.tenure.addingTimeInterval(-1), Self.tenure))
        #expect(!owes(Self.tenure.addingTimeInterval(1), Self.tenure))
        #expect(!owes(Self.tenure, nil))
    }

    @Test("The record survives a relaunch, and an unreadable one means scan again")
    func record() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OnchainScanTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(OnchainScanRecord.load(from: directory) == OnchainScanRecord())
        let record = OnchainScanRecord(lastScan: Self.tenure, revealedThrough: 7)
        record.save(to: directory)
        #expect(OnchainScanRecord.load(from: directory) == record)

        try "?".write(to: directory.appendingPathComponent(OnchainScanRecord.fileName), atomically: true, encoding: .utf8)
        #expect(OnchainScanRecord.load(from: directory) == OnchainScanRecord())
    }

    /// The expected addresses came out of bark 0.9.3 for this phrase
    @Test("Derived addresses are the ones bark hands out", arguments: [
        (0, "tb1p8wpt9v4frpf3tkn0srd97pksgsxc5hs52lafxwru9kgeephvs7rqlqt9zj"),
        (1, "tb1p90h6z3p36n9hrzy7580h5l429uwchyg8uc9sz4jwzhdtuhqdl5eqmpwq6n"),
        (7, "tb1pyfv094rr0vk28lf8v9yx3veaacdzg26ztqk4ga84zucqqhafnn5q9my9rz"),
        (20, "tb1pw0mxf20gyzq7cuc3rzc5n5juuad8l6299cwgehdcrp7ljkujep9sy38dw6")
    ])
    func matchesBark(position: UInt32, address: String) throws {
        var positions = try OnchainAddressPositions(mnemonic: Self.phrase, network: .signet)
        #expect(try positions.position(of: address) == position)
        #expect(try positions.position(of: address) == position)
    }

    @Test("The highest known address counts, rows of another wallet do not")
    func highest() throws {
        var positions = try OnchainAddressPositions(mnemonic: Self.phrase, network: .signet)
        let foreign = "tb1pforeign"
        let known = ["tb1pyfv094rr0vk28lf8v9yx3veaacdzg26ztqk4ga84zucqqhafnn5q9my9rz", foreign,
                     "tb1p90h6z3p36n9hrzy7580h5l429uwchyg8uc9sz4jwzhdtuhqdl5eqmpwq6n"]
        #expect(try positions.highestPosition(of: known) == 7)
        #expect(try positions.highestPosition(of: [foreign]) == nil)
        #expect(try positions.highestPosition(of: []) == nil)
    }

    /// Hands out addresses like bark: always the next one
    private final class Store {
        var next: UInt32
        let addresses: [String]
        init(next: UInt32 = 0, addresses: [String]) { self.next = next; self.addresses = addresses }
        func newAddress() -> String { defer { next += 1 }; return addresses[Int(next)] }
    }

    @Test("Revealing stops at the highest known address and costs none afterwards")
    func reveal() async throws {
        var positions = try OnchainAddressPositions(mnemonic: Self.phrase, network: .signet)
        let all = try (0..<30).map { try positions.address(at: $0) }

        // A new primary: another device has handed out 0 to 7
        let store = Store(addresses: all)
        var revealed = try await positions.reveal(Array(all[0...7]), through: nil) { store.newAddress() }
        #expect(revealed.count == 8)
        #expect(revealed.through == 7)
        revealed = try await positions.reveal(Array(all[0...7]), through: revealed.through) { store.newAddress() }
        #expect(revealed.count == 0)

        // This device hands out the next one and notes it
        #expect(store.newAddress() == all[8])
        revealed = try await positions.reveal(Array(all[0...8]), through: 8) { store.newAddress() }
        #expect(revealed.count == 0)

        // An address of the other device arrives late
        revealed = try await positions.reveal([all[11]], through: 8) { store.newAddress() }
        #expect(revealed.through == 11)
        #expect(store.next == 12)
    }

    @Test("A long list is caught up over several refreshes")
    func revealInSteps() async throws {
        var positions = try OnchainAddressPositions(mnemonic: Self.phrase, network: .signet)
        let all = try (0..<30).map { try positions.address(at: $0) }
        let store = Store(addresses: all)
        var revealed = try await positions.reveal([all[9]], through: nil, atMost: 6) { store.newAddress() }
        #expect(revealed.through == 5)
        revealed = try await positions.reveal([all[9]], through: revealed.through, atMost: 6) { store.newAddress() }
        #expect(revealed.through == 9)
    }
}
