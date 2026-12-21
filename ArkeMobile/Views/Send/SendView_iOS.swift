//
//  SendView_iOS.swift
//  Arké
//
//  Created by Assistant on 12/8/25.
//
//  Architecture:
//  - Three distinct modes: Manual, Contact, and Quick
//  - Single SendState object that all child views can modify
//  - Mode selection happens once on initialization based on context
//  - Quick mode can transition to Manual (confirmed) when user accepts a bare address
//  - All modes can reset back to Manual (entering) via clearAll()
//

import SwiftUI
import ArkeUI
import CoreNFC
import os
import SwiftData

fileprivate let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "SendView_iOS")

struct SendOperation_iOS: Identifiable {
    let id = UUID()
    let performSend: () async throws -> Void
}

enum SendInputMethod_iOS {
    case camera
    case input
}

/// iOS implementation of the Send view
struct SendView_iOS: View {
    // MARK: - Initialization Parameters
    let prefilledRecipient: String?
    let prefilledContact: ContactModel?
    let onNavigateToContact: ((ContactModel) -> Void)?
    let onNavigateToActivity: ((ContactModel?) -> Void)?
    let doubleTapTrigger: Int
    
    @Environment(WalletManager.self) private var manager
    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) private var modelContext
    
    // MARK: - State
    @State private var viewModel: SendViewModel?
    @State private var inputMethod: SendInputMethod_iOS = .camera
    @State private var showContactPicker: Bool = false
    @State private var sendOperation: SendOperation_iOS?
    @State private var nfcReader: NFCReaderView_iOS?
    @State private var cameraResetTrigger: Int = 0
    
    // MARK: - Initializers
    init(prefilledRecipient: String? = nil, prefilledContact: ContactModel? = nil, onNavigateToContact: ((ContactModel) -> Void)? = nil, onNavigateToActivity: ((ContactModel?) -> Void)? = nil, doubleTapTrigger: Int = 0) {
        self.prefilledRecipient = prefilledRecipient
        self.prefilledContact = prefilledContact
        self.onNavigateToContact = onNavigateToContact
        self.onNavigateToActivity = onNavigateToActivity
        self.doubleTapTrigger = doubleTapTrigger
    }
    
    var body: some View {
        Group {
            if let viewModel {
                contentView(viewModel: viewModel)
            } else {
                ProgressView()
                    .task {
                        let newViewModel = SendViewModel(
                            walletManager: manager,
                            clipboardService: ClipboardService_iOS(),
                            modelContext: modelContext
                        )
                        viewModel = newViewModel
                        // Capture the binding rather than the view struct: capturing self
                        // would retain the @State storage (including the view model) inside
                        // a closure the view model itself stores, defeating the weak capture.
                        newViewModel.onDismiss = { [weak newViewModel, inputMethod = $inputMethod] in
                            logger.debug("🧹 Clearing form after successful send")
                            newViewModel?.clearAll()
                            inputMethod.wrappedValue = .camera
                        }
                        await newViewModel.handleInitialSetup(
                            prefilledRecipient: prefilledRecipient,
                            prefilledContact: prefilledContact
                        )
                        logger.debug("✅ Initial setup completed")
                        
                        // If we have prefilled data, switch to input mode (similar to QR scanning)
                        if prefilledRecipient != nil || prefilledContact != nil {
                            logger.debug("🔄 Switching to input mode (prefilled data)")
                            inputMethod = .input
                        }
                    }
            }
        }
    }
    
    @ViewBuilder
    private func contentView(viewModel: SendViewModel) -> some View {
        @Bindable var viewModel = viewModel
        
        mainContentStack(viewModel: viewModel)
            .sheet(item: $sendOperation) { operation in
                sendModalSheet(operation: operation)
            }
            .sheet(isPresented: $showContactPicker) {
                contactPickerSheet()
            }
            .onAppear {
                handleViewAppearance(viewModel: viewModel)
                logger.debug("👁️ View appeared - inputMethod: \(String(describing: self.inputMethod))")
            }
            .onChange(of: doubleTapTrigger) {
                logger.debug("🔔 doubleTapTrigger changed to: \(self.doubleTapTrigger)")
                handleDoubleTap()
            }
            .onChange(of: inputMethod) { oldValue, newValue in
                logger.debug("🔄 inputMethod changed to: \(String(describing: self.inputMethod))")
                
                // Reset camera scanner when switching back to camera mode
                if oldValue == .input && newValue == .camera {
                    logger.debug("🔄 Switching to camera mode - resetting scanner")
                    cameraResetTrigger += 1
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                // Check clipboard availability when app becomes active
                // This doesn't trigger permission dialogs, just updates button visibility
                viewModel.checkClipboardAvailability()
            }
    }
    
    @ViewBuilder
    private func mainContentStack(viewModel: SendViewModel) -> some View {
        @Bindable var viewModel = viewModel
        
        ZStack {
            slidingContentView(viewModel: viewModel)
            
            // Floating controls overlay
            VStack {
                // Input method picker (centered) with NFC button (left-aligned)
                ZStack {
                    // Input method picker centered (rendered first so it's behind)
                    inputMethodPicker()
                    
                    // NFC button on the left (rendered on top so it receives taps)
                    HStack {
                        nfcScanButton()
                            .padding(.leading, 30)
                            .opacity(inputMethod == .camera ? 1 : 0)
                            .animation(.easeInOut(duration: 0.2), value: inputMethod)
                        
                        Spacer()
                    }
                    .allowsHitTesting(inputMethod == .camera) // Only allow hits when visible
                }
                .padding(.top, 16)
                
                Spacer()
                
                // Contact picker button positioned above tab bar on the left
                HStack {
                    contactCollageButton()
                        .padding(.leading, 30)
                        .padding(.bottom, 20) // Space above tab bar
                        .opacity(inputMethod == .camera ? 1 : 0)
                        .animation(.easeInOut(duration: 0.2), value: inputMethod)
                    
                    Spacer()
                    
                    // Paste button positioned above tab bar on the right
                    if viewModel.hasClipboardContent {
                        pasteButton()
                            .padding(.trailing, 30)
                            .padding(.bottom, 20) // Space above tab bar
                            .opacity(inputMethod == .camera ? 1 : 0)
                            .animation(.easeInOut(duration: 0.2), value: inputMethod)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            }
        }
    }
    
    @ViewBuilder
    private func inputMethodPicker() -> some View {
        HStack {
            Spacer()
                .allowsHitTesting(false)
            SendInputMethodPicker_iOS(inputMethod: $inputMethod)
            Spacer()
                .allowsHitTesting(false)
        }
    }
    
    @ViewBuilder
    private func nfcScanButton() -> some View {
        Button {
            handleNFCScan()
        } label: {
            Image(systemName: "wave.3.right")
                .font(.title3)
                .frame(width: 40, height: 40)
                .glassEffect()
                .foregroundStyle(.primary)
        }
    }
    
    @ViewBuilder
    private func pasteButton() -> some View {
        PasteButton_iOS {
            handlePasteFromClipboard()
        }
    }
    
    @ViewBuilder
    private func contactCollageButton() -> some View {
        // Show all contacts, not just those with stored addresses: with single-use
        // Lightning invoices, no onchain address reuse, and Ark sender privacy,
        // most legitimate contacts never have a saved address.
        let contacts = ServiceContainer.shared.contactService.contacts

        ContactCollageButton_iOS(contacts: contacts) {
            showContactPicker = true
        }
    }
    
    @ViewBuilder
    private func slidingContentView(viewModel: SendViewModel) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                cameraView(viewModel: viewModel, width: geometry.size.width)
                inputFormView(viewModel: viewModel, width: geometry.size.width)
            }
            .frame(height: geometry.size.height)
            .offset(x: inputMethod == .camera ? 0 : -geometry.size.width)
            .animation(.easeInOut(duration: 0.3), value: inputMethod)
        }
        // Top only, as the Receive screen does: the camera keeps its own
        // full-bleed `ignoresSafeArea`, while the form's scroll view keeps
        // the bottom inset so its last card and the error box end above the
        // tab bar instead of under it (simulator 2026-12-02)
        .ignoresSafeArea(edges: .top)
    }
    
    @ViewBuilder
    private func cameraView(viewModel: SendViewModel, width: CGFloat) -> some View {
        QRScannerView_iOS(onCodeScanned: { scannedCode in
            logger.debug("📸 QR Code Scanned: '\(scannedCode)'")
            
            // Handle scanned QR code: the same resolution as paste, so a
            // scanned user@domain or ₿ name is looked up before it is a
            // destination (Docs/Features/Send_Input_Resolution.md)
            Task { @MainActor in
                logger.debug("📸 Resolving scanned code...")

                switch await viewModel.processPaymentInput(scannedCode, source: .qrCode) {
                case .applied:
                    logger.debug("✅ Payment request configured")
                    logger.debug("   └─ Current sendMode: \(viewModel.sendMode.description)")
                case .unresolved(let input, let message):
                    // Recognised but unresolvable: into the address field with the reason
                    logger.debug("❌ Scanned code could not be resolved")
                    viewModel.rejectPaymentInput(input, reason: message)
                case .unrecognized(let input):
                    logger.debug("❌ Invalid payment request - showing error")
                    viewModel.rejectPaymentInput(
                        input,
                        reason: String(localized: "send_invalid_qr_code", defaultValue: "Invalid payment address or QR code")
                    )
                case .busy:
                    logger.debug("⏭️ Scanned code dropped, another input is resolving")
                }

                logger.debug("🔄 Switching to input mode...")
                // Switch back to input mode to review the populated data
                inputMethod = .input
                logger.debug("✅ Switched to input mode")
                logger.debug("   └─ Final sendMode: \(viewModel.sendMode.description)")
            }
        }, resetTrigger: cameraResetTrigger)
        .frame(width: width)
        .ignoresSafeArea()
    }
    
    @ViewBuilder
    private func inputFormView(viewModel: SendViewModel, width: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 24) {
                // Add top padding to account for the floating picker
                Spacer()
                    .frame(height: 80) // Matches picker height
                
                // Three distinct modes
                modeSpecificContent(viewModel: viewModel)
                
                // Error display
                if let error = viewModel.error {
                    errorView(viewModel: viewModel, error: error)
                }
                
                Spacer()
            }
            .frame(maxWidth: 600)
            .padding(.top, 20)
            .padding()
        }
        .frame(width: width)
        .scrollDismissesKeyboard(.interactively)
        // Same tap-to-dismiss behavior as TransactionSwipeCard; fields and
        // buttons inside win the gesture, so only empty-space taps dismiss
        .onTapGesture {
            hideKeyboard()
        }
    }
    
    @ViewBuilder
    private func sendModalSheet(operation: SendOperation_iOS) -> some View {
        if let viewModel = viewModel {
            @Bindable var viewModel = viewModel
            
            NavigationStack {
                SendModalView(
                    onDismissEntireView: {
                        logger.debug("👋 Dismissing entire SendView")
                        viewModel.onDismiss?()
                    },
                    performSend: operation.performSend,
                    pendingMetadata: $viewModel.pendingMetadata
                )
            }
            .presentationDetents([.medium, .large])
        }
    }
    
    @ViewBuilder
    private func contactPickerSheet() -> some View {
        ContactsView_iOS(
            onSelectContact: { contact, address in
                handleContactSelection(contact: contact, address: address)
            },
            onNavigateToActivity: { contact in
                // Dismiss the contact picker sheet first
                showContactPicker = false
                // Small delay to ensure sheet dismissal completes before navigation
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    onNavigateToActivity?(contact)
                }
            }
        )
        .environment(manager)
    }
    
    private func handleContactSelection(contact: ContactModel, address: ContactAddressModel) {
        logger.debug("👤 Contact selected: \(contact.displayName)")
        logger.debug("📍 Address selected: \(address.address)")
        
        // Populate the send form with the contact
        Task {
            logger.debug("🔄 Calling handleInitialSetup...")
            await viewModel?.handleInitialSetup(
                prefilledRecipient: address.address,
                prefilledContact: contact
            )
            
            logger.debug("✅ handleInitialSetup completed")
            logger.debug("   └─ sendMode: \(self.viewModel?.sendMode.description ?? "nil")")
            logger.debug("   └─ selectedDestination: \(self.viewModel?.selectedDestination?.address ?? "nil")")
            logger.debug("   └─ amount: '\(self.viewModel?.amount ?? "")'")
            
            // Switch to input mode to show the populated form
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.3)) {
                    inputMethod = .input
                }
                logger.debug("✅ Switched to input mode with contact data")
            }
        }
    }
    
    private func handleViewAppearance(viewModel: SendViewModel) {
        // Check clipboard availability (doesn't trigger permission dialog)
        viewModel.checkClipboardAvailability()
    }
    
    private func handlePasteFromClipboard() {
        logger.debug("📋 Paste button tapped")
        
        // Read clipboard content (this may trigger permission dialog on first use)
        Task {
            let outcome = await viewModel?.checkClipboardForAddress() ?? .unrecognized(input: "")

            await MainActor.run {
                switch outcome {
                case .applied:
                    // Only switch to input mode if clipboard parsing succeeded
                    withAnimation(.easeInOut(duration: 0.3)) {
                        inputMethod = .input
                    }
                    logger.debug("✅ Switched to input mode with clipboard data")
                case .unresolved(let input, let message):
                    // A name that was recognised but could not be resolved:
                    // into the address field with the reason, editable
                    logger.debug("❌ Clipboard paste failed - could not resolve")
                    viewModel?.rejectPaymentInput(input, reason: message)
                    withAnimation(.easeInOut(duration: 0.3)) {
                        inputMethod = .input
                    }
                case .unrecognized(let input):
                    // The clipboard held no payment request; the field shows what it held
                    logger.debug("❌ Clipboard paste failed - no valid payment info found")
                    viewModel?.rejectPaymentInput(
                        input,
                        reason: String(localized: "send_clipboard_no_payment_address", defaultValue: "No valid payment address found in clipboard")
                    )
                    withAnimation(.easeInOut(duration: 0.3)) {
                        inputMethod = .input
                    }
                case .busy:
                    logger.debug("⏭️ Paste dropped, another input is resolving")
                }
            }
        }
    }
    
    private func handleNFCScan() {
        logger.debug("📡 NFC scan button tapped")
        
        // Check if NFC is available
        guard NFCReaderView_iOS.isAvailable else {
            logger.error("❌ NFC is not available on this device")
            viewModel?.error = "NFC is not available on this device"
            withAnimation(.easeInOut(duration: 0.3)) {
                inputMethod = .input
            }
            return
        }
        
        // Start NFC scanning - retain the reader to keep delegate alive
        let reader = NFCReaderView_iOS(
            onScan: { scannedData in
                self.handleNFCResult(scannedData)
            },
            onError: { [weak viewModel] errorMessage in
                logger.error("❌ NFC scan error: \(errorMessage)")
                Task { @MainActor in
                    viewModel?.error = errorMessage
                    withAnimation(.easeInOut(duration: 0.3)) {
                        self.inputMethod = .input
                    }
                    self.nfcReader = nil  // Clear reader after error
                }
            }
        )
        
        self.nfcReader = reader  // Retain the reader
        reader.startScanning()
    }
    
    private func handleNFCResult(_ scannedData: String) {
        logger.debug("📡 NFC Tag Scanned: '\(scannedData)'")
        
        // Handle scanned NFC data (same flow as QR code and paste)
        Task { @MainActor in
            logger.debug("📡 Resolving scanned NFC data...")

            switch await viewModel?.processPaymentInput(scannedData, source: .nfc) ?? .unrecognized(input: scannedData) {
            case .applied:
                logger.debug("✅ Payment request configured")
                logger.debug("   └─ Current sendMode: \(viewModel?.sendMode.description ?? "nil")")
            case .unresolved(let input, let message):
                // Recognised but unresolvable: into the address field with the reason
                logger.debug("❌ NFC data could not be resolved")
                viewModel?.rejectPaymentInput(input, reason: message)
            case .unrecognized(let input):
                logger.debug("❌ Invalid payment request - showing error")
                viewModel?.rejectPaymentInput(
                    input,
                    reason: String(localized: "send_invalid_nfc_tag", defaultValue: "Invalid payment address or NFC tag")
                )
            case .busy:
                logger.debug("⏭️ NFC data dropped, another input is resolving")
            }
            
            logger.debug("🔄 Switching to input mode...")
            // Switch to input mode to review the populated data
            withAnimation(.easeInOut(duration: 0.3)) {
                inputMethod = .input
            }
            logger.debug("✅ Switched to input mode")
            logger.debug("   └─ Final sendMode: \(viewModel?.sendMode.description ?? "nil")")
            
            // Clear the NFC reader
            nfcReader = nil
        }
    }
    
    @ViewBuilder
    private func modeSpecificContent(viewModel: SendViewModel) -> some View {
        switch viewModel.sendMode {
        case .manual:
            manualModeView(viewModel: viewModel)
            
        case .contact(let contact):
            contactModeView(viewModel: viewModel, contact: contact)
            
        case .quick(let paymentRequest, let source):
            quickModeView(viewModel: viewModel, paymentRequest: paymentRequest, source: source)
        }
    }
    
    // MARK: - Double-Tap Handler
    
    private func handleDoubleTap() {
        logger.debug("👆 handleDoubleTap() called")
        logger.debug("   └─ Current inputMethod: \(String(describing: self.inputMethod))")
        
        // Toggle between camera and input modes
        withAnimation(.easeInOut(duration: 0.3)) {
            let newMethod: SendInputMethod_iOS = inputMethod == .camera ? .input : .camera
            logger.debug("   └─ Toggling to: \(String(describing: newMethod))")
            inputMethod = newMethod
        }
        
        logger.debug("   └─ New inputMethod: \(String(describing: self.inputMethod))")
    }
    
    @ViewBuilder
    private func manualModeView(viewModel: SendViewModel) -> some View {
        @Bindable var viewModel = viewModel
        
        ManualSendView(
            manualInput: $viewModel.manualInput,
            recipientState: $viewModel.recipientState,
            amount: $viewModel.amount,
            showAddressFormatsPopover: $viewModel.showAddressFormatsPopover,
            selectedDestination: $viewModel.selectedDestination,
            showFeeSelectionSheet: $viewModel.showFeeSelectionSheet,
            selectedFeePriority: $viewModel.selectedFeePriority,
            maxSpendableAmount: viewModel.maxSpendableAmount,
            availableBalanceText: viewModel.availableBalanceText,
            availableBalanceName: viewModel.availableBalanceName,
            availableBalanceAmount: viewModel.availableBalanceAmount,
            feeState: viewModel.feeDisplayState,
            isAmountLocked: viewModel.isAmountLocked,
            lockedAmountReason: viewModel.lockedAmountReason,
            minimumSendAmount: viewModel.minimumSendAmount,
            paymentContext: viewModel.paymentContext,
            contactLookup: { address in
                let normalizedAddress = address.lowercased()
                let contacts = ServiceContainer.shared.contactService.contacts
                return contacts.first { contact in
                    contact.addresses.contains { $0.normalizedAddress == normalizedAddress }
                }
            },
            shouldShowFeeDisclosure: viewModel.shouldShowFeeDisclosure,
            onchainFeeRates: viewModel.onchainFeeRates,
            onchainFeeQuote: viewModel.currentOnchainFeeQuote,
            onSend: {
                sendOperation = SendOperation_iOS {
                    try await viewModel.executeSend()
                }
            },
            onSwitchToQuickMode: { paymentRequest in
                logger.debug("🔄 Switching to quick mode from manual input")
                // Rank through the view model so the quick flow's rows, fee
                // row and gate read one live ranking (not the manual one)
                Task { await viewModel.enterQuickMode(paymentRequest: paymentRequest, source: .manual) }
            },
            onCalculateMaxSendable: {
                await viewModel.calculateMaxSendable()
            },
            onEstimateFee: {
                viewModel.updateOnchainFeeEstimate()
            },
            onEstimateLightningFee: {
                viewModel.updateLightningFeeEstimate()
            },
            onEstimateArkFee: {
                viewModel.updateArkFeeEstimate()
            },
            sendViewModel: viewModel
        )
        .onChange(of: viewModel.selectedDestination) { oldDestination, newDestination in
            // When destination changes in manual mode, rank it for fee calculation
            if case .manual = viewModel.sendMode,
               let destination = newDestination,
               oldDestination?.id != newDestination?.id {
                logger.debug("🔄 Manual destination changed, ranking for fees")
                Task {
                    await viewModel.rankManualDestination(destination)
                }
                // The onchain quote is keyed by address, so a new address needs a new quote
                viewModel.updateOnchainFeeEstimate()
            }
        }
        .popover(isPresented: $viewModel.showAddressFormatsPopover) {
            AddressFormatsInfoView()
        }
    }
    
    @ViewBuilder
    private func contactModeView(viewModel: SendViewModel, contact: ContactModel) -> some View {
        @Bindable var viewModel = viewModel
        
        let _ = logger.debug("🏗️ Building contactModeView")
        let _ = logger.debug("   └─ contact: \(contact.displayName)")
        let _ = logger.debug("   └─ prefilledRecipient: \(self.prefilledRecipient ?? "nil")")
        let _ = logger.debug("   └─ viewModel.selectedDestination: \(viewModel.selectedDestination?.address ?? "nil")")
        let _ = logger.debug("   └─ viewModel.amount: '\(viewModel.amount)'")
        
        ContactPaymentView(
            contact: contact,
            contactAddress: viewModel.selectedDestination?.address,
            onClear: {
                viewModel.clearAll()
            },
            onNavigateToContact: onNavigateToContact,
            onSend: {
                sendOperation = SendOperation_iOS {
                    try await viewModel.executeSend()
                }
            },
            onCalculateMaxSendable: {
                await viewModel.calculateMaxSendable()
            },
            onEstimateFee: {
                viewModel.updateOnchainFeeEstimate()
            },
            onEstimateLightningFee: {
                viewModel.updateLightningFeeEstimate()
            },
            onEstimateArkFee: {
                viewModel.updateArkFeeEstimate()
            },
            amount: $viewModel.amount,
            selectedDestination: $viewModel.selectedDestination,
            showFeeSelectionSheet: $viewModel.showFeeSelectionSheet,
            selectedFeePriority: $viewModel.selectedFeePriority,
            maxSpendableAmount: viewModel.maxSpendableAmount,
            availableBalanceText: viewModel.availableBalanceText,
            availableBalanceName: viewModel.availableBalanceName,
            availableBalanceAmount: viewModel.availableBalanceAmount,
            feeState: viewModel.feeDisplayState,
            isAmountLocked: viewModel.isAmountLocked,
            lockedAmountReason: viewModel.lockedAmountReason,
            minimumSendAmount: viewModel.minimumSendAmount,
            paymentContext: viewModel.paymentContext,
            shouldShowFeeDisclosure: viewModel.shouldShowFeeDisclosure,
            onchainFeeRates: viewModel.onchainFeeRates,
            onchainFeeQuote: viewModel.currentOnchainFeeQuote,
            sendViewModel: viewModel
        )
    }
    
    @ViewBuilder
    private func quickModeView(viewModel: SendViewModel, paymentRequest: PaymentRequest, source: PaymentRequestSource) -> some View {
        @Bindable var viewModel = viewModel
        
        QuickPaymentView(
            paymentRequest: paymentRequest,
            onDismiss: {
                viewModel.clearAll()
            },
            onSendImmediately: { choice, enteredAmount in
                // Capture values immediately to avoid state race conditions
                let capturedChoice = choice
                let capturedAmount = enteredAmount
                
                // Determine the amount to send
                let amountToSend: String?
                if let entered = capturedAmount, !entered.isEmpty {
                    amountToSend = entered
                } else if let amount = paymentRequest.amount {
                    amountToSend = "\(amount)"
                } else {
                    amountToSend = nil
                }
                
                sendOperation = SendOperation_iOS {
                    try await viewModel.executeSend(paymentRequest: paymentRequest, choice: capturedChoice, amount: amountToSend)
                }
            },
            currentNetwork: viewModel.currentNetworkConfig,
            paymentContext: viewModel.paymentContext,
            minimumSendAmount: viewModel.minimumSendAmount,
            contactLookup: { address in
                let normalizedAddress = address.lowercased()
                let contacts = ServiceContainer.shared.contactService.contacts
                return contacts.first { contact in
                    contact.addresses.contains { $0.normalizedAddress == normalizedAddress }
                }
            },
            maxSpendableAmount: viewModel.maxSpendableAmount,
            availableBalanceText: viewModel.availableBalanceText,
            availableBalanceName: viewModel.availableBalanceName,
            availableBalanceAmount: viewModel.availableBalanceAmount,
            feeState: viewModel.feeDisplayState,
            shouldShowFeeDisclosure: viewModel.shouldShowFeeDisclosure,
            onchainFeeRates: viewModel.onchainFeeRates,
            onchainFeeQuote: viewModel.currentOnchainFeeQuote,
            showFeeSelectionSheet: $viewModel.showFeeSelectionSheet,
            selectedFeePriority: $viewModel.selectedFeePriority,
            amount: $viewModel.amount,
            source: source,
            onCalculateMaxSendable: {
                await viewModel.calculateMaxSendable()
            },
            onEstimateFee: {
                viewModel.updateOnchainFeeEstimate()
            },
            onEstimateLightningFee: {
                viewModel.updateLightningFeeEstimate()
            },
            onEstimateArkFee: {
                viewModel.updateArkFeeEstimate()
            },
            sendViewModel: viewModel
        )
    }
    
    @ViewBuilder
    private func errorView(viewModel: SendViewModel, error: String) -> some View {
        // No payment failure reaches this box: `executeSend` reports through
        // the send modal. Everything written to `viewModel.error` is an
        // input or setup problem, so a Retry that re-ran the payment could
        // only pay a selection the error was not about (review 2026-12-03, F5)
        ErrorBox(
            errorMessage: error,
            onRetry: nil,
            onDismiss: {
                viewModel.error = nil
            }
        )
        .frame(maxWidth: 400)
    }
}
