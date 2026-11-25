//
//  ExitCostEstimateCard.swift
//  Arke
//
//  Created by Christoph on 4/8/26.
//

import SwiftUI

/// bark's forced-move pricing as a tappable summary card
/// (Features/Exit_Cost_Estimate.md §9), the balance detail card's pattern:
/// tap anywhere to swap the summary rows for the breakdown and back.
/// Collapsed: the amount that moves, the total fee (DECIDED 2026-11-24:
/// never only one leg), what stays behind. Expanded: the fee split into
/// the two legs as bark pays them, per transaction, each with one line
/// of explanation.
public struct ExitCostEstimateCard: View {
    let spendableBalance: UInt64
    let estimate: ExitCostEstimate
    let unmovable: ExitUnmovableVtxos?

    @State private var isExpanded: Bool

    /// `expanded` only seeds the state (previews); the user toggles it.
    public init(
        spendableBalance: UInt64,
        estimate: ExitCostEstimate,
        unmovable: ExitUnmovableVtxos? = nil,
        expanded: Bool = false
    ) {
        self.spendableBalance = spendableBalance
        self.estimate = estimate
        self.unmovable = unmovable
        _isExpanded = State(initialValue: expanded)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: isExpanded ? 12 : 8) {
            ExitCostRow(
                label: String(localized: "balance_amount_to_recover", defaultValue: "Amount to move", bundle: .module),
                value: BitcoinFormatter.shared.formatAmount(Int(spendableBalance))
            )

            if isExpanded {
                ExitCostDetailRow(
                    label: String(localized: "balance_exit_transactions_count", defaultValue: "Exit transactions · \(estimate.transactionsToBroadcast)", bundle: .module),
                    value: BitcoinFormatter.shared.formatAmount(Int(estimate.broadcastFeeSats)),
                    help: String(localized: "balance_exit_transactions_help", defaultValue: "Paid from your Savings as each one goes out.", bundle: .module),
                    color: estimate.canAfford ? .primary : Color.Arke.purple
                )

                ExitCostDetailRow(
                    label: String(localized: "balance_exit_final_transaction", defaultValue: "Final transaction · 1", bundle: .module),
                    value: BitcoinFormatter.shared.formatAmount(Int(estimate.claimFeeSats)),
                    help: String(localized: "balance_exit_final_transaction_help", defaultValue: "Taken from the moved amount.", bundle: .module)
                )

                if let unmovable, unmovable.count > 0 {
                    ExitCostDetailRow(
                        label: String(localized: "balance_exit_too_small_to_move", defaultValue: "Too small to move", bundle: .module),
                        value: BitcoinFormatter.shared.formatAmount(Int(unmovable.totalSats)),
                        help: String(localized: "balance_exit_too_small_help", defaultValue: "Amounts this small can only be moved with the server's help. Refresh while it is available.", bundle: .module),
                        color: .secondary
                    )
                }
            } else {
                ExitCostRow(
                    label: String(localized: "balance_estimated_fee", defaultValue: "Estimated fee", bundle: .module),
                    value: BitcoinFormatter.shared.formatAmount(Int(estimate.totalFeeSats)),
                    color: estimate.canAfford ? .primary : Color.Arke.purple
                )

                if let unmovable, unmovable.count > 0 {
                    ExitCostRow(
                        label: String(localized: "balance_exit_too_small_to_move", defaultValue: "Too small to move", bundle: .module),
                        value: BitcoinFormatter.shared.formatAmount(Int(unmovable.totalSats)),
                        color: .secondary
                    )
                }
            }

            if !estimate.canAfford {
                Divider()

                Label {
                    Text(String(localized: "balance_increase_savings_for_fee", defaultValue: "Increase your savings balance to cover the fee.", bundle: .module))
                } icon: {
                    Image(systemName: "tornado")
                        .accessibilityHidden(true)
                }
                .font(.body)
                .foregroundStyle(Color.Arke.purple)
                .fontWeight(.medium)
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(.ultraThinMaterial)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation {
                isExpanded.toggle()
            }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(
            isExpanded
                ? String(localized: "accessibility_section_collapse", defaultValue: "Double tap to collapse", bundle: .module)
                : String(localized: "accessibility_section_expand", defaultValue: "Double tap to expand", bundle: .module)
        )
    }
}

/// Shown when bark could not price the move. Advisory only: the start
/// button stays enabled (DECIDED 2026-10-19).
public struct ExitCostUnavailableCard: View {
    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExitCostRow(
                label: String(localized: "balance_estimated_fee", defaultValue: "Estimated fee", bundle: .module),
                value: String(localized: "balance_exit_cost_unknown", defaultValue: "Unknown", bundle: .module),
                color: .secondary
            )

