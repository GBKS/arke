//
//  PaymentInputDetectionTests.swift
//  ArkéTests
//
//  Every string the Send screen accepts (paste, scan, NFC, nearby) goes
//  through `AddressValidator.parsePaymentRequest`. This table pins what each
//  input kind is detected as, which network it claims, how the two URI
//  schemes compose destinations, and how the network filter treats the
//  result. It is the decision record for the Tier 3 "input field type
//  detection" item (2026-12-19); the parsers' own edge cases live in
//  `AddressValidatorTests`, `LightningInvoiceParserTests` and
//  `BIP21URIHelperTests`.
//

import Testing
import Foundation
import ArkeUI

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Payment input detection")
struct PaymentInputDetectionTests {

    // MARK: - Samples

    /// Real mainnet invoice (2,000 sats) from the parser tests; the HRP swaps
    /// below keep its payload, which the parser reads before any checksum.
    private static let mainnetInvoiceBody = "20u1p4pxzcgpp5ugadm6v6t45xka40v72ufn7lmsla5umhv7470tjrhfv2gm880pqqdq5g9kxy7fqd9h8vmmfvdjscqzpgxqyz5vqsp5884qlg03qftasvufef7y6xafcvpaxr9aeyl40kzf92jqffl82u9q9qxpqysgqz0r0ud3ha7vrwmkfwsnrrw5nwjukmcmkpzkn2whahvr3uqeyd443942nyrg8252sh2x4rmdavfvs3mr2mkypyxdyjqjr9md64g2xfkcqkhrz7f"
    static let mainnetInvoice = "lnbc" + mainnetInvoiceBody
    static let signetInvoice = "lntbs" + mainnetInvoiceBody
    static let regtestInvoice = "lnbcrt" + mainnetInvoiceBody

    static let mainnetBech32 = "bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq"
    static let mainnetTaproot = "bc1p5d7rjq7g6rdk2yhzks9smlaqtedr4dekq08ge8ztwac72sfr9rusxg3297"
    static let mainnetLegacy = "1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN2"
    static let mainnetP2SH = "3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy"
    static let testnetBech32 = "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx"
    static let testnetP2SH = "2MzQwSSnBHWHqSAqtTVQ6v47XtaisrJa1Vc"
    static let mainnetArk = "ark1pm6sr0fpzqqpu4k5llkn6wdswx48fwjjujgu4gm679lqwudrzghz7a2rx7wuup9cpqq6ssw20"
    static let signetArk = "tark1pm6sr0fpzqqpu4k5llkn6wdswx48fwjjujgu4gm679lqwudrzghz7a2rx7wuup9cpqq6ssw20"
    /// Synthetic, like the validator tests: the decoder checks the payload
    /// length (66 bytes), not the checksum
    static let mainnetSilentPayments = "sp1" + String(repeating: "q", count: 112)
    static let signetSilentPayments = "ssp1" + String(repeating: "q", count: 112)
    static let lightningAddress = "alice@example.com"
    static let bip353Address = "₿alice@example.com"
    static let lnurl = "lnurl1dp68gurn8ghj7um9wfmxjcm99e3k7mf0v9cxj0m385ekvcenxc6r2c35xvukxefcv5mkvv34x5ekzd3ev56nyd3hxqurzepexejxxepnxscrvwfnv9nxzcn9xq6xyefhvgcxxcmyxymnserxfq5fns"
    static let bolt12Offer = "lno1pg257enxv4ezqcneype82um50ynhxgrwdajx283qfwdpl28qqmc78ymlvhmxcsywdk5wrjnj36jryg488qwlrnzyjczlqsp9nyu4phcg6dqhlhzgxagfu4zj3d7hs3pc0"

    struct Expectation: CustomTestStringConvertible {
        let input: String
        let format: AddressFormat
        let network: BitcoinNetwork?
        var testDescription: String { "\(format.rawValue) \(network.map(\.rawValue) ?? "no network"): \(input.prefix(18))…" }
    }

