//
//  ManualSendView.swift
//  Arké
//
//  Created by Christoph on 11/18/25.
//

import SwiftUI
import ArkeUI

struct ManualSendView: View {
    // MARK: - Bindings
    @Binding var manualInput: String
    @Binding var recipientState: RecipientState
    @Binding var amount: String
    @Binding var showAddressFormatsPopover: Bool
    @Binding var selectedDestination: PaymentDestination?
    @Binding var showFeeSelectionSheet: Bool
    @Binding var selectedFeePriority: FeePriority
    
    // MARK: - Properties
    let maxSpendableAmount: Int
    let availableBalanceText: String
    let availableBalanceName: String
    let availableBalanceAmount: String
    let feeState: FeeDisplayState
    let isAmountLocked: Bool
    let lockedAmountReason: String?
    let minimumSendAmount: Int
    let paymentContext: PaymentDestinationSelector.PaymentContext
    let contactLookup: ((String) -> ContactModel?)?
    let shouldShowFeeDisclosure: Bool
    let onchainFeeRates: OnchainFeeRates
    let onchainFeeQuote: OnchainFeeQuote?
    
    // MARK: - Callbacks
    let onSend: () -> Void
    let onSwitchToQuickMode: ((PaymentRequest) -> Void)?
    let onCalculateMaxSendable: (() async -> Int?)?
    let onEstimateFee: (() async -> Void)?
    let onEstimateLightningFee: (() async -> Void)?
    let onEstimateArkFee: (() async -> Void)?

    /// Enables fiat entry on the amount field; nil keeps it bitcoin-only (desktop)
    var sendViewModel: SendViewModel? = nil
    
    // MARK: - State
    @FocusState private var isRecipientFieldFocused: Bool
    @FocusState private var isAmountFieldFocused: Bool
    @State private var resolvedPaymentRequest: PaymentRequest?
    @State private var originalBIP353Address: String?
    @State private var isAlternativesExpanded = false
    /// The selected row when no view model backs the view
    @State private var localSelectedChoice: PaymentDestinationSelector.Choice?
    @State private var resolutionTask: Task<Void, Never>?
    
    // MARK: - Computed Properties
    
    /// Determines if we're in confirmed mode (valid address)
    private var isConfirmed: Bool {
        switch recipientState {
        case .valid, .bip353Resolved:
            return true
        default:
            return false
        }
    }
    
    /// Determines if the Send button should be enabled
    private var canSend: Bool {
        guard isConfirmed else { return false }
        // guard let destination = selectedDestination else { return false }
        
        // If amount is locked (e.g., Lightning invoice), we don't need user input
        if isAmountLocked { return true }
        
        // Otherwise, we need a valid amount
        guard !amount.isEmpty, let amountValue = Int(amount) else { return false }
        
        // For Ark addresses, enforce minimum send amount
        if amountValue < minimumSendAmount {
            return false
        }

        // The shared gate: fee still estimating, speed or amount over the
        // balance, mainnet estimator at the ceiling (reason shown under the button)
        if sendViewModel?.sendBlocker != nil {
            return false
        }

        return true
    }
    
    // MARK: - BIP-353 Resolution Display Properties
    
    /// All rows: the view model's live ranking when it covers the current
    /// destination (one row per balance that can pay it), else the BIP-353
    /// resolution's destinations with static info
    private var allDisplayDestinations: [DisplayDestination] {
        if let sendViewModel, let destination = selectedDestination {
            let ranked = sendViewModel.rankedDestinations
            if ranked.contains(where: { $0.destination.id == destination.id }) {
                return ranked.map { DisplayDestination(ranked: $0, matchedContact: contactLookup?($0.destination.address)) }
            }
        }

        guard let paymentRequest = resolvedPaymentRequest else { return [] }

        // Note: This is a synchronous computed property, so we can't call async ranking here.
        // The destinations are displayed with static info; fees are calculated when selected
        return paymentRequest.destinations.map { destination in
            let balanceSource = PaymentDestinationSelector.balanceSource(for: destination)
            let availableBalance = PaymentDestinationSelector.availableBalance(for: destination, context: paymentContext)

            return DisplayDestination(
                destination: destination,
                estimatedFee: nil,  // Will be calculated async when user selects
                balanceSourceName: balanceSource.displayName,
                matchedContact: contactLookup?(destination.address),
                viable: true,  // Assume viable for display; will validate on selection
                viabilityReason: "Tap to select",
                availableBalance: availableBalance,
                balanceSource: balanceSource
            )
        }
    }

