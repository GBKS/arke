//
//  NoExitView.swift
//  Arké
//
//  Created by Christoph on 1/7/26.
//

import SwiftUI

public struct NoExitView<Media: View>: View {
    let spendableBalance: UInt64
    let isProcessing: Bool
    let onStartExit: () -> Void
    /// nil while no estimate has been attempted yet (loading); `.unavailable`
    /// when bark could not price the move, which never blocks the start.
    let costEstimate: ExitCostEstimateOutcome?
    /// Spendable pieces a forced move cannot take (below the dust limit or
    /// otherwise not relayable). They are not in `spendableBalance`.
    let unmovable: ExitUnmovableVtxos?
    let isConnectedToServer: Bool
    let hasOngoingRefresh: Bool
    /// Human-readable time until the earliest refresh the server holds a
    /// scheduled refresh for, nil when there is none. Advisory only, like
    /// `hasOngoingRefresh`: a scheduled refresh cannot be cancelled from the app, and
    /// the server runs it over an exiting VTXO unless the exit has confirmed
    /// by then (Features/Scheduled_Refresh.md §3.4).
    let scheduledRefreshIn: String?
    let onGoToBalance: (() -> Void)?
    let media: Media

    @State private var acknowledgedTakesTime = false
    @State private var acknowledgedCannotCancel = false
    @State private var acknowledgedFees = false
    @State private var acknowledgedHourlyCheckin = false

    public init(
        spendableBalance: UInt64,
        isProcessing: Bool,
        onStartExit: @escaping () -> Void,
        costEstimate: ExitCostEstimateOutcome?,
        unmovable: ExitUnmovableVtxos? = nil,
        isConnectedToServer: Bool,
        hasOngoingRefresh: Bool = false,
        scheduledRefreshIn: String? = nil,
        onGoToBalance: (() -> Void)? = nil,
        @ViewBuilder media: () -> Media
    ) {
        self.spendableBalance = spendableBalance
        self.isProcessing = isProcessing
        self.onStartExit = onStartExit
        self.costEstimate = costEstimate
        self.unmovable = unmovable
        self.isConnectedToServer = isConnectedToServer
        self.hasOngoingRefresh = hasOngoingRefresh
        self.scheduledRefreshIn = scheduledRefreshIn
        self.onGoToBalance = onGoToBalance
        self.media = media()
    }
    
