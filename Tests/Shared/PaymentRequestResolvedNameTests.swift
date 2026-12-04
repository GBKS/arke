//
//  PaymentRequestResolvedNameTests.swift
//  Arké Tests
//
//  The rule behind a destination row's title: a request shows the name it
//  was resolved from only when that name is something other than the
//  destination itself (Docs/Features/Send_Input_Resolution.md §2.4). A
//  plain Lightning address used to be shown twice, as title and as address.
//

import Testing
import Foundation
import ArkeUI

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Payment request resolved-from name")
struct PaymentRequestResolvedNameTests {

    private let lightningDestination = PaymentDestination(
        format: .lightning,
        network: nil,
        address: "alice@example.com"
    )

    private let onchainDestination = PaymentDestination(
        format: .bitcoin,
        network: .signet,
        address: "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx"
    )

    @Test("A plain Lightning address is its own destination and has no second name")
    func lightningAddressHasNoName() {
        let request = PaymentRequest(destination: lightningDestination)
        #expect(request.resolvedFromName == nil)
    }

    @Test("A BIP-353 lookup with a ₿ name keeps the name as the title")
    func bitcoinSymbolNameIsKept() {
        let request = PaymentRequest(
            destinations: [onchainDestination, lightningDestination],
            originalString: "₿alice@example.com"
        )
        #expect(request.resolvedFromName == "₿alice@example.com")
    }

    @Test("A BIP-353 lookup with a plain user@domain name keeps the name when it resolved to something else")
    func userAtDomainNameIsKeptWhenResolved() {
        let request = PaymentRequest(
            destinations: [onchainDestination],
            originalString: "alice@example.com"
        )
        #expect(request.resolvedFromName == "alice@example.com")
    }

    @Test("A bare address has no name")
    func bareAddressHasNoName() {
        let request = PaymentRequest(destination: onchainDestination)
        #expect(request.resolvedFromName == nil)
    }
}