    /// The selected row, read from and written to the view model when there is one
    private var selectedChoice: Binding<PaymentDestinationSelector.Choice?> {
        Binding(
            get: { sendViewModel?.selectedChoice ?? localSelectedChoice },
            set: { newValue in
                if let sendViewModel {
                    sendViewModel.selectedChoice = newValue
                } else {
                    localSelectedChoice = newValue
                }
            }
        )
    }

    /// The primary destination to show
    private var primaryDisplayDestination: DisplayDestination? {
        // If user has selected a row, show that one
        if let selected = selectedChoice.wrappedValue,
           let display = allDisplayDestinations.first(where: { $0.choice == selected }) {
            return display
        }

        // Otherwise, show the first ranked destination
        return allDisplayDestinations.first
    }

    /// Alternative destinations to show when expanded
    private var alternativeDisplayDestinations: [DisplayDestination] {
        guard let primary = primaryDisplayDestination else { return [] }
        return allDisplayDestinations.filter { $0.choice != primary.choice }
    }

    /// A typed or pasted bitcoin address can be paid from Savings or
    /// Payments; the picker appears when the ranking offers both
    private var plainAddressHasSourceChoice: Bool {
        guard case .valid = recipientState, let destination = selectedDestination else { return false }
        return allDisplayDestinations.filter { $0.destination.id == destination.id }.count > 1
    }

    /// Every row the view model ranked for this recipient is blocked for a
    /// reason no amount can lift (an Ark address of another server, the
    /// server unreachable): the row is shown so it can say why, amount and
    /// fee entry go, and a caption takes the button's place (DECIDED
    /// 2026-11-04, `Features/Foreign_Server_Ark_Address.md` §10). Only the
    /// live ranking counts; the static BIP-353 fallback rows assume viable.
    private var nothingPayable: Bool {
        guard isConfirmed, let sendViewModel, let destination = selectedDestination,
              sendViewModel.rankedDestinations.contains(where: { $0.destination.id == destination.id }) else {
            return false
        }
        return sendViewModel.nothingPayable
    }
    