    // MARK: - One input, one format

    @Test("Each input kind is detected with its network", arguments: [
        Expectation(input: mainnetBech32, format: .bitcoin, network: .mainnet),
        Expectation(input: mainnetTaproot, format: .bitcoin, network: .mainnet),
        Expectation(input: mainnetLegacy, format: .bitcoin, network: .mainnet),
        Expectation(input: mainnetP2SH, format: .bitcoin, network: .mainnet),
        Expectation(input: testnetBech32, format: .bitcoin, network: .testnet),
        Expectation(input: testnetP2SH, format: .bitcoin, network: .testnet),
        Expectation(input: mainnetArk, format: .ark, network: .mainnet),
        Expectation(input: signetArk, format: .ark, network: .signet),
        Expectation(input: mainnetSilentPayments, format: .silentPayments, network: .mainnet),
        Expectation(input: signetSilentPayments, format: .silentPayments, network: .signet),
        Expectation(input: mainnetInvoice, format: .lightningInvoice, network: .mainnet),
        Expectation(input: signetInvoice, format: .lightningInvoice, network: .signet),
        Expectation(input: regtestInvoice, format: .lightningInvoice, network: .regtest),
        Expectation(input: lightningAddress, format: .lightning, network: nil),
        Expectation(input: bip353Address, format: .bip353, network: nil),
        Expectation(input: lnurl, format: .lnurl, network: nil),
        Expectation(input: bolt12Offer, format: .bolt12, network: nil),
    ])
    func detectsKind(_ expected: Expectation) throws {
        let request = try #require(AddressValidator.parsePaymentRequest(expected.input))
        #expect(request.destinations.count == 1)
        #expect(request.primaryFormat == expected.format)
        #expect(request.primaryNetwork == expected.network)
        #expect(request.primaryAddress == expected.input)
    }

    @Test("Surrounding whitespace and newlines are ignored")
    func trimsInput() throws {
        let request = try #require(AddressValidator.parsePaymentRequest("  \(Self.mainnetBech32)\n"))
        #expect(request.primaryAddress == Self.mainnetBech32)
    }

    @Test("Case does not matter for bech32 kinds, and the original casing is kept", arguments: [
        mainnetBech32, signetArk, mainnetSilentPayments, lnurl, bolt12Offer,
    ])
    func caseInsensitive(input: String) throws {
        let upper = input.uppercased()
        let request = try #require(AddressValidator.parsePaymentRequest(upper))
        #expect(request.primaryAddress == upper)
        #expect(request.primaryFormat == AddressValidator.parsePaymentRequest(input)?.primaryFormat)
    }

    @Test("An invoice whose payload cannot be read is still a Lightning invoice, with no network claim")
    func unreadableInvoiceFallsBack() throws {
        let request = try #require(AddressValidator.parsePaymentRequest("lnbc1notaninvoice"))
        #expect(request.primaryFormat == .lightningInvoice)
        #expect(request.primaryNetwork == nil)
        #expect(request.amount == nil)
    }

    @Test("The mainnet invoice carries its amount into the request")
    func invoiceAmount() throws {
        let request = try #require(AddressValidator.parsePaymentRequest(Self.mainnetInvoice))
        #expect(request.amount == 2_000)
    }

    @Test("Nothing payable is nil", arguments: [
        "", "hello", "bc1q", "alice@", "@example.com", "bitcoin:", "bitcoin:hello", "lightning:",
        "lightning:hello", "0x1234567890abcdef1234567890abcdef12345678",
    ])
    func rejectsGarbage(input: String) {
        #expect(AddressValidator.parsePaymentRequest(input) == nil)
    }

    // MARK: - URIs

