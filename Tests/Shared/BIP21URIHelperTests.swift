//
//  BIP21URIHelperTests.swift
//  ArkeMobileTests
//
//  Created by Assistant on 12/19/26.
//

import Testing
import Foundation

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

/// Direct coverage of the BTC-string-to-sats conversion every BIP-21 parser
/// in the app funnels through (fix 7338733). `AddressValidatorTests` covers
/// the same cases end to end through `parsePaymentRequest`; this pins the
/// helper itself so a future caller cannot regress it unnoticed.
@Suite("BIP-21 amount to satoshis")
struct BIP21URIHelperTests {

    @Test("Plain decimals convert exactly, without binary float drift", arguments: [
        ("0.00005000", 5_000),
        ("0.57", 57_000_000),
        ("1", 100_000_000),
        ("0.00000001", 1),
        ("21000000", 2_100_000_000_000_000),
        (".5", 50_000_000),
        ("5.", 500_000_000)
    ])
    func exactConversion(amount: String, sats: Int) {
        #expect(BIP21URIHelper.satoshis(fromBTCAmount: amount) == sats)
    }

    @Test("Anything that is not a plain positive decimal is rejected", arguments: [
        "nan", "inf", "1e11", "0x1p-3", "-1", "0", "0.0", "",
        "0.000000001",      // nine fraction digits: below one sat
        "21000000.00000001", // one sat over 21M BTC
        "123456789",         // nine integer digits
        "12abc", "1,5", " 1"
    ])
    func rejected(amount: String) {
        #expect(BIP21URIHelper.satoshis(fromBTCAmount: amount) == nil)
    }
}
