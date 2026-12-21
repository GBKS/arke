//
//  BarkWalletFFI+Configuration.swift
//  Arke
//
//  Configuration and server information management
//  Provides access to wallet configuration, ASP server info, and network settings
//
//  Created by Christoph on 4/20/26.
//

import Foundation
import ArkeUI
import Bark
import os

extension BarkWalletFFI {
    
    // MARK: - Configuration & Server Info
    
    func getConfig() async throws -> ArkConfigModel {
        // Get wallet configuration
        
        if isPreview {
            // Return mock config
            return ArkConfigModel(
                serverAddress: "https://preview.asp.com",
                esploraAddress: "https://preview.esplora.com",
                bitcoindAddress: nil,
                bitcoindCookiefile: nil,
                bitcoindUser: nil,
                bitcoindPass: nil,
                network: "signet",
                vtxoRefreshExpiryThreshold: 144,
                vtxoExitMargin: 512,
                htlcRecvClaimDelta: 72,
                fallbackFeeRate: 10,
                roundTxRequiredConfirmations: 1,
                daemonSyncIntervalSecs: 60,
                offboardRequiredConfirmations: 1,
                daemonManualSync: false,
                lightningReceiveClaimRetries: 3
            )
        }
        
        // Ensure wallet is initialized
        guard let wallet = wallet else {
            throw BarkWalletFFIError.walletNotInitialized
        }
        
        Self.logger.debug("Fetching wallet config via FFI...")
        
        // Call FFI config method (doesn't throw)
        let ffiConfig = await wallet.config()
        
        printFullConfig()

        // Convert FFI Network enum to string.
        // `Config` no longer carries the network (Bark 0.11) — use the stored one.
        let networkString = Self.convertFFINetworkToString(self.ffiNetwork)
        
        // Convert FFI Config to ArkConfigModel (1:1 mapping of all fields)
        let configModel = ArkConfigModel(
            serverAddress: ffiConfig.serverAddress,
            esploraAddress: ffiConfig.esploraAddress,
            bitcoindAddress: ffiConfig.bitcoindAddress,
            bitcoindCookiefile: ffiConfig.bitcoindCookiefile,
            bitcoindUser: ffiConfig.bitcoindUser,
            bitcoindPass: ffiConfig.bitcoindPass,
            network: networkString,
            // FFI narrowed this to UInt16? in bark FFI 0.23; widen losslessly
            // so the app model (and its export format) stays UInt32?.
            vtxoRefreshExpiryThreshold: ffiConfig.vtxoRefreshExpiryThreshold.map { UInt32($0) },
            vtxoExitMargin: ffiConfig.vtxoExitMargin,
            htlcRecvClaimDelta: ffiConfig.htlcRecvClaimDelta,
            fallbackFeeRate: ffiConfig.fallbackFeeRate,
            roundTxRequiredConfirmations: ffiConfig.roundTxRequiredConfirmations,
            daemonSyncIntervalSecs: ffiConfig.daemonSyncIntervalSecs,
            offboardRequiredConfirmations: ffiConfig.offboardRequiredConfirmations,
            daemonManualSync: ffiConfig.daemonManualSync,
            lightningReceiveClaimRetries: ffiConfig.lightningReceiveClaimRetries
        )
        
        return configModel
    }
    
    // MARK: - Helpers
    
    /// Print the entire config object for debugging
    func printFullConfig() {
        let networkString = Self.convertFFINetworkToString(self.ffiNetwork)
        Self.logger.debug("Full Config Object: Server Address: \(self.config.serverAddress), Esplora Address: \(self.config.esploraAddress ?? "nil"), Bitcoind Address: \(self.config.bitcoindAddress ?? "nil"), Bitcoind Cookie File: \(self.config.bitcoindCookiefile ?? "nil"), Bitcoind User: \(self.config.bitcoindUser ?? "nil"), Bitcoind Pass: \(self.config.bitcoindPass != nil ? "[REDACTED]" : "nil"), Network: \(networkString), VTXO Refresh Expiry Threshold: \(self.config.vtxoRefreshExpiryThreshold.map { String($0) } ?? "nil"), VTXO Exit Margin: \(self.config.vtxoExitMargin.map { String($0) } ?? "nil"), HTLC Recv Claim Delta: \(self.config.htlcRecvClaimDelta.map { String($0) } ?? "nil"), Fallback Fee Rate: \(self.config.fallbackFeeRate.map { String($0) } ?? "nil"), Round Tx Required Confirmations: \(self.config.roundTxRequiredConfirmations.map { String($0) } ?? "nil")")
    }
    