    @Test("A BIP-21 URI lists the address first and every known alternative after it")
    func bip21Composition() throws {
        let uri = "bitcoin:\(Self.mainnetBech32)?amount=0.001&label=Coffee&ark=\(Self.mainnetArk)&lightning=\(Self.mainnetInvoice)&lno=\(Self.bolt12Offer)&sp=\(Self.mainnetSilentPayments)"
        let request = try #require(AddressValidator.parsePaymentRequest(uri))
        #expect(request.destinations.map(\.format) == [.bitcoin, .ark, .lightningInvoice, .bolt12, .silentPayments])
        #expect(request.amount == 100_000)
        #expect(request.label == "Coffee")
        #expect(request.originalString == uri)
    }

    @Test("A BIP-21 URI without an address is valid when it carries an alternative")
    func bip21Addressless() throws {
        let request = try #require(AddressValidator.parsePaymentRequest("bitcoin:?lightning=\(Self.mainnetInvoice)"))
        #expect(request.destinations.map(\.format) == [.lightningInvoice])
    }

    @Test("Without a BIP-21 amount the Lightning alternative's amount and description are used")
    func bip21TakesInvoiceAmount() throws {
        let request = try #require(AddressValidator.parsePaymentRequest("bitcoin:\(Self.mainnetBech32)?lightning=\(Self.mainnetInvoice)"))
        #expect(request.amount == 2_000)
    }

    @Test("The scheme is case-insensitive and unknown parameters are ignored")
    func bip21SchemeCase() throws {
        let request = try #require(AddressValidator.parsePaymentRequest("BITCOIN:\(Self.mainnetBech32)?foo=bar"))
        #expect(request.destinations.map(\.format) == [.bitcoin])
    }

    @Test("A BIP-21 URI whose address is not an address is rejected even with a valid alternative")
    func bip21BadPrimaryRejected() {
        #expect(AddressValidator.parsePaymentRequest("bitcoin:hello?lightning=\(Self.mainnetInvoice)") == nil)
    }

    @Test("lightning: wraps an invoice or an LNURL")
    func lightningScheme() throws {
        let invoice = try #require(AddressValidator.parsePaymentRequest("lightning:\(Self.mainnetInvoice)"))
        #expect(invoice.primaryFormat == .lightningInvoice)
        #expect(invoice.primaryAddress == Self.mainnetInvoice)
        let lnurl = try #require(AddressValidator.parsePaymentRequest("lightning:\(Self.lnurl)"))
        #expect(lnurl.primaryFormat == .lnurl)
    }

    // MARK: - Network filter

    @Test("A mainnet address is refused on signet; test networks accept each other")
    func networkFilter() {
        #expect(AddressValidator.parsePaymentRequest(Self.mainnetBech32, expectedNetwork: .signet) == nil)
        #expect(AddressValidator.parsePaymentRequest(Self.testnetBech32, expectedNetwork: .signet) != nil)
        #expect(AddressValidator.parsePaymentRequest(Self.signetArk, expectedNetwork: .mainnet) == nil)
        #expect(AddressValidator.parsePaymentRequest(Self.mainnetArk, expectedNetwork: .mainnet) != nil)
    }

    @Test("Network-agnostic kinds pass every filter")
    func agnosticKindsPass() {
        for input in [Self.lightningAddress, Self.bip353Address, Self.lnurl, Self.bolt12Offer] {
            #expect(AddressValidator.parsePaymentRequest(input, expectedNetwork: .signet) != nil)
            #expect(AddressValidator.parsePaymentRequest(input, expectedNetwork: .mainnet) != nil)
        }
    }

    @Test("The filter keeps only the compatible destinations of a mixed URI")
    func filterTrimsMixedURI() throws {
        let uri = "bitcoin:\(Self.mainnetBech32)?ark=\(Self.signetArk)&lightning=\(Self.signetInvoice)"
        let request = try #require(AddressValidator.parsePaymentRequest(uri, expectedNetwork: .signet))
        #expect(request.destinations.map(\.format) == [.ark, .lightningInvoice])
    }
}
