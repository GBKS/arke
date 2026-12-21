//
//  ReceiveView_iOS.swift
//  Arké
//
//  Created by Christoph on 11/27/25.
//

import SwiftUI
import ArkeUI
import SwiftData

struct ReceiveView_iOS: View {
    // MARK: - Initialization Parameters
    let doubleTapTrigger: Int
    
    @Environment(WalletManager.self) private var walletManager
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: ReceiveViewModel?

    // Lightning invoice sheet state
    @State private var showingInvoiceSheet = false
    @State private var isDeviceUpsideDown = false
    @State private var motionManager = MotionManager()

    // MARK: - Initializers
    init(doubleTapTrigger: Int = 0) {
        self.doubleTapTrigger = doubleTapTrigger
    }
    
    var body: some View {
        if let viewModel {
            contentView(viewModel: viewModel)
        } else {
            ProgressView()
                .task {
                    viewModel = ReceiveViewModel(walletManager: walletManager, modelContext: modelContext)
                }
        }
    }
    
    @ViewBuilder
    private func contentView(viewModel: ReceiveViewModel) -> some View {
        ZStack(alignment: .top) {
            slidingContentView(viewModel: viewModel)
                .zIndex(0)
             
            // Centered picker - controls balance type and sliding behavior
            ReceiveModePicker_iOS(
                selectedBalance: Binding(
                    get: { viewModel.selectedBalance },
                    set: { viewModel.selectedBalance = $0 }
                ),
                isReadOnlyMode: walletManager.isReadOnlyMode
            )
            .offset(y: 75)
        }
        .ignoresSafeArea(edges: .top)
        .onChange(of: doubleTapTrigger) { _, _ in
            handleDoubleTap()
        }
        .onChange(of: viewModel.showAddressesOnly) { oldValue, newValue in
            // Show sheet when user wants to share addresses without invoice
            if viewModel.selectedBalance == .lightning && newValue && !oldValue {
                showingInvoiceSheet = true
            }
        }
        .fullScreenCover(isPresented: $showingInvoiceSheet) {
            LightningInvoiceSheet_iOS(
                invoice: viewModel.lightningInvoice,
                isCreatingInvoice: viewModel.isGeneratingInvoice,
                invoiceError: viewModel.invoiceError,
                amountSats: viewModel.amountSats,
                enteredInFiat: viewModel.entry.mode == .fiat,
                note: viewModel.note,
                arkAddress: walletManager.arkAddress,
                onchainAddress: walletManager.onchainAddress,
                isDeviceUpsideDown: isDeviceUpsideDown,
                onClose: {
                    showingInvoiceSheet = false
                    viewModel.resetLightningForm()
                },
                onRetry: {
                    Task {
                        await viewModel.generateLightningInvoice()
                    }
                },
                onShareAddressesInstead: {
                    viewModel.shareAddressesInstead()
                },
                walletManager: walletManager
            )
        }
        .onAppear {
            motionManager.startMonitoring()
        }
        .onDisappear {
            motionManager.stopMonitoring()
        }
        .onChange(of: motionManager.isForwardTilted) { _, newValue in
            isDeviceUpsideDown = newValue
        }
    }
    
    // MARK: - Double-Tap Handler
    
    private func handleDoubleTap() {
        guard let viewModel = viewModel else { return }
        
        // Skip in read-only mode (Lightning requires ASP connection)
        guard !walletManager.isReadOnlyMode else { return }

        // Toggle between Lightning and Payments/Savings balance types
        withAnimation(.easeInOut(duration: 0.3)) {
            let newBalance: ReceiveBalanceType = viewModel.selectedBalance == .lightning ? .paymentsAndSavings : .lightning
            viewModel.selectedBalance = newBalance
        }
    }
    
