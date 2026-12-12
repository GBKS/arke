//
//  BarkWalletFFI+Maintenance.swift
//  Arke
//
//  Maintenance and refresh operations for wallet health
//  The strategy (bark 0.9.1 `Config.autoRefreshStrategy`, `.delegated` in
//  `makeConfig`) decides how a maintenance refresh is made; the former
//  `maintenanceDelegated` call was removed upstream with it.
//
//  Created by Christoph on 4/20/26.
//

import Foundation
import Bark
import OSLog

extension BarkWalletFFI {

    // MARK: - Maintenance Operations

    /// Under `.delegated` the string is the round state id of the submitted
    /// next-round refresh (under self-signed it would be the round status).
    func maintenanceRefresh() async throws -> String? {
        // Perform maintenance refresh

        if isPreview {
            return nil
        }

        guard let wallet = wallet else {
            throw BarkWalletFFIError.walletNotInitialized
        }

        Self.logger.debug("Performing maintenance refresh via FFI...")

        do {
            let roundId = try await wallet.maintenanceRefresh()

            if let roundId = roundId {
                Self.logger.info("Maintenance refresh initiated, round state: \(roundId)")
            } else {
                Self.logger.info("Maintenance refresh completed (no refresh needed)")
            }

            return roundId
        } catch let error as Bark.Error {
            Self.logger.error("FFI Error during maintenance refresh: \(error)")
            throw BarkWalletFFIError.configurationError("Failed to perform maintenance refresh: \(error.localizedDescription)")
        } catch {
            Self.logger.error("Error during maintenance refresh: \(error)")
            throw error
        }
    }

}
