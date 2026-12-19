//
//  SendViewModel+ComputedProperties.swift
//  Ark wallet prototype
//
//  Created by Assistant on 12/8/25.
//
//  Computed properties that derive state from core properties.
//  These are UI-facing helpers for displaying balances, fees, and state.
//

import SwiftUI
import ArkeUI
import Bark

extension SendViewModel {
    
    // MARK: - Amount Limits
    
    /// Returns the minimum send amount based on the destination format
    /// - For onchain (Bitcoin): 546 sats (dust limit)
    /// - For Ark: 1000 sats (placeholder - adjust based on actual requirements)
    /// - For Lightning: 1 sat (no meaningful minimum for Lightning)
    var minimumSendAmount: Int {
        guard let destination = selectedDestination else {
            // No destination selected, use conservative default
            return 0
        }
        
        switch destination.format {
        case .bitcoin, .silentPayments:
            // Bitcoin dust limit
            return 546
        case .ark:
            // Ark minimum (placeholder - adjust based on actual requirements)
            return 0
        case .lightning, .lightningInvoice, .lnurl, .bolt12:
            // Lightning has effectively no minimum
            return 0
        case .bip353, .bip21:
            // These are wrappers, default to conservative value
            return 0
        }
    }
    
    // MARK: - Network & Context
    
    /// The wallet's network configuration, used for address validation and
    /// destination compatibility.
    ///
    /// This is the wallet's own config, not a preset rebuilt from `arkInfo`:
    /// the config carries the Ark server as well as the chain, and a preset
    /// lookup by chain would silently swap a custom server for Second's
    /// (Features/Ark_Server_Selection.md §4.7). The previous arkInfo mapping
    /// also never matched on mainnet, where bark reports `"bitcoin"`.
    var currentNetworkConfig: NetworkConfig {
        walletManager.networkConfig ?? .signet
    }
    
    /// Creates payment context for destination selection with real Lightning fee estimation
    var paymentContext: PaymentDestinationSelector.PaymentContext {
        PaymentDestinationSelector.PaymentContext(
            arkBalance: walletManager.arkBalance?.spendableSat,
            bitcoinBalance: walletManager.onchainBalance?.spendableSat,
            networkConfig: currentNetworkConfig,
            userPreferences: .default,
            arkServerConnected: walletManager.isArkServerReachable,
            hasLightningCapability: true, // Ark servers always provide Lightning routing
            walletManager: walletManager,
            arkReachability: walletManager.arkReachability
        )
    }
    
    // MARK: - Amount State
    
    /// Checks if the amount is locked (e.g., Lightning invoice with embedded amount)
    var isAmountLocked: Bool {
        guard let paymentRequest = currentPaymentRequest else { return false }
        guard let destination = selectedDestination else { return false }
        return destination.format == .lightningInvoice && paymentRequest.amount != nil
    }
    
    /// Reason why amount is locked
    var lockedAmountReason: String? {
        guard isAmountLocked else { return nil }
        return "set by Lightning invoice"
    }
    
    // MARK: - Funding Source

    /// The balance the selected destination is paid from: the explicit
    /// choice, else the destination's default; nil without a destination
    var selectedSource: PaymentDestinationSelector.BalanceSource? {
        guard let destination = selectedDestination else { return nil }
        return selectedBalanceSource ?? PaymentDestinationSelector.balanceSource(for: destination)
    }

    /// The selected row as the pickers see it
    var selectedChoice: PaymentDestinationSelector.Choice? {
        get {
            guard let destination = selectedDestination, let source = selectedSource else { return nil }
            return PaymentDestinationSelector.Choice(destinationId: destination.id, source: source)
        }
        set {
            guard let choice = newValue else { return }
            if let ranked = rankedDestinations.first(where: { $0.choice == choice }) {
                select(ranked)
            } else if let ranked = rankedDestinations.first(where: { $0.destination.id == choice.destinationId }) {
                // The source is not ranked for this destination; keep the destination, default source
                selectedDestination = ranked.destination
                selectedBalanceSource = nil
                updateOnchainFeeEstimate()
            }
        }
    }

    /// Selects a ranked row: destination and the balance it pays from. The
    /// fee for the new source is quoted at once so the row and the gate
    /// never show the other source's number.
    func select(_ ranked: PaymentDestinationSelector.RankedDestination) {
        let sourceChanged = selectedChoice != ranked.choice
        selectedDestination = ranked.destination
        selectedBalanceSource = ranked.balanceSource
        if sourceChanged {
            updateOnchainFeeEstimate()
        }
    }

    /// Returns the maximum spendable amount based on the selected destination and source
    var maxSpendableAmount: Int {
        guard let source = selectedSource else {
            // No destination selected, show total balance
            return walletManager.totalBalance?.totalSpendableSat ?? 0
        }

        return PaymentDestinationSelector.availableBalance(source: source, context: paymentContext) ?? 0
    }

