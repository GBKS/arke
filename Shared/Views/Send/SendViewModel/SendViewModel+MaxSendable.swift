//
//  SendViewModel+MaxSendable.swift
//  Arké
//
//  Created by Assistant on 5/16/26.
//
//  Max sendable amount calculation with iterative fee estimation
//

import SwiftUI
import ArkeUI
import Bark
import OSLog

extension SendViewModel {
    
    // MARK: - Max Sendable Calculation
    
    /// Calculates the maximum sendable amount for the selected destination, accounting for fees
    /// Uses iterative fee estimation to converge on the exact amount that can be sent
    /// Sets the isSendingMax flag to enable retry logic for Lightning payments
    /// and remembers the offered amount in `sendMaxAmount`
    /// - Returns: Maximum sendable amount in satoshis, or nil if calculation fails
    func calculateMaxSendable() async -> Int? {
        let offered = await calculateMaxSendableAmount()
        sendMaxAmount = offered
        return offered
    }

    private func calculateMaxSendableAmount() async -> Int? {
        guard let destination = selectedDestination else {
            logger.error("No destination selected")
            return nil
        }
        
        // Set flag to indicate this is a "send max" operation
        // This enables retry logic for Lightning payments with dynamic routing fees
        isSendingMax = true
        
        let balanceSource = selectedSource ?? PaymentDestinationSelector.balanceSource(for: destination)

        guard let initialBalance = PaymentDestinationSelector.availableBalance(
            source: balanceSource,
            context: paymentContext
        ) else {
            logger.error("No balance available for destination")
            return nil
        }
        
        logger.info("Calculating max sendable for \(destination.format.rawValue)")
        logger.debug("   Initial balance: \(initialBalance) sats")
        logger.debug("   Balance source: \(balanceSource.displayName)")
        
        // Route to appropriate calculation method based on destination format
        switch destination.format {
        case .ark:
            return await calculateMaxSendableArk(balance: initialBalance)
            
        case .lightning, .lightningInvoice, .lnurl, .bolt12:
            return await calculateMaxSendableLightning(
                destination: destination,
                balance: initialBalance
            )
            
        case .bitcoin, .silentPayments:
            return await calculateMaxSendableOnchain(
                destination: destination,
                balance: initialBalance,
                balanceSource: balanceSource
            )
            
        case .bip353, .bip21:
            // These should be resolved before reaching this point
            logger.warning("Wrapper format reached calculateMaxSendable")
            return nil
        }
    }
    
    // MARK: - Ark Max Sendable
    
    /// Calculate max sendable for Ark-to-Ark payments (no fees)
    private func calculateMaxSendableArk(balance: Int) async -> Int {
        logger.info("Ark-to-Ark: No fees, returning full balance")
        return balance
    }
    
    // MARK: - Lightning Max Sendable
    
    /// Calculate max sendable for Lightning payments with iterative fee estimation
    private func calculateMaxSendableLightning(destination: PaymentDestination, balance: Int) async -> Int? {
        logger.info("Lightning: Starting iterative fee estimation")
        
        var currentAmount = balance
        var previousGross = 0
        // The largest amount whose gross fitted the balance; only that is
        // ever offered (review F6, 2026-10-28: the loop used to hand back
        // its last probe even when that probe did not fit)
        var lastFitting: Int?

        // Iterate up to 5 times to converge on the correct amount
        for iteration in 1...5 {
            logger.debug("   Iteration \(iteration): Testing amount \(currentAmount) sats")
            
            do {
                let feeEstimate = try await walletManager.estimateLightningSendFee(
                    amountSats: UInt64(currentAmount)
                )
                
                let grossAmount = Int(feeEstimate.grossAmountSats)
                let fee = Int(feeEstimate.feeSats)
                let netAmount = Int(feeEstimate.netAmountSats)
                logger.debug("   → Fee estimate details:")
                logger.debug("      grossAmountSats: \(grossAmount)")
                logger.debug("      feeSats: \(fee)")
                logger.debug("      netAmountSats: \(netAmount)")
                logger.debug("      vtxosSpent count: \(feeEstimate.vtxosSpent.count)")
                if !feeEstimate.vtxosSpent.isEmpty {
                    logger.debug("      vtxosSpent IDs: \(feeEstimate.vtxosSpent.joined(separator: ", "))")
                }
                
                // Check if gross amount fits in balance
                if grossAmount <= balance {
                    lastFitting = max(lastFitting ?? 0, currentAmount)
                    // Check if we've converged (gross didn't change)
                    if grossAmount == previousGross && iteration > 1 {
                        logger.info("Lightning: Converged after \(iteration) iterations")
                        logger.debug("   Final amount: \(currentAmount) sats, Fee: \(fee) sats, Gross: \(grossAmount) sats")
                        return currentAmount
                    }
                    
                    // Try to increase amount since we have room
                    previousGross = grossAmount
                    let remainingBalance = balance - grossAmount
                    if remainingBalance > 0 {
                        currentAmount = currentAmount + remainingBalance
                    } else {
                        // Perfect fit
                        return currentAmount
                    }
                } else {
                    // Gross exceeds balance, reduce amount
                    previousGross = grossAmount
                    let excess = grossAmount - balance
                    currentAmount = currentAmount - excess
                    
                    // Sanity check: ensure amount is positive
                    if currentAmount <= 0 {
                        logger.error("Lightning: Cannot send - fee exceeds balance")
                        return nil
                    }
                }
                
            } catch {
                logger.error("Lightning: Fee estimation failed: \(error)")
                // Fall back to conservative estimate (subtract 1% or 100 sats minimum)
                let conservativeFee = max(100, balance / 100)
                logger.debug("   Using conservative fee estimate: \(conservativeFee) sats")
                return balance - conservativeFee
            }
        }
        
        // After 5 iterations, offer the largest amount that fitted (nil if
        // none did), never the last probe, which may not fit (release
        // review 2026-11-04; the offboard loop already did this)
        logger.info("Lightning: Completed 5 iterations, final amount: \(lastFitting?.description ?? "none") sats")
        return lastFitting
    }
    
