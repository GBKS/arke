//
//  AddressShortening.swift
//  Arké
//
//  One rule for abbreviating an address in a row. Human-readable names
//  (Lightning addresses, BIP-353 names) are meant to be read whole and are
//  never cut; opaque strings (bech32 addresses, invoices, offers) keep their
//  prefix and suffix, which is what people compare, and only when that
//  actually saves room. The fixed 8…8 rule used to turn the 17-character
//  `hello@getalby.com` into the 19-character `hello@ge...alby.com`
//  (Docs/Features/Send_Input_Resolution.md §8).
//

import Foundation

extension String {
    /// The address abbreviated for a row, or itself when abbreviating would
    /// not help: a name containing `@`, or a string that would save fewer
    /// than six characters.
    func shortenedAddress(prefix prefixLength: Int = 8, suffix suffixLength: Int = 8) -> String {
        if contains("@") { return self }
        // The abbreviated form is prefix + "..." + suffix; cut only when at
        // least six characters go away, so a short string is never replaced
        // by a longer or equal one
        guard count > prefixLength + suffixLength + 8 else { return self }
        return "\(prefix(prefixLength))...\(suffix(suffixLength))"
    }
}