    func getArkInfo() async throws -> ArkInfoModel {
        // Get ASP/Ark server information
        
        if isPreview {
            // Create a sample fee schedule for preview
            let sampleFeeSchedule = ArkeUI.FeeSchedule(
                board: BoardFeeStructure(minFeeSat: 0, baseFeeSat: 0, ppm: 0),
                offboard: OffboardFeeStructure(
                    baseFeeSat: 0,
                    fixedAdditionalVb: 212,
                    ppmExpiryTable: [
                        PpmExpiryEntry(expiryBlocksThreshold: 0, ppm: 2000),
                        PpmExpiryEntry(expiryBlocksThreshold: 1008, ppm: 4000),
                        PpmExpiryEntry(expiryBlocksThreshold: 2016, ppm: 5000)
                    ]
                ),
                refresh: RefreshFeeStructure(
                    baseFeeSat: 0,
                    ppmExpiryTable: [
                        PpmExpiryEntry(expiryBlocksThreshold: 0, ppm: 0),
                        PpmExpiryEntry(expiryBlocksThreshold: 288, ppm: 2000),
                        PpmExpiryEntry(expiryBlocksThreshold: 1008, ppm: 4000),
                        PpmExpiryEntry(expiryBlocksThreshold: 2016, ppm: 5000)
                    ]
                ),
                lightningReceive: LightningReceiveFeeStructure(baseFeeSat: 0, ppm: 0),
                lightningSend: LightningSendFeeStructure(
                    minFeeSat: 20,
                    baseFeeSat: 0,
                    ppmExpiryTable: [
                        PpmExpiryEntry(expiryBlocksThreshold: 0, ppm: 2000),
                        PpmExpiryEntry(expiryBlocksThreshold: 1008, ppm: 4000),
                        PpmExpiryEntry(expiryBlocksThreshold: 2016, ppm: 5000)
                    ]
                )
            )
            
            return ArkInfoModel(
                network: "signet",
                serverPubkey: "02preview0000000000000000000000000000000000000000000000000000000000",
                roundInterval: "30s",
                nbRoundNonces: 256,
                vtxoExitDelta: 512,
                vtxoExpiryDelta: 1024,
                htlcSendExpiryDelta: 72,
                htlcExpiryDelta: 144,
                maxVtxoAmount: 100000000,
                requiredBoardConfirmations: 6,
                maxUserInvoiceCltvDelta: 288,
                minBoardAmount: 10000,
                maxVtxoExitDepth: 10,
                lnReceiveAntiDosRequired: false,
                feeSchedule: sampleFeeSchedule
            )
        }
        
        // Ensure wallet is initialized
        guard let wallet = wallet else {
            throw BarkWalletFFIError.walletNotInitialized
        }
        
        Self.logger.debug("Fetching Ark server info via FFI...")
        
        // Call FFI arkInfo method
        guard let ffiArkInfo = await wallet.arkInfo() else {
            Self.logger.warning("Ark server info not available (not connected)")
            throw BarkWalletFFIError.configurationError("Ark server info not available. Wallet may not be connected to ASP.")
        }
        
        Self.logger.info("Ark server info retrieved")
        
        // Convert FFI ArkInfo to ArkInfoModel
        let networkString = Self.convertFFINetworkToString(ffiArkInfo.network)
        
        // Convert round interval from seconds to string format like "30s"
        let roundIntervalString = "\(ffiArkInfo.roundIntervalSecs)s"
        
        // NOTE: Some fields may not be available in older FFI ArkInfo versions
        // FFI ArkInfo provides all fields we need - 1:1 mapping
        
        // Log the FFI ArkInfo fields
        Self.logger.debug("FFI ArkInfo fields: roundIntervalSecs: \(ffiArkInfo.roundIntervalSecs), nbRoundNonces: \(ffiArkInfo.nbRoundNonces), vtxoExitDelta: \(ffiArkInfo.vtxoExitDelta), vtxoLifetime: \(ffiArkInfo.vtxoLifetime), htlcSendExpiryDelta: \(ffiArkInfo.htlcSendExpiryDelta), htlcExpiryDelta: \(ffiArkInfo.htlcExpiryDelta), maxVtxoAmountSats: \(ffiArkInfo.maxVtxoAmountSats.map { String($0) } ?? "nil"), requiredBoardConfirmations: \(ffiArkInfo.requiredBoardConfirmations), maxUserInvoiceCltvDelta: \(ffiArkInfo.maxUserInvoiceCltvDelta), minBoardAmountSats: \(ffiArkInfo.minBoardAmountSats), maxVtxoExitDepth: \(ffiArkInfo.maxVtxoExitDepth), lnReceiveAntiDosRequired: \(ffiArkInfo.lnReceiveAntiDosRequired), feeSchedule: \(String(describing: ffiArkInfo.feeSchedule))")

        let feeSchedule = ArkeUI.FeeSchedule(from: ffiArkInfo.feeSchedule)

        let arkInfoModel = ArkInfoModel(
            network: networkString,
            serverPubkey: ffiArkInfo.serverPubkey,
            roundInterval: roundIntervalString,
            nbRoundNonces: Int(ffiArkInfo.nbRoundNonces),
            vtxoExitDelta: Int(ffiArkInfo.vtxoExitDelta),
            // Sourced from vtxoLifetime: upstream renamed vtxo_expiry_delta to
            // vtxo_lifetime in bark 0.7.0; the FFI's vtxoExpiryDelta is a
            // deprecated alias. The app model keeps its field name (Codable
            // key is part of the metadata-export format).
            vtxoExpiryDelta: Int(ffiArkInfo.vtxoLifetime),
            htlcSendExpiryDelta: Int(ffiArkInfo.htlcSendExpiryDelta),
            htlcExpiryDelta: Int(ffiArkInfo.htlcExpiryDelta),
            maxVtxoAmount: ffiArkInfo.maxVtxoAmountSats.map { Int($0) },
            requiredBoardConfirmations: Int(ffiArkInfo.requiredBoardConfirmations),
            maxUserInvoiceCltvDelta: Int(ffiArkInfo.maxUserInvoiceCltvDelta),
            minBoardAmount: Int(ffiArkInfo.minBoardAmountSats),
            maxBoardAmount: ffiArkInfo.maxBoardAmountSats.map { Int($0) },
            maxVtxoExitDepth: ffiArkInfo.maxVtxoExitDepth,
            lnReceiveAntiDosRequired: ffiArkInfo.lnReceiveAntiDosRequired,
            feeSchedule: feeSchedule
        )
        
        Self.logger.info("ArkInfoModel constructed from FFI data, all fields mapped directly from FFI ArkInfo")
        
        return arkInfoModel
    }
    