    // MARK: - Onchain Max Sendable
    
    /// Calculate max sendable for onchain payments
    private func calculateMaxSendableOnchain(
        destination: PaymentDestination,
        balance: Int,
        balanceSource: PaymentDestinationSelector.BalanceSource
    ) async -> Int? {
        
        if balanceSource == .bitcoin {
            // Use BDK transaction reader to calculate exact max sendable amount
            // This builds an actual drain transaction to determine precise fees
            logger.info("Onchain (BDK): Calculating exact max sendable with BDK")

            // Show a number at once: bark's balance minus the rough placeholder
            // fee, replaced by the exact drain amount when the shadow wallet
            // answers (its sync took ~5 s on the mainnet phone, 2026-10-27).
            // The fee row says "estimating" meanwhile and the gate keeps Send
            // disabled until the exact quote lands.
            let approximateFee = PaymentDestinationSelector.estimateOnchainFee(
                for: destination,
                amount: balance,
                feeRate: onchainFeeRates.rate(for: selectedFeePriority)
            )
            let approximateMax = balance - approximateFee
            if approximateMax > 0 {
                amount = "\(approximateMax)"
                logger.debug("   Showing approximate send-all \(approximateMax) sats while the drain is computed")
            }

            do {
                let feeRate = onchainFeeRates.rate(for: selectedFeePriority)
                
                // Use BDK transaction reader to calculate exact max sendable
                let result = try await walletManager.calculateOnchainMaxSendable(
                    address: destination.address,
                    feeRateSatPerVb: feeRate
                )
                
                let drainAmount = Int(result.sendAmount)
                let fee = Int(result.fee)

                // The shadow wallet's coins are not bark's coins (it finds
                // some bark has not revealed, misses locks bark knows); the
                // amount offered must fit the balance bark spends from
                let maxAmount = OnchainSendAll.cappedAmount(
                    drainAmountSats: drainAmount,
                    drainFeeSats: fee,
                    barkSpendableSats: balance
                )

                logger.info("Onchain (BDK): Exact calculation complete")
                logger.debug("   Drain amount: \(drainAmount) sats, fee: \(fee) sats, bark spendable: \(balance) sats")

                guard var offered = maxAmount else { return nil }
                guard offered < drainAmount else { return offered }

                // Capped, so no longer a drain: re-quote as a recipient amount
                // (change output, larger fee) until amount plus fee fits
                // bark's balance, which is exactly what the Send gate will
                // check. The shadow wallet's coin selection is not
                // deterministic, so the fee can swing between passes (the
                // simulator left 2,887 sats behind on 2026-10-27); keep the
                // largest amount that fitted. Each pass is one sync.
                logger.info("Onchain (BDK): send-all capped at \(offered) sats to fit bark's spendable balance; re-quoting")
                var best: Int?
                var seen: Set<Int> = []
                for _ in 0..<4 {
                    guard seen.insert(offered).inserted else { break }
                    let quote = try await walletManager.estimateOnchainFees(
                        address: destination.address,
                        amountSats: UInt64(offered),
                        feeRates: onchainFeeRates
                    )
                    guard case .fee(let requoted)? = quote[selectedFeePriority] else {
                        logger.warning("Onchain (BDK): capped amount \(offered) is unfundable at the selected tier")
                        break
                    }
                    let requotedFee = Int(clamping: requoted)
                    guard let refit = OnchainSendAll.refit(
                        amountSats: offered,
                        requotedFeeSats: requotedFee,
                        barkSpendableSats: balance
                    ) else {
                        break
                    }
                    if refit == offered {
                        // Fits; remember it and probe whether the fee at this
                        // amount leaves room for more
                        best = max(best ?? 0, offered)
                        let roomier = balance - requotedFee
                        if roomier <= offered { break }
                        logger.debug("   Fee \(requotedFee) at \(offered) leaves room; probing \(roomier)")
                        offered = roomier
                    } else {
                        logger.debug("   Re-quoted fee \(requotedFee) sats; send-all shrinks \(offered) → \(refit)")
                        offered = refit
                    }
                }
                if let best {
                    logger.info("Onchain (BDK): send-all offers \(best) sats")
                } else {
                    logger.warning("Onchain (BDK): no capped amount fitted after re-quoting; leaving the cap to the gate")
                }
                return best ?? offered
                
            } catch {
                logger.error("Onchain (BDK): Calculation failed: \(error)")
                // Fallback to conservative estimate
                let feeRate = onchainFeeRates.rate(for: selectedFeePriority)
                let estimatedFee = PaymentDestinationSelector.estimateOnchainFee(
                    for: destination,
                    amount: balance,
                    feeRate: feeRate
                )
                let maxAmount = balance - estimatedFee
                logger.debug("   Using conservative fallback: \(maxAmount) sats (fee: \(estimatedFee) sats)")
                return maxAmount > 0 ? maxAmount : nil
            }
        }
        
        // Ark balance to onchain (offboarding)
        logger.info("Offboarding: Starting iterative fee estimation")
        
        var currentAmount = balance
        var previousGross = 0
        // The largest amount whose gross fitted the balance; only that is
        // ever offered (review F6, 2026-10-28: the loop used to hand back
        // its last probe even when that probe did not fit)
        var lastFitting: Int?

        // Iterate up to 5 times to converge on the correct amount
        for iteration in 1...5 {
            logger.debug("   Iteration \(iteration): Testing amount \(currentAmount) sats")
            
            do {
                let feeEstimate = try await walletManager.estimateSendToOnchainFee(
                    address: destination.address,
                    amountSats: UInt64(currentAmount)
                )
                
                let grossAmount = Int(feeEstimate.grossAmountSats)
                let fee = Int(feeEstimate.feeSats)
                logger.debug("   → Fee: \(fee) sats, Gross: \(grossAmount) sats")
                
                // Check if gross amount fits in balance
                if grossAmount <= balance {
                    lastFitting = max(lastFitting ?? 0, currentAmount)
                    // Check if we've converged (gross didn't change)
                    if grossAmount == previousGross && iteration > 1 {
                        logger.info("Offboarding: Converged after \(iteration) iterations")
                        logger.debug("   Final amount: \(currentAmount) sats, Fee: \(fee) sats, Gross: \(grossAmount) sats")
                        return currentAmount
                    }
                    
                    // Try to increase amount since we have room
                    previousGross = grossAmount
                    let remainingBalance = balance - grossAmount
                    if remainingBalance > 0 {
                        currentAmount = currentAmount + remainingBalance
                    } else {
                        // Perfect fit
                        return currentAmount
                    }
                } else {
                    // Gross exceeds balance, reduce amount
                    previousGross = grossAmount
                    let excess = grossAmount - balance
                    currentAmount = currentAmount - excess
                    
                    // Sanity check: ensure amount is positive
                    if currentAmount <= 0 {
                        logger.error("Offboarding: Cannot send - fee exceeds balance")
                        return nil
                    }
                }
                
            } catch {
                // No guessed fee: the row shows "unavailable" and the gate
                // blocks the Payments source until bark can price it
                logger.error("Offboarding: Fee estimation failed: \(error)")
                return nil
            }
        }
        
        // After 5 iterations, offer the largest amount that fitted (nil if none did)
        logger.info("Offboarding: Completed 5 iterations, final amount: \(lastFitting?.description ?? "none") sats")
        return lastFitting
    }
}
