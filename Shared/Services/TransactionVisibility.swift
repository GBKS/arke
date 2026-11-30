//
//  TransactionVisibility.swift
//  Arke
//
//  Which rows the Activity list hides. One pure rule, applied by the two
//  Activity lists only — WalletManager.transactions, Guard C, the balance
//  card and the X-Ray refresh history keep seeing every row
//  (Features/Scheduled_Refresh.md §3.6, DECIDED 2026-11-29).
//

import Foundation
import ArkeUI

nonisolated enum TransactionVisibility {

    /// Whether Activity hides this row.
    ///
    /// Refresh movements are maintenance, not payments. Since refreshes are
    /// scheduled with the server (Scheduled_Refresh.md), a wallet carries one
    /// pending refresh movement per scheduled refresh for weeks, a failed or cancelled
    /// one is the normal trace of a spend or a superseded scheduled refresh, and a
    /// completed refresh that cost nothing moved no money. The balance card
    /// carries the live state ("Refresh scheduled in ~N", "Refreshing") and
    /// X-Ray keeps the full list. The one refresh row Activity shows is a
    /// completed refresh that cost a fee, because that changed the balance
    /// (DECIDED 2026-11-30).
    static func isHiddenFromActivity(
        category: MovementCategory?,
        status: TransactionStatusEnum,
        fees: Int?
    ) -> Bool {
        guard category == .refresh else { return false }
        switch status {
        case .pending, .failed, .cancelled:
            return true
        case .confirmed:
            return (fees ?? 0) == 0
        }
    }
}