            Text(String(localized: "balance_exit_cost_unavailable", defaultValue: "You can still start the move. The fees are paid from your Savings balance as it runs, so keep some there.", bundle: .module))
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 15)
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(.ultraThinMaterial)
        }
    }
}

/// Shown from the moment the VTXOs are loaded until bark's first estimate
/// lands: the rows already known (amount, dust) are filled, the fee row
/// carries a spinner, so the card does not pop in later and shift the
/// layout (Christoph, device 2026-11-25).
public struct ExitCostLoadingCard: View {
    let spendableBalance: UInt64
    let unmovable: ExitUnmovableVtxos?

    public init(spendableBalance: UInt64, unmovable: ExitUnmovableVtxos? = nil) {
        self.spendableBalance = spendableBalance
        self.unmovable = unmovable
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExitCostRow(
                label: String(localized: "balance_amount_to_recover", defaultValue: "Amount to move", bundle: .module),
                value: BitcoinFormatter.shared.formatAmount(Int(spendableBalance))
            )

            HStack {
                Text(String(localized: "balance_estimated_fee", defaultValue: "Estimated fee", bundle: .module))
                    .font(.body)
                    .foregroundColor(.secondary)
                Spacer()
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(String(localized: "balance_exit_fee_estimating", defaultValue: "Estimating", bundle: .module))
            }

            if let unmovable, unmovable.count > 0 {
                ExitCostRow(
                    label: String(localized: "balance_exit_too_small_to_move", defaultValue: "Too small to move", bundle: .module),
                    value: BitcoinFormatter.shared.formatAmount(Int(unmovable.totalSats)),
                    color: .secondary
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 15)
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(.ultraThinMaterial)
        }
    }
}

/// A detail row: label and value, with a one-line explanation beneath.
struct ExitCostDetailRow: View {
    let label: String
    let value: String
    let help: String
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ExitCostRow(label: label, value: value, color: color)
            Text(help)
                .font(.footnote)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Previews

#Preview("Can Afford") {
    ExitCostEstimateCard(
        spendableBalance: 100000,
        estimate: ExitCostEstimate(
            broadcastFeeSats: 12000,
            claimFeeSats: 1500,
            feeRateSatPerVb: 8,
            transactionsToBroadcast: 4,
            confirmedOnchainBalanceSats: 50000
        )
    )
    .padding()
}

#Preview("Cannot Afford") {
    ExitCostEstimateCard(
        spendableBalance: 100000,
        estimate: ExitCostEstimate(
            broadcastFeeSats: 12000,
            claimFeeSats: 1500,
            feeRateSatPerVb: 8,
            transactionsToBroadcast: 4,
            confirmedOnchainBalanceSats: 5000
        )
    )
    .padding()
}

#Preview("Dust Left Behind") {
    ExitCostEstimateCard(
        spendableBalance: 181519,
        estimate: ExitCostEstimate(
            broadcastFeeSats: 5760,
            claimFeeSats: 512,
            feeRateSatPerVb: 8,
            transactionsToBroadcast: 15,
            confirmedOnchainBalanceSats: 50000
        ),
        unmovable: ExitUnmovableVtxos(count: 20, totalSats: 309)
    )
    .padding()
}

#Preview("Dust Left Behind, Expanded") {
    ExitCostEstimateCard(
        spendableBalance: 181519,
        estimate: ExitCostEstimate(
            broadcastFeeSats: 5760,
            claimFeeSats: 512,
            feeRateSatPerVb: 8,
            transactionsToBroadcast: 15,
            confirmedOnchainBalanceSats: 50000
        ),
        unmovable: ExitUnmovableVtxos(count: 20, totalSats: 309),
        expanded: true
    )
    .padding()
}

#Preview("Loading") {
    ExitCostLoadingCard(
        spendableBalance: 181519,
        unmovable: ExitUnmovableVtxos(count: 20, totalSats: 309)
    )
    .padding()
}

#Preview("Unavailable") {
    ExitCostUnavailableCard()
        .padding()
}
