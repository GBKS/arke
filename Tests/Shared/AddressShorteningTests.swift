//
//  AddressShorteningTests.swift
//  Arké Tests
//
//  The row abbreviation rule (Docs/Features/Send_Input_Resolution.md §8):
//  names are read whole, opaque strings keep prefix and suffix, and a cut
//  that saves nothing is not made. The old fixed rule turned the
//  17-character `hello@getalby.com` into the 19-character
//  `hello@ge...alby.com`.
//

import Testing
import Foundation

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Address shortening")
struct AddressShorteningTests {

    @Test("A Lightning address is never cut, whatever its length", arguments: [
        "hello@getalby.com",
        "averyveryverylongusername@some.long.domain.example.com"
    ])
    func namesStayWhole(name: String) {
        #expect(name.shortenedAddress() == name)
    }

    @Test("A ₿ BIP-353 name is never cut")
    func bitcoinSymbolNameStaysWhole() {
        #expect("₿matt@mattcorallo.com".shortenedAddress() == "₿matt@mattcorallo.com")
    }

    @Test("An opaque string that would save fewer than six characters stays whole")
    func shortOpaqueStringStaysWhole() {
        // 24 characters: 8 + 3 + 8 would save only 5
        let address = "bc1qabcdefghijklmnopqrst"
        #expect(address.count == 24)
        #expect(address.shortenedAddress() == address)
    }

    @Test("A long opaque string keeps its prefix and suffix")
    func longOpaqueStringIsCut() {
        let address = "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx"
        #expect(address.shortenedAddress() == "tb1qw508...7kxpjzsx")
        #expect(address.shortenedAddress().count == 19)
    }

    @Test("Custom widths apply the same saving rule")
    func customWidths() {
        let twentyTwo = "lnbc1234567890abcdefgh"
        #expect(twentyTwo.count == 22)
        // 8 + 6 + 8 = 22: not longer than that, so whole
        #expect(twentyTwo.shortenedAddress(prefix: 8, suffix: 6) == twentyTwo)
        let twentyThree = twentyTwo + "i"
        #expect(twentyThree.shortenedAddress(prefix: 8, suffix: 6) == "lnbc1234...defghi")
    }
}