    @ViewBuilder
    private func slidingContentView(viewModel: ReceiveViewModel) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                lightningModeView(viewModel: viewModel, width: geometry.size.width)
                addressesModeView(viewModel: viewModel, width: geometry.size.width)
            }
            .frame(height: geometry.size.height)
            .offset(x: viewModel.selectedBalance == .lightning ? 0 : -geometry.size.width)
            .animation(.easeInOut(duration: 0.3), value: viewModel.selectedBalance)
        }
    }
    
    
    // MARK: - Mode Views
    
    @ViewBuilder
    private func addressesModeView(viewModel: ReceiveViewModel, width: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 20) {
                    // Add top padding to account for the floating picker
                    Spacer()
                        .frame(height: 135)
                    
                    Text(String(localized: "receive_share_your_addresses", defaultValue: "Share your Addresses"))
                        .font(.system(size: 24, design: .serif))
                        .multilineTextAlignment(.center)
                    
                    VStack(spacing: 0) {
                        AddressDisplayView(
                            selectedBalance: viewModel.selectedBalance,
                            amountSats: viewModel.amountSats,
                            note: viewModel.note
                        )
                    }
                    .background(.ultraThinMaterial)
                    .cornerRadius(25)
                    .padding(.horizontal)
                    
                    // Share buttons (non-Lightning only)
                    if viewModel.hasQRContent, let shareContent = viewModel.getShareContent() {
                        VStack(spacing: 30) {
                            // Main share button - shares BIP-21 URI as text
                            ShareLink(item: shareContent) {
                                Text(String(localized: "receive_share_payment_link", defaultValue: "Share Payment Link"))
                                    .font(.system(size: 21, weight: .semibold))
                                    .foregroundStyle(Color.Arke.gold4)
                                    .frame(maxWidth: .infinity)
                                    .padding(.horizontal, 20)
                            }
                            .buttonStyle(.glassProminent)
                            .tint(.Arke.gold)
                            .controlSize(.large)
                            .accessibilityLabel(String(localized: "accessibility_share_payment_request", defaultValue: "Share payment request"))
                            .accessibilityHint(String(localized: "accessibility_share_payment_hint", defaultValue: "Opens share sheet to send address to others"))
                            
                            // vCard share button - only show if user has profile
                            if viewModel.hasUserProfile, let vcardURL = viewModel.getVCardData() {
                                ShareButton(items: [vcardURL]) {
                                    Text(String(localized: "receive_share_contact_card", defaultValue: "Share Contact Card"))
                                        .font(.system(size: 21, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.horizontal, 20)
                                }
                                .buttonStyle(.plain)
                                .tint(.Arke.gold)
                                .controlSize(.small)
                                .accessibilityLabel(String(localized: "accessibility_share_contact_card", defaultValue: "Share contact card"))
                                .accessibilityHint(String(localized: "accessibility_share_contact_hint", defaultValue: "Shares your payment address as a contact"))
                            }
                        }
                        .padding(.horizontal)
                    }
                    
                    Spacer()
                }
            }
        }
        .frame(width: width)
        .accessibilityLabel(L10n.accessibilityPaymentQr)
    }
    
    @ViewBuilder
    private func lightningModeView(viewModel: ReceiveViewModel, width: CGFloat) -> some View {
        VStack(spacing: 20) {
            // Add top padding to account for the floating picker
            Spacer()
                .frame(height: 135)
            
            Text(String(localized: "receive_request_a_payment", defaultValue: "Request a Payment"))
                .font(.system(size: 24, design: .serif))
                .multilineTextAlignment(.center)
            
            LightningInvoiceFormView_iOS(
                viewModel: viewModel,
                onGenerateInvoice: {
                    // Respond to the tap right away: with an amount, the sheet
                    // opens now and shows progress until the invoice arrives
                    // (a slow connection can take many seconds)
                    guard !viewModel.isGeneratingInvoice else { return }
                    if viewModel.amountSats != nil {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showingInvoiceSheet = true
                    }
                    Task {
                        await viewModel.proceedWithOrWithoutInvoice()
                    }
                }
            )
        }
        .padding(.horizontal)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        // No container label: on a plain VStack it replaced every child's
        // label, so the amount, "Add note" and the keypad all read
        // "Lightning invoice form" (simulator hierarchy 2026-10-19). The
        // serif title above is the page's name for VoiceOver.
    }
}