    /// Convert FFI Network enum back to string
    private static func convertFFINetworkToString(_ network: Network) -> String {
        switch network {
        case .bitcoin:
            return "bitcoin"
        case .testnet:
            return "testnet"
        case .signet:
            return "signet"
        case .regtest:
            return "regtest"
        }
    }
    
    // MARK: - Network Configuration Updates

    /// Update the network configuration after wallet creation/import
    /// This ensures the wallet's networkConfig reflects the actual network being used.
    /// The derived `config` and `ffiNetwork` properties follow automatically.
    func updateNetworkConfig(_ newConfig: NetworkConfig) {
        Self.logger.info("Updating network configuration to: \(newConfig.name, privacy: .public)")
        self.networkConfig = newConfig
    }

    /// Build the FFI `Config` for a network configuration.
    /// Single source of truth for the Config fields - used by the derived
    /// `config` property and the creation/import paths.
    static func makeConfig(from networkConfig: NetworkConfig, serverAddressOverride: String? = nil) -> Config {
        Config(
            serverAddress: serverAddressOverride ?? networkConfig.arkServerBaseURL,
            // `serverAccessToken` left the Config in bark 0.9.1 (the server
            // stopped enforcing tokens); `NetworkConfig.arkServerAccessToken`
            // stays on the stored struct and is passed nowhere.
            esploraAddress: networkConfig.esploraBaseURL,
            bitcoindAddress: nil,  // Optional - not needed for basic wallet operations
            bitcoindCookiefile: nil,
            bitcoindUser: nil,
            bitcoindPass: nil,
            vtxoRefreshExpiryThreshold: nil,  // Use defaults (bark 0.9.1: 216 mainnet, 36 signet)
            // bark 0.9.2 exposes the planner's schedule knobs. nil keeps the
            // defaults the 0.29 migration verified the planner against:
            // margin 72 / 12, participation delta 144 / 6, grace 24 / 12
            // blocks (mainnet / other). DECIDED 2026-12-17,
            // Docs/Migrations/Bark-0.29.0-to-0.30.0/README.md.
            vtxoRefreshScheduleMargin: nil,
            vtxoRefreshParticipationDelta: nil,
            vtxoRefreshScheduleGrace: nil,
            vtxoExitMargin: nil,
            // How the daemon and `maintenance` refresh the VTXOs that must be
            // refreshed (bark 0.9.1). `.delegated`: submit a delegated refresh
            // for the next round and return; the default self-signed joins
            // the round and needs the app open until it ends, which a phone
            // rarely is. bark's own schedule of one delegated refresh per
            // VTXO runs under every strategy (DECIDED 2026-12-11,
            // Docs/Migrations/Bark-0.28.0-to-0.29.0/README.md §B4).
            autoRefreshStrategy: .delegated,
            // bark 0.9.0 defaults a mainnet board's lifetime to 432 blocks
            // (3 days), down from the server's full VTXO lifetime. bark caps
            // this value at the server's lifetime, so UInt16.max keeps the
            // pre-0.9.0 behaviour: every app defence against expiry is
            // foreground and a 3-day board deadline would make "board
            // Friday, reopen Tuesday" a loss (DECIDED 2026-11-20,
            // Docs/Migrations/Bark-0.27.0-to-0.28.0/README.md).
            boardLifetime: UInt16.max,
            htlcRecvClaimDelta: nil,
            fallbackFeeRate: defaultFallbackFeeRateSatPerVb,  // Keep fee estimation working when Esplora is down
            roundTxRequiredConfirmations: nil,  // Use default confirmations
            daemonSyncIntervalSecs: nil,  // Use default unified sync interval (v0.6.3+)
            offboardRequiredConfirmations: nil,  // Use default confirmations (v0.6.3+)
            daemonManualSync: nil,  // Use default (v0.6.3+)
            lightningReceiveClaimRetries: nil,  // Use default retries (v0.6.3+)
            userAgent: userAgent,  // e.g. "arke-ios/17" (v0.11+)
            vtxoKeyGapLimit: nil  // Use default (250, v0.24+; was hardcoded 50 pre-0.24)
        )
    }
}

