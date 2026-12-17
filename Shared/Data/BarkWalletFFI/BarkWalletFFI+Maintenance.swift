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

    /// Under `.delegated` the result is the round state id of the submitted
    /// next-round refresh; under self-signed it is the status the round
    /// ended in (bark 0.9.2 typed result, `MaintenanceRefresh`).
    func maintenanceRefresh() async throws -> MaintenanceRefresh? {
        // Perform maintenance refresh

        if isPreview {
            return nil
        }

        guard let wallet = wallet else {
            throw BarkWalletFFIError.walletNotInitialized
        }

        Self.logger.debug("Performing maintenance refresh via FFI...")

        do {
            let refresh = try await wallet.maintenanceRefresh()

            switch refresh {
            case .delegated(let roundStateId):
                Self.logger.info("Maintenance refresh submitted a delegated refresh, round state \(roundStateId)")
            case .selfSigned(let status):
                Self.logger.info("Maintenance refresh joined a round, status: \(String(describing: status))")
            case nil:
                Self.logger.info("Maintenance refresh completed (no refresh needed)")
            }

            return refresh
        } catch let error as Bark.Error {
            Self.logger.error("FFI Error during maintenance refresh: \(error)")
            throw BarkWalletFFIError.configurationError("Failed to perform maintenance refresh: \(error.localizedDescription)")
        } catch {
            Self.logger.error("Error during maintenance refresh: \(error)")
            throw error
        }
    }

}
