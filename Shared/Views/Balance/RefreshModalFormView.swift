//
//  RefreshModalFormView.swift
//  Ark wallet prototype
//
//  Created by Christoph on 11/24/25.
//

import SwiftUI
import ArkeUI
import Bark

struct RefreshModalFormView: View {
    @Environment(WalletManager.self) private var walletManager
    var isLoading: Bool = false
    var amountToRefresh: Int?
    var vtxoIdsToRefresh: [String] = []
    /// Shown under the amount when a real coin is pulled forward so small
    /// coins can refresh with it (Scheduled_Refresh.md §3.11).
    var foldInNote: String?
    /// Replaces "not needed" when the card is in a state with nothing for the
    /// user to do (scheduled, refreshing, scheduling); Start stays disabled.
    var statusNote: String?
    /// bark's dust floor; when the candidate total is under it, Start is
    /// disabled and the form says why (Refresh_Deduplication.md §10).
    var minimumAmountSats: Int?
    let onConfirm: () -> Void
    let onCancel: () -> Void

    private var isBelowMinimum: Bool {
        guard !vtxoIdsToRefresh.isEmpty,
              let amount = amountToRefresh,
              let minimum = minimumAmountSats else {
            return false
        }
        return amount < minimum
    }

    var body: some View {
        VStack(spacing: 25) {
            #if os(iOS)
            LoopingVideoPlayer_iOS.aspectFill(videoName: "poolside", videoExtension: "mp4")
                .frame(maxWidth: .infinity, maxHeight: 250)
                .cornerRadius(25)
                .clipped()
                .overlay(alignment: .topTrailing) {
                    Button {
                        onCancel()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 30, height: 30)
                    }
                    .accessibilityLabel(L10n.buttonClose)
                    .buttonStyle(.bordered)
                    .clipShape(Circle())
                    .padding(.trailing, 8)
                    .padding(.top, 12)
                    .disabled(isLoading)
                }
            #elseif os(macOS)
            LoopingVideoPlayer.aspectFill(videoName: "poolside", videoExtension: "mp4")
                .frame(maxWidth: .infinity, maxHeight: 250)
                .cornerRadius(15)
                .clipped()
            #endif
            
            /*
            Image("board") // Using same image as boarding for now
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(maxWidth: .infinity, maxHeight: 250)
                .cornerRadius(25)
                .clipped()
                .overlay(alignment: .topTrailing) {
                    Button {
                        onCancel()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 30, height: 30)
                    }
                    .accessibilityLabel(L10n.buttonClose)
                    .buttonStyle(.bordered)
                    .clipShape(Circle())
                    .padding(.trailing, 8)
                    .padding(.top, 12)
                }
            */
            
            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    Text(String(localized: "action_refresh_payments", defaultValue: "Refresh payments balance"))
                        .font(.system(.title, design: .serif))
                    
                    Text(String(localized: "desc_maintenance_task", defaultValue: "This is a regular maintenance task to keep your balance active for fast and low-fee payments."))
                        .font(.title3)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(6)
                        .padding(.horizontal)
                    
                    if let statusNote {
                        Text(statusNote)
                            .font(.title3)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 16)
                            .padding(.horizontal)
                    } else if vtxoIdsToRefresh.isEmpty {
                        Text(String(localized: "balance_no_vtxos_to_refresh", defaultValue: "A refresh is not needed right now."))
                            .font(.title3)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 16)
                    } else if let amount = amountToRefresh, amount > 0 {
                        VStack(spacing: 8) {
                            Text(String(localized: "balance_amount_refreshing", defaultValue: "Amount to refresh"))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            
                            Text(BitcoinFormatter.shared.formatAmount(amount))
                                .font(.system(.title2, design: .rounded))
                                .fontWeight(.semibold)
                                .foregroundColor(.primary)
                            
                            VStack(spacing: 8) {
                                if isBelowMinimum, let minimum = minimumAmountSats {
                                    Text(String(localized: "balance_refresh_too_small_detail %@", defaultValue: "A refresh needs at least \(BitcoinFormatter.shared.formatAmount(minimum)) in total."))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal)
                                } else {
                                    Text(String(localized: "balance_amount_scheduled_note", defaultValue: "The server refreshes these coins on its own. You can still spend them in the meantime."))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal)
                                }

                                if let foldInNote, !isBelowMinimum {
                                    Text(foldInNote)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal)
                                }

                                // Fee estimate
                                if !vtxoIdsToRefresh.isEmpty && !isBelowMinimum {
                                    FeeEstimateView(input: vtxoIdsToRefresh) { vtxoIds in
                                        let estimate = try await walletManager.estimateRefreshFee(vtxoIds: vtxoIds)
                                        return estimate.feeSats
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding()
                        #if os(iOS)
                        .background(Color(.systemGray6))
                        #else
                        .background(Color(white: 0.949))
                        #endif
                        .cornerRadius(12)
                        .padding(.top, 8)
                    }
                }
            }
            
            Button {
                onConfirm()
            } label: {
                HStack(spacing: 12) {
                    if isLoading {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .scaleEffect(0.9)
                    }
                    Text(isLoading
                         ? String(localized: "status_scheduling_refresh", defaultValue: "Scheduling…")
                         : String(localized: "action_schedule_refresh", defaultValue: "Schedule"))
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(Color.Arke.gold4)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .tint(Color.Arke.gold)
            .disabled(isLoading || vtxoIdsToRefresh.isEmpty || isBelowMinimum || statusNote != nil)
        }
        .padding()
    }
}