// MARK: - Fee Schedule Mapping

extension ArkeUI.FeeSchedule {
    /// Map bark's typed fee schedule (v0.16+) onto the app's Bark-free
    /// presentation model.
    init(from ffi: Bark.FeeSchedule) {
        self.init(
            board: BoardFeeStructure(
                minFeeSat: Int(ffi.board.minFeeSats),
                baseFeeSat: Int(ffi.board.baseFeeSats),
                ppm: Int(ffi.board.ppm)
            ),
            offboard: OffboardFeeStructure(
                baseFeeSat: Int(ffi.offboard.baseFeeSats),
                fixedAdditionalVb: Int(ffi.offboard.fixedAdditionalVb),
                ppmExpiryTable: ffi.offboard.ppmExpiryTable.map { PpmExpiryEntry(from: $0) }
            ),
            refresh: RefreshFeeStructure(
                baseFeeSat: Int(ffi.refresh.baseFeeSats),
                ppmExpiryTable: ffi.refresh.ppmExpiryTable.map { PpmExpiryEntry(from: $0) }
            ),
            lightningReceive: LightningReceiveFeeStructure(
                baseFeeSat: Int(ffi.lightningReceive.baseFeeSats),
                ppm: Int(ffi.lightningReceive.ppm)
            ),
            lightningSend: LightningSendFeeStructure(
                minFeeSat: Int(ffi.lightningSend.minFeeSats),
                baseFeeSat: Int(ffi.lightningSend.baseFeeSats),
                ppmExpiryTable: ffi.lightningSend.ppmExpiryTable.map { PpmExpiryEntry(from: $0) }
            )
        )
    }
}

private extension PpmExpiryEntry {
    init(from ffi: Bark.PpmExpiryFeeEntry) {
        self.init(
            expiryBlocksThreshold: Int(ffi.expiryBlocksThreshold),
            ppm: Int(ffi.ppm)
        )
    }
}
