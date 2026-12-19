//
//  AddressErrors.swift
//  Ark wallet prototype
//
//  Created by Assistant on 1/12/26.
//

import Foundation

/// Errors related to address generation and management
enum AddressError: LocalizedError {
    case gapLimitExceeded(unusedCount: Int)
    case duplicateAddress(String)

    var errorDescription: String? {
        switch self {
        case .gapLimitExceeded(let count):
            return String(localized: "error_address_gap_limit",
                          defaultValue: "Gap limit exceeded: \(count) unused addresses. Please use an existing address before generating more.")
        case .duplicateAddress(let address):
            return String(localized: "error_address_duplicate", defaultValue: "Address already exists: \(address)")
        }
    }
}