    private var allAcknowledged: Bool {
        acknowledgedTakesTime && acknowledgedCannotCancel && acknowledgedFees && acknowledgedHourlyCheckin
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            media
                .frame(maxWidth: .infinity, maxHeight: 300)
                .cornerRadius(25)
                .clipped()
            
            // Icon and title
            VStack(alignment: .leading, spacing: 10) {
                Text(String(localized: "action_start_forced_move", defaultValue: "Start a forced move", bundle: .module))
                    .font(.system(.title, design: .serif))

                Text(String(localized: "balance_emergency_move_help", defaultValue: "A forced move lets you pull your bitcoin to Savings on your own, without the server. It’s for emergencies only.", bundle: .module))
                    .font(.title3)
                    .foregroundColor(.secondary)
                    .lineSpacing(6)
            }
            
            if spendableBalance > 0 {
                // Amount card
                /*
                VStack(spacing: 6) {
                    Text(String(localized: "balance_amount_to_recover", defaultValue: "Amount to move", bundle: .module))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    
                    Text(BitcoinFormatter.shared.formatAmount(spendableBalance))
                        .font(.title)
                        .fontWeight(.bold)
                        .foregroundColor(.primary)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color(.systemGray6))
                .cornerRadius(12)
                */
                
                // Connection status info box
                if isConnectedToServer {
                    VStack(alignment: .leading, spacing: 15) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(String(localized: "balance_forced_move_server_connected_title", defaultValue: "Before you start", bundle: .module))
                                .font(.title3)
                                .fontWeight(.semibold)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Text(String(localized: "balance_forced_move_server_connected", defaultValue: "There's a faster, cheaper way to move to Savings in the balance view.", bundle: .module))
                                .font(.body)
                                .foregroundColor(.white)
                                .fontWeight(.medium)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            
                            Text(String(localized: "balance_forced_move_emergencies_only", defaultValue: "Use a forced move only if the server won't cooperate.", bundle: .module))
                                .font(.body)
                                .foregroundColor(.white)
                                .fontWeight(.medium)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if let onGoToBalance {
                            Button(action: onGoToBalance) {
                                Text(String(localized: "button_view_balance_details", defaultValue: "View balance", bundle: .module))
                                    .font(.body)
                                    .fontWeight(.medium)
                                    .foregroundColor(Color.Arke.gold4)
                                    .padding(.horizontal, 4)
                            }
                            .tint(Color.Arke.gold)
                            .buttonStyle(.glassProminent)
                            .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 20)
                    .background {
                        RoundedRectangle(cornerRadius: 20)
                            .fill(Color.Arke.purple)
                    }
                }
                
                // Ongoing refresh note. Advisory only — a lingering refresh
                // must never block the forced move (exit fails open, see
                // Exit_Refresh_Coordination.md).
                if hasOngoingRefresh {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "balance_forced_move_refresh_in_progress_title", defaultValue: "Refresh in progress", bundle: .module))
                            .font(.title3)
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Text(String(localized: "balance_forced_move_refresh_in_progress", defaultValue: "There’s a pending refresh. If you start a forced move now, it may get cancelled by the refresh. Best to wait.", bundle: .module))
                            .font(.body)
                            .fontWeight(.medium)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 20)
                    .background {
                        RoundedRectangle(cornerRadius: 20)
                            .fill(Color.Arke.purple)
                    }
                }

                // Scheduled refresh note. Advisory as well: the app cannot cancel
                // a scheduled refresh, and the server runs it over an exiting VTXO
                // unless the exit confirmed first.
                if let scheduledRefreshIn, !hasOngoingRefresh {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "balance_forced_move_refresh_scheduled_title", defaultValue: "Refresh scheduled", bundle: .module))
                            .font(.title3)
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Text(String(localized: "balance_forced_move_refresh_scheduled %@", defaultValue: "A refresh is scheduled in about \(scheduledRefreshIn). If a forced move started now has not confirmed by then, the refresh cancels it and your funds stay in your payments balance. Waiting until the refresh is done avoids that.", bundle: .module))
                            .font(.body)
                            .fontWeight(.medium)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 20)
                    .background {
                        RoundedRectangle(cornerRadius: 20)
                            .fill(Color.Arke.purple)
                    }
                }

                // Exit cost estimate card: bark's two legs, the note that the
                // cost could not be priced, or the known rows with a spinner
                // while the first estimate runs.
                switch costEstimate {
                case .estimated(let estimate):
                    ExitCostEstimateCard(
                        spendableBalance: spendableBalance,
                        estimate: estimate,
                        unmovable: unmovable
                    )
                case .unavailable:
                    ExitCostUnavailableCard()
                case nil:
                    ExitCostLoadingCard(spendableBalance: spendableBalance, unmovable: unmovable)
                }
                
                // Icon and title
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 8) {
                        CheckableWarningItem(
                            isChecked: $acknowledgedTakesTime,
                            text: String(localized: "message_forced_move_duration", defaultValue: "A forced move can take 10+ hours", bundle: .module)
                        )
                        
                        CheckableWarningItem(
                            isChecked: $acknowledgedCannotCancel,
                            text: String(localized: "message_cannot_cancel", defaultValue: "It cannot be cancelled", bundle: .module)
                        )
                        
                        CheckableWarningItem(
                            isChecked: $acknowledgedFees,
                            text: String(localized: "balance_final_step_fee", defaultValue: "Fees may be quite large", bundle: .module)
                        )
                        
                        CheckableWarningItem(
                            isChecked: $acknowledgedHourlyCheckin,
                            text: String(localized: "message_hourly_checkin_required", defaultValue: "You will need to check in once per hour until completion", bundle: .module)
                        )
                    }
                    .lineSpacing(6)
                }
                
                // Start button
                Button {
                    onStartExit()
                } label: {
                    if costEstimate?.blocksStart == true {
                        Label(String(localized: "button_insufficient_balance", defaultValue: "Insufficient Balance", bundle: .module), systemImage: "exclamationmark.triangle")
                            .font(.system(size: 21, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 20)
                    } else {
                        Text(L10n.buttonStart)
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(Color.Arke.gold4)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 20)
                    }
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .tint(costEstimate?.blocksStart == true ? .red : Color.Arke.gold)
                // An unaffordable estimate blocks; a missing or failed one
                // does not (DECIDED 2026-10-19: a forced move is a recovery
                // action, a thrown estimate never blocks it).
                .disabled(spendableBalance == 0 || isProcessing || costEstimate?.blocksStart == true || !allAcknowledged)
            } else if let unmovable, unmovable.count > 0 {
                // Everything spendable is below the dust limit. bark's
                // entire-wallet start would report success and start nothing,
                // so there is no Start button here; the scheduled refresh
                // renews these coins (DECIDED 2026-12-21 copy ruling).
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "balance_forced_move_nothing_movable_title", defaultValue: "Nothing a forced move can take", bundle: .module))
                        .font(.title3)
                        .fontWeight(.semibold)
                    Text(String(localized: "balance_forced_move_nothing_movable", defaultValue: "Your \(BitcoinFormatter.shared.formatAmount(Int(unmovable.totalSats))) are below the exit threshold. The scheduled refresh handles amounts this small.", bundle: .module))
                        .font(.body)
                        .foregroundColor(.secondary)
                }
                .padding(.top, 10)
            } else {
                Text(String(localized: "balance_no_bitcoin_payments", defaultValue: "You don't have any bitcoin in your payments balance to move.", bundle: .module))
                    .font(.title3)
                    .foregroundColor(.primary)
                    .padding(.top, 10)
            }
            
            Spacer()
        }
    }
}

