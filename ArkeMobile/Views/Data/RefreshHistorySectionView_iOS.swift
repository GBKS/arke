//
//  RefreshHistorySectionView_iOS.swift
//  Arké
//
//  Every refresh movement, newest first, for development: Activity hides
//  superseded, failed and free refreshes (Features/Scheduled_Refresh.md §3.6),
//  so X-Ray is where the full record lives.
//

import SwiftUI
import SwiftData
import ArkeUI

struct RefreshHistorySectionView_iOS: View {
    @Query(
        filter: #Predicate<PersistentTransaction> { transaction in
            transaction.subsystemCategory == "refresh"
        },
        sort: \PersistentTransaction.date,
        order: .reverse
    )
    private var refreshes: [PersistentTransaction]

    /// Rows past this many are summarised, not drawn; the list is a debug
    /// aid, not a scroll target.
    private let rowLimit = 40

    private var shown: [PersistentTransaction] {
        Array(refreshes.prefix(rowLimit))
    }

    private var hiddenFromActivityCount: Int {
        refreshes.filter {
            TransactionVisibility.isHiddenFromActivity(
                category: $0.category,
                status: $0.transactionStatus,
                fees: $0.fees
            )
        }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "data_refresh_history", defaultValue: "Refresh History"))
                        .font(.system(size: 24, design: .serif))

                    if !refreshes.isEmpty {
                        Text(String(
                            localized: "data_refresh_history_summary %lld %lld",
                            defaultValue: "\(refreshes.count) refreshes, \(hiddenFromActivityCount) hidden from Activity"
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }

                Spacer()
            }
            .padding(.horizontal)

            Divider()
                .padding(.top, 12)
                .padding(.horizontal)

            if refreshes.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "tray")
                        .foregroundStyle(.secondary)
                    Text(String(localized: "data_no_refreshes", defaultValue: "No refreshes yet"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 20)
                .padding(.horizontal)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.txid) { index, refresh in
                        RefreshHistoryRow(refresh: refresh)

                        if index < shown.count - 1 {
                            Divider()
                                .padding(.horizontal, 12)
                        }
                    }

                    if refreshes.count > rowLimit {
                        Text(String(
                            localized: "data_refresh_history_more %lld",
                            defaultValue: "\(refreshes.count - rowLimit) older refreshes not shown"
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                    }
                }
                .padding(.horizontal)
            }
        }
    }
}

private struct RefreshHistoryRow: View {
    let refresh: PersistentTransaction

    private var statusLabel: String {
        switch refresh.transactionStatus {
        case .pending:
            return String(localized: "status_pending", defaultValue: "Pending")
        case .confirmed:
            return String(localized: "status_completed", defaultValue: "Completed")
        case .failed:
            return String(localized: "status_failed", defaultValue: "Failed")
        case .cancelled:
            return String(localized: "status_cancelled", defaultValue: "Cancelled")
        }
    }

    private var statusColor: Color {
        switch refresh.transactionStatus {
        case .pending: return .orange
        case .confirmed: return Color.Arke.green
        case .failed, .cancelled: return .secondary
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(refresh.date, format: .dateTime.day().month(.abbreviated).hour().minute())
                        .font(.system(size: 15, weight: .semibold))

                    Text(statusLabel)
                        .font(.caption)
                        .foregroundStyle(statusColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(statusColor.opacity(0.2))
                        .cornerRadius(4)
                }

                // AttributedString, not String: only it applies the inflect markup
                Text(AttributedString(
                    localized: "data_refresh_row_inputs %lld",
                    defaultValue: "^[\(refresh.inputVtxoIds.count) input](inflect: true)"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(BitcoinFormatter.shared.formatAmount(refresh.amount))
                    .font(.system(size: 15, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                if let fees = refresh.fees, fees > 0 {
                    Text(String(
                        localized: "data_refresh_row_fee %@",
                        defaultValue: "Fee \(BitcoinFormatter.shared.formatAmount(fees))"
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Text(String(localized: "data_refresh_row_free", defaultValue: "Free"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 10)
    }
}