    var body: some View {
        VStack(spacing: 24) {
            // Recipient input section
            RecipientInputSection(
                input: $manualInput,
                state: $recipientState,
                destination: $selectedDestination,
                onShowAddressFormats: {
                    showAddressFormatsPopover = true
                },
                onPaymentRequestParsed: { paymentRequest in
                    handlePaymentRequestParsed(paymentRequest)
                },
                isRecipientFieldFocused: $isRecipientFieldFocused,
                rejectedInput: Binding(
                    get: { sendViewModel?.rejectedInput },
                    set: { sendViewModel?.rejectedInput = $0 }
                )
            )
            .padding(.top, 15)
            
            // Show original BIP-353 address when resolved
            /*
            if case .bip353Resolved(let originalAddress) = recipientState {
                Text(originalAddress)
                    .font(.title2)
                    .foregroundColor(.arkeSecondary)
            }
            */
            
            // Show resolved destinations for BIP-353
            if case .bip353Resolved = recipientState,
               let primaryDisplay = primaryDisplayDestination {
                SheetDestinationDisplayView(
                    primaryDisplayDestination: primaryDisplay,
                    alternativeDisplayDestinations: alternativeDisplayDestinations,
                    primaryDestinationLabel: L10n.labelAddress,
                    isSimpleAddress: false,
                    showMatchedContact: true,
                    formatNameOverride: originalBIP353Address,
                    selectedChoice: selectedChoice
                )
            } else if plainAddressHasSourceChoice || nothingPayable, let primaryDisplay = primaryDisplayDestination {
                // Bitcoin address: Savings or Payments, chosen here. Also the
                // one row of an address nothing can pay, so its reason shows
                SheetDestinationDisplayView(
                    primaryDisplayDestination: primaryDisplay,
                    alternativeDisplayDestinations: alternativeDisplayDestinations,
                    primaryDestinationLabel: L10n.labelAddress,
                    isSimpleAddress: true,
                    showMatchedContact: false,
                    formatNameOverride: nil,
                    selectedChoice: selectedChoice
                )
            }
                
            // Nothing payable: the row above carries the one reason; amount,
            // fee and button stay out (DECIDED 2026-11-04, plan §12)
            if !nothingPayable {
                // Amount section (shown in confirmed mode); bitcoin or fiat entry
                SendAmountInput(
                    viewModel: sendViewModel,
                    amount: $amount,
                    maxSpendableAmount: maxSpendableAmount,
                    availableBalanceText: availableBalanceText,
                    availableBalanceName: availableBalanceName,
                    availableBalanceAmount: availableBalanceAmount,
                    isAmountLocked: isAmountLocked,
                    lockedAmountReason: lockedAmountReason,
                    minimumSendAmount: minimumSendAmount,
                    onCalculateMaxSendable: onCalculateMaxSendable,
                    isAmountFieldFocused: $isAmountFieldFocused
                )

                FeeDisplayView(
                    state: feeState,
                    showDisclosure: shouldShowFeeDisclosure,
                    onTap: shouldShowFeeDisclosure ? {
                        showFeeSelectionSheet = true
                    } : nil
                )

                // Send button
                Button {
                    onSend()
                } label: {
                    Text(L10n.buttonSend)
                        .font(.title2)
                        .foregroundStyle(Color.Arke.gold4)
                        .padding(.horizontal, 40)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .tint(Color.Arke.gold)
                .frame(maxWidth: .infinity)
                .disabled(!canSend)
                .padding(.top, 16)
            }
        }
        .frame(maxWidth: 400)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(L10n.buttonDone) {
                    isRecipientFieldFocused = false
                    isAmountFieldFocused = false
                }
            }
        }
        .onChange(of: recipientState) { oldState, newState in
            handleRecipientStateChange(oldState: oldState, newState: newState)
        }
        .onChange(of: localSelectedChoice) { _, newChoice in
            // Without a view model, a pick from the alternatives sets the bound destination
            if sendViewModel == nil, let newChoice,
               let display = allDisplayDestinations.first(where: { $0.choice == newChoice }) {
                selectedDestination = display.destination
            }
        }
        .onChange(of: amount) { _, newValue in
            // Trigger debounced fee estimation when amount changes
            // Call even when empty to clear the cache
            Task {
                if let estimator = onEstimateFee {
                    await estimator()
                }
                if let lightningEstimator = onEstimateLightningFee {
                    await lightningEstimator()
                }
                if let arkEstimator = onEstimateArkFee {
                    await arkEstimator()
                }
            }
        }
        .onChange(of: selectedFeePriority) { _, _ in
            // Recalculate fee immediately when priority changes (onchain only)
            guard let estimator = onEstimateFee else { return }

            Task {
                await estimator()
            }
        }
        .onChange(of: showFeeSelectionSheet) { _, isShowing in
            // Refresh fee rates when the fee sheet opens so it never shows stale tiers
            guard isShowing, let estimator = onEstimateFee else { return }
            Task {
                await estimator()
            }
        }
        .sheet(isPresented: $showFeeSelectionSheet) {
            FeeSelectionSheet(
                selectedPriority: $selectedFeePriority,
                feeRates: onchainFeeRates,
                quote: onchainFeeQuote,
                isEstimating: feeState == .estimating,
                onDismiss: {
                    showFeeSelectionSheet = false
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
    
    // MARK: - Payment Request Handling
    
    /// Called when RecipientInputSection parses a payment request from manual input
    /// Decides whether to switch to quick mode for complex requests
    private func handlePaymentRequestParsed(_ paymentRequest: PaymentRequest) {
        // Check if this is a complex payment request that should use quick mode
        // Simple addresses (bare Bitcoin/Ark addresses) stay in manual mode
        let isComplex = paymentRequest.hasAlternatives ||
                       paymentRequest.amount != nil ||
                       paymentRequest.label != nil ||
                       paymentRequest.message != nil
        
        if isComplex {
            print("📋 [ManualSendView] Complex payment request detected, switching to quick mode")
            print("   → Has alternatives: \(paymentRequest.hasAlternatives)")
            print("   → Has amount: \(paymentRequest.amount != nil)")
            print("   → Has label: \(paymentRequest.label != nil)")
            print("   → Has message: \(paymentRequest.message != nil)")
            
            // Switch to quick mode via callback
            onSwitchToQuickMode?(paymentRequest)
        } else {
            print("📋 [ManualSendView] Simple address detected, staying in manual mode")
        }
    }
    
    // MARK: - BIP-353 Resolution Logic
    
    private func handleRecipientStateChange(oldState: RecipientState, newState: RecipientState) {
        // Only cancel resolution if we're moving away from the BIP-353 flow entirely
        let shouldCancelResolution: Bool
        switch (oldState, newState) {
        case (.validBIP353Format, .validBIP353Format),
             (.validBIP353Format, .resolvingBIP353),
             (.resolvingBIP353, .bip353Resolved):
            // These are valid transitions in the BIP-353 resolution flow
            shouldCancelResolution = false
        case (.validBIP353Format, _), (.resolvingBIP353, _):
            // Moving away from BIP-353 flow to another state. `.invalid` is
            // included: the task's own failure write finds it already
            // finished, while a rejection arriving from paste or scan must
            // stop the in-flight lookup before it overwrites the rejection
            // (review 2026-12-03, F2)
            shouldCancelResolution = true
        default:
            shouldCancelResolution = false
        }
        
        if shouldCancelResolution {
            resolutionTask?.cancel()
        }
        
        // Start BIP-353 resolution when format is detected
        if case .validBIP353Format = newState {
            resolutionTask = Task {
                await resolveBIP353Address()
            }
        }
    }
    
    private func resolveBIP353Address() async {
        // Capture the input immediately to avoid race conditions
        let trimmedInput = manualInput.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Update to resolving state
        recipientState = .resolvingBIP353
        
        do {
            let resolved = try await BIP353Resolver.resolve(trimmedInput)
            
            // Check if task was cancelled
            guard !Task.isCancelled else { return }
            
            // Parse resolved BIP-21 URI
            guard var paymentRequest = AddressValidator.parsePaymentRequest(resolved.bip21URI) else {
                recipientState = .invalid(L10n.sendResolvedAddressUnparseable)
                return
            }
            
            // Preserve original BIP-353 address
            paymentRequest = PaymentRequest(
                destinations: paymentRequest.destinations,
                amount: paymentRequest.amount,
                label: paymentRequest.label,
                message: paymentRequest.message,
                originalString: resolved.originalAddress
            )
            
            // Store resolved data
            resolvedPaymentRequest = paymentRequest
            originalBIP353Address = resolved.originalAddress
            
            // Rank destinations and select optimal
            let ranked = await paymentRequest.rankedDestinations(context: paymentContext)
            if let pick = PaymentDestinationSelector.initialPick(in: ranked) ?? ranked.first {
                // No viable destination still selects the first one
                if let sendViewModel {
                    // The request first, so the host's re-ranking on the new
                    // destination keeps every alternative (review F2)
                    sendViewModel.currentPaymentRequest = paymentRequest
                    sendViewModel.rankedDestinations = ranked
                    sendViewModel.select(pick)
                } else {
                    selectedDestination = pick.destination
                    localSelectedChoice = pick.choice
                }
            }
            
            // Pre-fill amount if present
            if let requestAmount = paymentRequest.amount {
                amount = "\(requestAmount)"
            }
            
            // Update state to resolved
            recipientState = .bip353Resolved(resolved.originalAddress)
            
        } catch {
            // Check if task was cancelled
            guard !Task.isCancelled else { return }
            
            // BIP-353 failed, try Lightning Address as fallback
            do {
                _ = try await LightningAddressResolver.resolve(trimmedInput)
                
                guard !Task.isCancelled else { return }
                
                // Lightning Address resolved successfully
                // Create a simple payment request with Lightning destination
                let lightningDestination = PaymentDestination(
                    format: .lightning,
                    network: nil,
                    address: trimmedInput
                )
                
                let paymentRequest = PaymentRequest(
                    destinations: [lightningDestination],
                    amount: nil,
                    label: nil,
                    message: nil,
                    originalString: trimmedInput
                )
                
                // Store resolved data. A Lightning address is its own
                // destination, so there is no second name to title the row with
                resolvedPaymentRequest = paymentRequest
                originalBIP353Address = nil
                selectedDestination = lightningDestination
                localSelectedChoice = PaymentDestinationSelector.Choice(
                    destinationId: lightningDestination.id,
                    source: PaymentDestinationSelector.balanceSource(for: lightningDestination)
                )
                
                // Update state to resolved (reusing bip353Resolved for now)
                recipientState = .bip353Resolved(trimmedInput)
                
            } catch let lightningError {
                // Both BIP-353 and Lightning Address failed
                guard !Task.isCancelled else { return }
                
                recipientState = .invalid(String(localized: "send_address_resolution_failed", defaultValue: "Couldn't resolve this address. BIP-353: \(error.localizedDescription) Lightning: \(lightningError.localizedDescription)"))
                resolvedPaymentRequest = nil
                originalBIP353Address = nil
            }
        }
    }
}