struct CheckableWarningItem: View {
    @Binding var isChecked: Bool
    let text: String
    
    var body: some View {
        Button {
            isChecked.toggle()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(isChecked ? Color.Arke.green : .primary.opacity(0.15))

                Text(text)
                    .font(.title3)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.leading)
                
                Spacer()
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ExitCostRow: View {
    let label: String
    let value: String
    var color: Color = .primary
    
    var body: some View {
        HStack {
            Text(label)
                .font(.body)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.body)
                .foregroundColor(color)
        }
    }
}

// MARK: - Supporting Types

/// bark's pricing of a forced move, as `estimateEmergencyExitFee` splits
/// it: the fees to broadcast the exit transactions now and the claim fee
/// taken from the moved amount later. Bark-free so the package can render
/// and preview it; the mapping from the FFI type lives in Shared.
public struct ExitCostEstimate: Equatable, Sendable {
    /// CPFP fees to broadcast every exit transaction that is not confirmed
    /// yet, with bark's fee margin already applied. Paid now from the
    /// confirmed onchain (Savings) balance.
    public let broadcastFeeSats: UInt64
    /// Fee of the single batched transaction that later claims the matured
    /// exit outputs. Deducted from the moved amount, never from Savings.
    public let claimFeeSats: UInt64
    /// Fee rate the broadcast leg was priced at, before the margin.
    public let feeRateSatPerVb: UInt64
    /// Exit transactions that still need broadcasting; confirmed tree
    /// transactions and packages already in the mempool are not counted.
    public let transactionsToBroadcast: Int
    /// The confirmed onchain balance at estimate time. Unconfirmed funds do
    /// not count: bark funds the CPFP children from confirmed coins only.
    public let confirmedOnchainBalanceSats: UInt64

    public init(
        broadcastFeeSats: UInt64,
        claimFeeSats: UInt64,
        feeRateSatPerVb: UInt64,
        transactionsToBroadcast: Int,
        confirmedOnchainBalanceSats: UInt64
    ) {
        self.broadcastFeeSats = broadcastFeeSats
        self.claimFeeSats = claimFeeSats
        self.feeRateSatPerVb = feeRateSatPerVb
        self.transactionsToBroadcast = transactionsToBroadcast
        self.confirmedOnchainBalanceSats = confirmedOnchainBalanceSats
    }

    public var totalFeeSats: UInt64 {
        broadcastFeeSats + claimFeeSats
    }

    /// Whether confirmed Savings cover the broadcast leg. Only that leg is
    /// paid from Savings; the claim fee comes out of the moved amount, so it
    /// is not part of the compare. The margin is already in the number.
    public var canAfford: Bool {
        confirmedOnchainBalanceSats >= broadcastFeeSats
    }

    /// What Savings is missing to start, zero when affordable.
    public var shortfall: UInt64 {
        canAfford ? 0 : broadcastFeeSats - confirmedOnchainBalanceSats
    }
}

/// Spendable VTXOs a forced move leaves behind: below the dust limit, or
/// reported by bark as not relayable. Shown as one line so the amount the
/// card prices and the amount that will move are the same number.
public struct ExitUnmovableVtxos: Equatable, Sendable {
    public let count: Int
    public let totalSats: UInt64

