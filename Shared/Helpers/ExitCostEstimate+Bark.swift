//
//  ExitCostEstimate+Bark.swift
//  Arké
//
//  Maps bark's EmergencyExitFeeEstimate into the Bark-free ArkéUI model the
//  exit start screen renders. The affordability decision lives in the model
//  (ArkéUI), the bark types stop here.
//

import Foundation
import Bark
import ArkeUI

extension ExitCostEstimate {
    /// bark's estimate paired with the confirmed onchain balance it has to
    /// be paid from. `estimate.fundable` is deprecated upstream (bark 0.8.0
    /// dropped it; the binding fills it for compatibility) and is
    /// deliberately not read: `canAfford` compares `exitBroadcastFeeSats`,
    /// margin included, against `confirmedOnchainBalanceSats`.
    nonisolated init(bark estimate: EmergencyExitFeeEstimate, confirmedOnchainBalanceSats: UInt64) {
        self.init(
            broadcastFeeSats: estimate.exitBroadcastFeeSats,
            claimFeeSats: estimate.claimFeeSats,
            feeRateSatPerVb: estimate.feeRateSatPerVb,
            transactionsToBroadcast: Int(clamping: estimate.txsToBroadcast),
            confirmedOnchainBalanceSats: confirmedOnchainBalanceSats
        )
    }
}
