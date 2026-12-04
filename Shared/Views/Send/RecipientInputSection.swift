//
//  RecipientInputSection.swift
//  Ark wallet prototype
//
//  Created by Assistant on 11/18/25.
//

import SwiftUI
import ArkeUI

struct RecipientInputSection: View {
    @Binding var input: String
    @Binding var state: RecipientState
    @Binding var destination: PaymentDestination?
    let onShowAddressFormats: () -> Void
    let onPaymentRequestParsed: ((PaymentRequest) -> Void)?
    
    @FocusState.Binding var isRecipientFieldFocused: Bool
    /// An automatic input the view model already rejected: shown as invalid
    /// with its reason and not validated again, so the lookups that just
    /// failed do not run a second time and "Valid" never flashes for it.
    /// Cleared here as soon as the text differs, so an edited-then-restored
    /// string is looked up afresh (review 2026-12-03, F4)
    @Binding var rejectedInput: RejectedPaymentInput?

    @State private var debounceTask: Task<Void, Never>?
    @State private var showingAddressReview = false
    @AppStorage(UserDefaults.showAddressIconsKey) private var showAddressIcons = true
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(spacing: 8) {
                Text(String(localized: "send_recipient_address", defaultValue: "Send to"))
                    .font(.body)
                    .fontWeight(.medium)
                
                Button(action: onShowAddressFormats) {
                    Image(systemName: "info.circle")
                        .foregroundColor(.secondary)
                        .font(.body)
                }
                .buttonStyle(.plain)
                .help(String(localized: "action_show_address_formats", defaultValue: "Show supported address formats"))
                
                if case .valid = state {
                    Button(action: { showingAddressReview = true }) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.secondary)
                            .font(.body)
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "send_review_address", defaultValue: "Review address"))
                } else if case .bip353Resolved = state {
                    Button(action: { showingAddressReview = true }) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(.secondary)
                            .font(.body)
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "send_review_address", defaultValue: "Review address"))
                }
                
                Spacer()
            
                // Validation feedback
                ValidationFeedbackView(state: state)
            }
            
            // Input field
            BitcoinAddressField(
                text: $input,
                placeholder: String(localized: "placeholder_enter_address", defaultValue: "Enter address..."),
                isFocused: $isRecipientFieldFocused
            )
            //.frame(maxHeight: 120)
            .onChange(of: input) { _, newValue in
                validateInput(newValue)
            }

            // The reason an input was refused, under the field. The badge
            // above only says "Invalid"; a pasted or typed name that failed
            // to resolve needs its two lookup reasons readable here
            if case .invalid(let reason) = state, !reason.isEmpty {
                Text(reason)
                    .font(.footnote)
                    .foregroundColor(.Arke.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 20)
        .onChange(of: rejectedInput) { _, newValue in
            // A rejection arriving while a debounce from earlier typing is
            // pending must not be overwritten by that debounce (review F6)
            if newValue != nil {
                debounceTask?.cancel()
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(.ultraThinMaterial)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(Color.arkeSeparatorColor.opacity(0.5), lineWidth: 1)
        )
        .sheet(isPresented: $showingAddressReview) {
            AddressReviewSheet(
                address: input.trimmingCharacters(in: .whitespacesAndNewlines),
                showAddressIcons: showAddressIcons
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
    
    private func validateInput(_ input: String) {
        // Cancel any pending validation
        debounceTask?.cancel()
        
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        
        guard !trimmed.isEmpty else {
            state = .idle
            destination = nil
            rejectedInput = nil
            return
        }

        // A rejected paste or scan keeps its verdict while the text is
        // unchanged; any edit releases it and validation runs as usual
        if let rejected = rejectedInput {
            if trimmed == rejected.input {
                state = .invalid(rejected.reason)
                destination = nil
                return
            }
            rejectedInput = nil
        }

        // Show typing state immediately
        state = .typing
        
        // Debounce the actual validation
        debounceTask = Task {
            try? await Task.sleep(for: .milliseconds(2000))
            
            guard !Task.isCancelled else { return }
            
            // Check for BIP-353 format first
            if BIP353Resolver.isBIP353Format(trimmed) {
                state = .validBIP353Format
                destination = nil
                return
            }
            
            // Parse non-BIP-353 addresses
            if let paymentRequest = AddressValidator.parsePaymentRequest(trimmed),
               let parsedDestination = paymentRequest.primaryDestination {
                state = .valid
                destination = parsedDestination
                
                // Notify parent about the full payment request so it can decide
                // whether to switch to quick mode for complex requests
                onPaymentRequestParsed?(paymentRequest)
            } else {
                state = .invalid("Invalid address format")
                destination = nil
            }
        }
    }
}