    /// Whether `maxSpendableAmount` is a read figure rather than the zero
    /// that stands in for "not loaded yet"
    var isSpendableBalanceKnown: Bool {
        guard let source = selectedSource else {
            return walletManager.totalBalance != nil
        }
        return PaymentDestinationSelector.availableBalance(source: source, context: paymentContext) != nil
    }

    /// Returns the appropriate balance text based on the selected destination
    var availableBalanceText: String {
        guard let balanceSource = selectedSource else {
            let formattedBalance = BitcoinFormatter.shared.formatAmount(walletManager.totalBalance?.totalSpendableSat ?? 0)
            return "Total balance: \(formattedBalance)"
        }

        let balance = maxSpendableAmount
        let formattedBalance = BitcoinFormatter.shared.formatAmount(balance)

        return "\(balanceSource.displayName): \(formattedBalance)"
    }

    /// Returns the balance source name based on the selected destination
    var availableBalanceName: String {
        guard let balanceSource = selectedSource else {
            return "Total balance"
        }

        return balanceSource.displayName
    }
    
    /// Returns the formatted balance amount based on the selected destination
    var availableBalanceAmount: String {
        let balance = maxSpendableAmount
        return BitcoinFormatter.shared.formatAmount(balance)
    }
    
    // MARK: - Fee Information

    /// What the fee row shows for the selected destination. Onchain
    /// destinations distinguish a priced fee from the size-based placeholder
    /// and from an open request; the other formats show a fee or nothing.
    var feeDisplayState: FeeDisplayState {
        guard let destination = selectedDestination else {
            return .unavailable
        }

        // Payments-funded onchain send: bark's estimate for exactly this
        // address and amount, "estimating" while the request is open,
        // otherwise unavailable (which blocks Send, DECIDED 2026-10-27)
        if isPaymentsOnchainSend {
            if let fee = currentOffboardFee(amountSats: offboardEstimateAmount) {
                return .value(fee)
            }
            return isEstimatingOffboardFee ? .estimating : .unavailable
        }

        if isSavingsOnchainSend {
            // The fee row is where fee problems are shown; the ceiling is the
            // one blocker no other control carries
            if fastTierAtMainnetCeiling {
                return .unreliable
            }
            let roughFee = PaymentDestinationSelector.estimateOnchainFee(
                for: destination,
                amount: Int(amount),
                feeRate: onchainFeeRates.rate(for: selectedFeePriority)
            )
            return OnchainFeeQuote.displayState(
                quote: onchainFeeQuote,
                address: destination.address,
                amountSats: Int(amount),
                rates: onchainFeeRates,
                priority: selectedFeePriority,
                isEstimating: isEstimatingOnchainFee,
                roughFee: roughFee
            )
        }

        // Lightning: the cached estimate, "estimating" while the request is
        // open, otherwise unavailable; never a stale ranked fee and never
        // the static constant the ranker used to hide a failed estimate behind
        if isLightningDestination {
            // The cache counts only for the amount it was made for
            if let cached = cachedLightningFee,
               cachedLightningFeeAmount == lightningEstimateAmount {
                return .value(cached)
            }
            return isEstimatingLightningFee ? .estimating : .unavailable
        }
        // Ark: the cached estimate or nothing
        if isArkDestination {
            return cachedArkFee.map(FeeDisplayState.value) ?? .unavailable
        }

        // For other destinations, use the ranked fee estimate
        let ranked = rankedDestinations.first { $0.destination.id == destination.id }
        return ranked?.estimatedFee.map(FeeDisplayState.value) ?? .unavailable
    }

    /// The amount an offboard fee is estimated for: the amount as entered
    /// (pre-filled from the request when it carries one), else the
    /// request's amount. Request, cache and row all use this one key.
    var offboardEstimateAmount: Int? {
        Int(amount) ?? currentPaymentRequest?.amount
    }

    /// bark's offboard fee when it was priced for the selected address and
    /// this amount; nil otherwise
    func currentOffboardFee(amountSats: Int?) -> Int? {
        guard let destination = selectedDestination, let amountSats,
              let fee = cachedOffboardFee,
              cachedOffboardFeeAmount == amountSats,
              cachedOffboardFeeAddress == destination.address else {
            return nil
        }
        return fee
    }

    /// The onchain quote when it covers the selected destination, this
    /// amount and the current rates; nil otherwise, so views never see a
    /// quote for other inputs
    func currentOnchainFeeQuote(amountSats: Int?) -> OnchainFeeQuote? {
        guard let destination = selectedDestination, isSavingsOnchainSend,
              let amountSats,
              let quote = onchainFeeQuote,
              quote.matches(address: destination.address, amountSats: amountSats, rates: onchainFeeRates) else {
            return nil
        }
        return quote
    }

