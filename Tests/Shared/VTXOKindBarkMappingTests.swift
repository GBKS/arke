//
//  VTXOKindBarkMappingTests.swift
//  ArkeMobileTests
//
//  Created by Assistant on 12/19/26.
//

import Testing
import ArkeUI

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

/// bark-ffi formats `Vtxo.kind` as the Rust `Debug` name of
/// `VtxoPolicyKind`. This list is the enum at bark-0.9.3
/// (`lib/src/vtxo/policy/mod.rs`); re-read it on every bindings bump and
/// add any new variant here, so a coin kind the app has never seen fails a
/// test instead of silently reading as a plain coin.
@Suite("VTXO kind strings from bark-ffi")
struct VTXOKindBarkMappingTests {

    static let debugNamesAtBark093: [(String, VTXOKind)] = [
        ("Pubkey", .pubkey),
        ("ServerHtlcSend", .serverHTLCSend),
        ("ServerHtlcSend_v0", .serverHTLCSend),
        ("ServerHtlcRecv", .serverHTLCRecv),
        ("ServerHtlcRecv_v0", .serverHTLCRecv),
        ("Htlc", .htlc),
        ("ServerOwned", .serverOwned),
        ("Checkpoint", .checkpoint),
        ("Expiry", .expiry),
        ("HarkLeaf", .harkLeaf),
        ("HarkLeaf_v0", .harkLeaf),
        ("HarkForfeit", .harkForfeit),
        ("HarkForfeit_v0", .harkForfeit)
    ]

    @Test("Every Debug name bark-0.9.3 can emit maps to its kind", arguments: debugNamesAtBark093)
    func debugNames(name: String, expected: VTXOKind) {
        #expect(VTXOKind(barkKind: name) == expected)
    }

    @Test("The app's own raw values and bark's kebab-case Display names still resolve", arguments: VTXOKind.allCases)
    func rawValuesRoundTrip(kind: VTXOKind) {
        #expect(VTXOKind(barkKind: kind.rawValue) == kind)
    }

    @Test("A pending Lightning receive is an HTLC receive coin, not a plain coin")
    func lightningReceiveCoinKind() {
        // The device log of 2026-11-20 showed `ServerHtlcRecv` falling to pubkey
        #expect(VTXOKind(barkKind: "ServerHtlcRecv") == .serverHTLCRecv)
        #expect(VTXOKind(barkKind: "ServerHtlcRecv") != .pubkey)
    }

    @Test("Unknown strings are nil, so the caller chooses the fallback and logs it", arguments: [
        "", "Unknown", "pubkey_v1", "server", "ServerHtlc"
    ])
    func unknownIsNil(name: String) {
        #expect(VTXOKind(barkKind: name) == nil)
    }
}
