//
//  FeeEstimateView.swift
//  Ark wallet prototype
//
//  Created by Assistant on 3/10/26.
//

import SwiftUI

/// A reusable view that displays fee estimates with debounced async loading
/// - Parameter Input: The type of input used to estimate the fee (e.g., UInt64 for amount, [String] for vtxoIds)
public struct FeeEstimateView<Input: Equatable & Sendable>: View {
    let input: Input?
    /// Appends "+ network fee" to the estimate, for forms whose quoted fee
    /// excludes the onchain fee (boarding); the pending dash stays bare
    let plusNetworkFee: Bool
    let estimateFee: @Sendable (Input) async throws -> UInt64
    
    @State private var estimatedFee: UInt64?
    @State private var isLoading: Bool = false
    @State private var hasError: Bool = false
    @State private var estimateTask: Task<Void, Never>?
    
    private let debounceDelay: TimeInterval = 0.5

    public init(input: Input?, plusNetworkFee: Bool = false, estimateFee: @escaping @Sendable (Input) async throws -> UInt64) {
        self.input = input
        self.plusNetworkFee = plusNetworkFee
        self.estimateFee = estimateFee
    }

    public var body: some View {
        VStack {
            if isLoading {
                HStack(spacing: 6) {
                    Text(L10n.labelFee)
                    ProgressView()
                        .controlSize(.small)
                }
                .font(.body)
                .foregroundColor(.secondary)
            } else if hasError {
                Text(String(localized: "status_fee_unavailable", defaultValue: "Fee: Not available", bundle: .module))
                    .font(.body)
                    .foregroundColor(.secondary)
            } else if let fee = estimatedFee, plusNetworkFee, fee == 0 {
                // No Ark-side fee: only the onchain fee remains, which bark
                // picks when it builds the funding transaction, so no number
                Text(String(localized: "format_fee_network_only", defaultValue: "Fee: network fee only.", bundle: .module))
                    .font(.body)
                    .foregroundColor(.secondary)
            } else if let fee = estimatedFee, plusNetworkFee {
                Text(String(localized: "format_fee_estimate_plus_network",
                            defaultValue: "Fee: ~\(BitcoinFormatter.shared.formatAmount(Int(fee))) + network fee.",
                            bundle: .module))
                    .font(.body)
                    .foregroundColor(.secondary)
            } else if let fee = estimatedFee {
                Text(String(localized: "format_fee_estimate",
                            defaultValue: "Fee: ~\(BitcoinFormatter.shared.formatAmount(Int(fee)))",
                            bundle: .module))
                    .font(.body)
                    .foregroundColor(.secondary)
            } else {
                Text(String(localized: "label_fee_pending", defaultValue: "Fee: —", bundle: .module))
                    .font(.body)
                    .foregroundColor(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "accessibility_fee_label", defaultValue: "Fee", bundle: .module))
        .accessibilityValue(accessibilityValueText)
        .onChange(of: input) { oldValue, newValue in
            handleInputChange(newValue)
        }
        .onAppear {
            handleInputChange(input)
        }
        .onDisappear {
            estimateTask?.cancel()
        }
    }
    
    /// Spoken value announced by VoiceOver, reflecting the current fee state.
    private var accessibilityValueText: String {
        if isLoading {
            return String(localized: "status_loading", defaultValue: "Loading", bundle: .module)
        } else if hasError {
            return String(localized: "accessibility_value_fee_unavailable", defaultValue: "Not available", bundle: .module)
        } else if let fee = estimatedFee, plusNetworkFee, fee == 0 {
            return String(localized: "accessibility_value_fee_network_only", defaultValue: "network fee only", bundle: .module)
        } else if let fee = estimatedFee, plusNetworkFee {
            return String(localized: "format_fee_approximate_plus_network",
                          defaultValue: "approximately \(BitcoinFormatter.shared.formatAmount(Int(fee))) plus the network fee",
                          bundle: .module)
        } else if let fee = estimatedFee {
            return String(localized: "format_fee_approximate",
                          defaultValue: "approximately \(BitcoinFormatter.shared.formatAmount(Int(fee)))",
                          bundle: .module)
        } else {
            return String(localized: "accessibility_value_fee_pending", defaultValue: "Not yet estimated", bundle: .module)
        }
    }

    private func handleInputChange(_ input: Input?) {
        // Cancel any existing task
        estimateTask?.cancel()
        
        // Reset state if input is nil
        guard let input = input else {
            estimatedFee = nil
            isLoading = false
            hasError = false
            return
        }
        
        // Show loading immediately
        isLoading = true
        hasError = false
        estimatedFee = nil
        
        // Create new debounced task
        estimateTask = Task {
            // Wait for debounce delay
            try? await Task.sleep(for: .milliseconds(Int(debounceDelay * 1000)))
            
            // Check if task was cancelled during sleep
            guard !Task.isCancelled else { return }
            
            do {
                let fee = try await estimateFee(input)
                
                // Check if task was cancelled
                guard !Task.isCancelled else { return }
                
                // Update UI with result
                await MainActor.run {
                    estimatedFee = fee
                    isLoading = false
                    hasError = false
                }
            } catch {
                // Check if task was cancelled
                guard !Task.isCancelled else { return }
                
                // Update UI with error
                await MainActor.run {
                    estimatedFee = nil
                    isLoading = false
                    hasError = true
                }
            }
        }
    }
}

#Preview("With Amount") {
    VStack(spacing: 20) {
        FeeEstimateView(input: UInt64(50000)) { amount in
            // Simulate network delay
            try await Task.sleep(for: .milliseconds(500))
            return 1500 // Mock fee
        }
        
        FeeEstimateView(input: UInt64(100000)) { amount in
            try await Task.sleep(for: .milliseconds(300))
            return 2000
        }
    }
    .padding()
}

#Preview("Loading") {
    FeeEstimateView(input: UInt64(50000)) { amount in
        // Simulate slow network
        try await Task.sleep(for: .seconds(5))
        return 1500
    }
    .padding()
}

#Preview("Error") {
    FeeEstimateView(input: UInt64(50000)) { amount in
        throw NSError(domain: "FeeError", code: -1, userInfo: [NSLocalizedDescriptionKey: "Network error"])
    }
    .padding()
}

#Preview("No Amount") {
    FeeEstimateView<UInt64>(input: nil) { amount in
        return 1500
    }
    .padding()
}

#Preview("With VTXO IDs") {
    FeeEstimateView(input: ["vtxo1", "vtxo2", "vtxo3"]) { vtxoIds in
        // Simulate fee calculation for refresh
        try await Task.sleep(for: .milliseconds(400))
        return UInt64(vtxoIds.count) * 500 // Mock fee based on count
    }
    .padding()
}