    /// The quote for the amount as entered, for the speed sheet
    var currentOnchainFeeQuote: OnchainFeeQuote? {
        currentOnchainFeeQuote(amountSats: Int(amount))
    }

    /// BDK's exact fee at the selected tier for the selected onchain
    /// destination and this amount, or nil when no current quote covers
    /// them. The pre-send balance check prefers this over the ranker's
    /// rough medium-tier placeholder.
    func exactOnchainFee(amountSats: Int) -> Int? {
        currentOnchainFeeQuote(amountSats: amountSats)?.fee(for: selectedFeePriority)
    }
    
    // MARK: - Destination State
    
    /// Returns the number of viable payment destinations
    var viableDestinationCount: Int {
        rankedDestinations.filter { $0.viable }.count
    }

    /// Every row is blocked for a reason no amount can lift; the form hides
    /// amount and fee entry (`PaymentDestinationSelector.nothingPayable`)
    var nothingPayable: Bool {
        PaymentDestinationSelector.nothingPayable(rankedDestinations)
    }
    
    /// Returns whether multiple viable destinations are available
    var hasMultipleViableDestinations: Bool {
        viableDestinationCount > 1
    }
    
    /// Returns whether the selected destination is an on-chain format (paid from either balance)
    var isOnchainDestination: Bool {
        guard let destination = selectedDestination else { return false }
        return destination.format == .bitcoin || destination.format == .silentPayments
    }

    /// An onchain destination paid from Savings: BDK quote per tier, speed
    /// sheet, mainnet ceiling check
    var isSavingsOnchainSend: Bool {
        isOnchainDestination && selectedSource == .bitcoin
    }

    /// An onchain destination paid from Payments through bark's offboard:
    /// one server-priced fee, no speed choice
    var isPaymentsOnchainSend: Bool {
        isOnchainDestination && selectedSource == .arkToOnchain
    }
    
    /// Returns whether the selected destination is a Lightning-based format
    var isLightningDestination: Bool {
        guard let destination = selectedDestination else { return false }
        return destination.format == .lightning || destination.format == .lightningInvoice || destination.format == .lnurl || destination.format == .bolt12
    }
    
    /// Returns whether the selected destination is an Ark format
    var isArkDestination: Bool {
        guard let destination = selectedDestination else { return false }
        return destination.format == .ark
    }
    
    /// Why Send is disabled right now, nil when it may be tapped. The one
    /// gate for all three flows; see `SendBlocker`.
    var sendBlocker: SendBlocker? {
        SendBlocker.evaluate(
            amountSats: Int(amount),
            isAmountLocked: isAmountLocked,
            minimumSendAmount: minimumSendAmount,
            availableSats: maxSpendableAmount,
            feeState: feeDisplayState,
            isOnchain: isSavingsOnchainSend,
            fastTierAtMainnetCeiling: fastTierAtMainnetCeiling,
            requiresPricedFee: isPaymentsOnchainSend
        )
    }

    /// The live fast rate equals the mainnet sanity ceiling: a poisoned or
    /// broken estimator (`Features/Mainnet_Fee_Rate_Ceiling.md` §2); the
    /// clamp warning in `FeeRateService` fires on the same condition. Only
    /// mainnet: the signet cap is hit routinely under fee spam and is a
    /// different constant. Reads the same predicate the cap itself uses
    /// (`WalletManager.isMainnet`), so gate and cap cannot disagree about
    /// which network this is (review F5, 2026-10-27).
    var fastTierAtMainnetCeiling: Bool {
        walletManager.isMainnet && onchainFeeRates.fast == FeeRateService.mainnetMaxRateSatPerVb
    }

    /// The amount a Lightning fee estimate is made for: the amount as
    /// entered, else the request's embedded amount (the same precedence as
    /// `offboardEstimateAmount`, the re-rank and the send gate)
    var lightningEstimateAmount: Int? {
        Int(amount) ?? currentPaymentRequest?.amount
    }

    /// Returns whether to show the fee disclosure indicator: an onchain
    /// destination whose tiers differ in rate. When every tier is priced
    /// the same there is nothing to choose, so the row does not pretend
    /// (DECIDED 2026-10-27).
    var shouldShowFeeDisclosure: Bool {
        isSavingsOnchainSend && FeeTierGroup.groups(from: onchainFeeRates).count > 1
    }
    
    // MARK: - Balance Loading State
    
    /// Whether balance data has been loaded from the wallet
    /// Returns false if balances are still loading or unavailable
    var hasBalanceLoaded: Bool {
        walletManager.arkBalance != nil && walletManager.onchainBalance != nil
    }
}