    public init(count: Int, totalSats: UInt64) {
        self.count = count
        self.totalSats = totalSats
    }
}

/// The result of asking bark for the cost. A failed estimate is a distinct
/// state so the screen can say so without blocking the move.
public enum ExitCostEstimateOutcome: Equatable, Sendable {
    case estimated(ExitCostEstimate)
    /// bark threw (unknown, exited, spent or swept VTXO, chain source down,
    /// FFI error). The move stays available; only the number is missing.
    case unavailable

    public var estimate: ExitCostEstimate? {
        if case .estimated(let estimate) = self { return estimate }
        return nil
    }

    /// True only for an estimate Savings cannot pay for. DECIDED 2026-10-19:
    /// an estimate that could not be made never blocks a forced move.
    public var blocksStart: Bool {
        if case .estimated(let estimate) = self { return !estimate.canAfford }
        return false
    }
}

// MARK: - Previews

#Preview("Can Afford") {
    // ScrollView mirrors the real call site (ExitView_iOS); without it the
    // fixed preview height compresses and truncates the text
    ScrollView {
        NoExitView(
            spendableBalance: 100000,
            isProcessing: false,
            onStartExit: {},
            costEstimate: .estimated(ExitCostEstimate(
                broadcastFeeSats: 12000,
                claimFeeSats: 1500,
                feeRateSatPerVb: 8,
                transactionsToBroadcast: 4,
                confirmedOnchainBalanceSats: 50000
            )),
            isConnectedToServer: true,
            onGoToBalance: {}
        ) {
            Image("exit")
                .resizable()
                .aspectRatio(contentMode: .fill)
        }
        .padding()
    }
}
#Preview("Cannot Afford") {
    ScrollView {
        NoExitView(
            spendableBalance: 100000,
            isProcessing: false,
            onStartExit: {},
            costEstimate: .estimated(ExitCostEstimate(
                broadcastFeeSats: 12000,
                claimFeeSats: 1500,
                feeRateSatPerVb: 8,
                transactionsToBroadcast: 4,
                confirmedOnchainBalanceSats: 10000
            )),
            isConnectedToServer: false
        ) {
            Image("exit")
                .resizable()
                .aspectRatio(contentMode: .fill)
        }
        .padding()
    }
}

#Preview("Ongoing Refresh") {
    ScrollView {
        NoExitView(
            spendableBalance: 100000,
            isProcessing: false,
            onStartExit: {},
            costEstimate: .estimated(ExitCostEstimate(
                broadcastFeeSats: 12000,
                claimFeeSats: 1500,
                feeRateSatPerVb: 8,
                transactionsToBroadcast: 4,
                confirmedOnchainBalanceSats: 50000
            )),
            isConnectedToServer: true,
            hasOngoingRefresh: true
        ) {
            Image("exit")
                .resizable()
                .aspectRatio(contentMode: .fill)
        }
        .padding()
    }
}

#Preview("No Estimate Yet") {
    ScrollView {
        NoExitView(
            spendableBalance: 100000,
            isProcessing: false,
            onStartExit: {},
            costEstimate: nil,
            isConnectedToServer: true
        ) {
            Image("exit")
                .resizable()
                .aspectRatio(contentMode: .fill)
        }
        .padding()
    }
}

#Preview("Dust Left Behind") {
    ScrollView {
        NoExitView(
            spendableBalance: 182519,
            isProcessing: false,
            onStartExit: {},
            costEstimate: .estimated(ExitCostEstimate(
                broadcastFeeSats: 12000,
                claimFeeSats: 1500,
                feeRateSatPerVb: 8,
                transactionsToBroadcast: 9,
                confirmedOnchainBalanceSats: 50000
            )),
            unmovable: ExitUnmovableVtxos(count: 5, totalSats: 282),
            isConnectedToServer: true
        ) {
            Image("exit")
                .resizable()
                .aspectRatio(contentMode: .fill)
        }
        .padding()
    }
}

#Preview("Only Dust") {
    ScrollView {
        NoExitView(
            spendableBalance: 0,
            isProcessing: false,
            onStartExit: {},
            costEstimate: nil,
            unmovable: ExitUnmovableVtxos(count: 5, totalSats: 282),
            isConnectedToServer: true
        ) {
            Image("exit")
                .resizable()
                .aspectRatio(contentMode: .fill)
        }
        .padding()
    }
}

#Preview("Estimate Unavailable") {
    ScrollView {
        NoExitView(
            spendableBalance: 100000,
            isProcessing: false,
            onStartExit: {},
            costEstimate: .unavailable,
            isConnectedToServer: false
        ) {
            Image("exit")
                .resizable()
                .aspectRatio(contentMode: .fill)
        }
        .padding()
    }
}

