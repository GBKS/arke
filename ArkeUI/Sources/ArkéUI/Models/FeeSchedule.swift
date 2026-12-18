//
//  FeeSchedule.swift
//  ArkéUI
//
//  Created by Claude on 04/17/26.
//  Moved into ArkéUI as pure, previewable presentation value types
//  (no SwiftData/Bark).
//

import Foundation

/// Represents a PPM (parts per million) fee tier based on VTXO expiry thresholds
public struct PpmExpiryEntry: Codable, Sendable, Equatable {
    public let expiryBlocksThreshold: Int
    public let ppm: Int

    enum CodingKeys: String, CodingKey {
        case expiryBlocksThreshold = "expiry_blocks_threshold"
        case ppm
    }

    public init(expiryBlocksThreshold: Int, ppm: Int) {
        self.expiryBlocksThreshold = expiryBlocksThreshold
        self.ppm = ppm
    }
}

/// Fee structure for boarding operations (receiving on-chain funds)
public struct BoardFeeStructure: Codable, Sendable, Equatable {
    public let minFeeSat: Int
    public let baseFeeSat: Int
    public let ppm: Int

    enum CodingKeys: String, CodingKey {
        case minFeeSat = "min_fee_sat"
        case baseFeeSat = "base_fee_sat"
        case ppm
    }

    public init(minFeeSat: Int, baseFeeSat: Int, ppm: Int) {
        self.minFeeSat = minFeeSat
        self.baseFeeSat = baseFeeSat
        self.ppm = ppm
    }
}

/// Fee structure for offboarding operations (sending to on-chain)
public struct OffboardFeeStructure: Codable, Sendable, Equatable {
    public let baseFeeSat: Int
    public let fixedAdditionalVb: Int
    public let ppmExpiryTable: [PpmExpiryEntry]

    enum CodingKeys: String, CodingKey {
        case baseFeeSat = "base_fee_sat"
        case fixedAdditionalVb = "fixed_additional_vb"
        case ppmExpiryTable = "ppm_expiry_table"
    }

    public init(baseFeeSat: Int, fixedAdditionalVb: Int, ppmExpiryTable: [PpmExpiryEntry]) {
        self.baseFeeSat = baseFeeSat
        self.fixedAdditionalVb = fixedAdditionalVb
        self.ppmExpiryTable = ppmExpiryTable
    }
}

/// Fee structure for refresh operations (extending VTXO expiry)
public struct RefreshFeeStructure: Codable, Sendable, Equatable {
    public let baseFeeSat: Int
    public let ppmExpiryTable: [PpmExpiryEntry]

    enum CodingKeys: String, CodingKey {
        case baseFeeSat = "base_fee_sat"
        case ppmExpiryTable = "ppm_expiry_table"
    }

    public init(baseFeeSat: Int, ppmExpiryTable: [PpmExpiryEntry]) {
        self.baseFeeSat = baseFeeSat
        self.ppmExpiryTable = ppmExpiryTable
    }

    /// Get the PPM rate for a given expiry
    /// - Parameter blocksUntilExpiry: Number of blocks until VTXO expiry
    /// - Returns: The PPM rate
    public func getPpm(blocksUntilExpiry: Int) -> Int {
        // Find the highest threshold that is less than or equal to blocksUntilExpiry
        var applicablePpm = 0
        for entry in ppmExpiryTable.sorted(by: { $0.expiryBlocksThreshold < $1.expiryBlocksThreshold }) {
            if blocksUntilExpiry >= entry.expiryBlocksThreshold {
                applicablePpm = entry.ppm
            } else {
                break
            }
        }
        return applicablePpm
    }

    /// Check if refresh is free for the given expiry
    /// - Parameter blocksUntilExpiry: Number of blocks until VTXO expiry
    /// - Returns: True if the refresh fee is zero
    public func isFreeRefresh(blocksUntilExpiry: Int) -> Bool {
        return baseFeeSat == 0 && getPpm(blocksUntilExpiry: blocksUntilExpiry) == 0
    }

    /// The size of the free refresh window: refreshing is free while a VTXO
    /// is fewer than this many blocks away from expiry. Returns `Int.max`
    /// when refreshes are always free and `nil` when they never are.
    public var freeRefreshBlocks: Int? {
        guard baseFeeSat == 0 else { return nil }
        let sorted = ppmExpiryTable.sorted { $0.expiryBlocksThreshold < $1.expiryBlocksThreshold }
        for entry in sorted where entry.ppm > 0 {
            return entry.expiryBlocksThreshold > 0 ? entry.expiryBlocksThreshold : nil
        }
        return .max
    }
}

/// Fee structure for receiving Lightning payments
public struct LightningReceiveFeeStructure: Codable, Sendable, Equatable {
    public let baseFeeSat: Int
    public let ppm: Int

    enum CodingKeys: String, CodingKey {
        case baseFeeSat = "base_fee_sat"
        case ppm
    }

    public init(baseFeeSat: Int, ppm: Int) {
        self.baseFeeSat = baseFeeSat
        self.ppm = ppm
    }
}

/// Fee structure for sending Lightning payments
public struct LightningSendFeeStructure: Codable, Sendable, Equatable {
    public let minFeeSat: Int
    public let baseFeeSat: Int
    public let ppmExpiryTable: [PpmExpiryEntry]

    enum CodingKeys: String, CodingKey {
        case minFeeSat = "min_fee_sat"
        case baseFeeSat = "base_fee_sat"
        case ppmExpiryTable = "ppm_expiry_table"
    }

    public init(minFeeSat: Int, baseFeeSat: Int, ppmExpiryTable: [PpmExpiryEntry]) {
        self.minFeeSat = minFeeSat
        self.baseFeeSat = baseFeeSat
        self.ppmExpiryTable = ppmExpiryTable
    }
}

/// Complete fee schedule from the Ark server
public struct FeeSchedule: Codable, Sendable, Equatable {
    public let board: BoardFeeStructure
    public let offboard: OffboardFeeStructure
    public let refresh: RefreshFeeStructure
    public let lightningReceive: LightningReceiveFeeStructure
    public let lightningSend: LightningSendFeeStructure

    enum CodingKeys: String, CodingKey {
        case board
        case offboard
        case refresh
        case lightningReceive = "lightning_receive"
        case lightningSend = "lightning_send"
    }

    public init(board: BoardFeeStructure, offboard: OffboardFeeStructure, refresh: RefreshFeeStructure, lightningReceive: LightningReceiveFeeStructure, lightningSend: LightningSendFeeStructure) {
        self.board = board
        self.offboard = offboard
        self.refresh = refresh
        self.lightningReceive = lightningReceive
        self.lightningSend = lightningSend
    }

    /// Check if refresh is free for the given expiry
    public func isFreeRefresh(blocksUntilExpiry: Int) -> Bool {
        return refresh.isFreeRefresh(blocksUntilExpiry: blocksUntilExpiry)
    }
}
