//
//  NotificationTapRouting.swift
//  Arké
//
//  Where a tapped notification should take the user
//  (Features/Notification_Tap_Routing.md). The parser and the target
//  resolver are pure so they can be unit-tested; the router is the one
//  piece of state that carries a tap from the app delegate to
//  WalletView_iOS. It is state rather than a NotificationCenter post so a
//  cold-start tap is acted on once the wallet is open, not at the moment
//  of the tap when the handle is still closed.
//

import Foundation
import ArkeUI

/// What kind of notification was tapped, parsed from the request's
/// `userInfo` and category. Relay pushes carry a `type` string
/// (apns-sender.js `_buildMailboxNotification`); local notifications carry
/// either an `action` key (exit check-ins) or only a category.
nonisolated enum NotificationRoute: Equatable, Sendable {
    /// Relay `mailbox_arkoor`: an Ark payment arrived; `count` is `vtxo_count`.
    case receivedPayment(count: Int)
    /// Relay `mailbox_incoming_lightning_payment`: an invoice is being paid.
    case incomingLightningPayment
    /// Relay `mailbox_lightning_send_finished`.
    case lightningSendFinished(success: Bool)
    /// Local exit check-in reminder (`ExitProgressionNotifications`).
    case exitCheckIn
    /// Local VTXO refresh reminder (`VTXORefreshService`).
    case vtxoRefresh
    /// Local new-device notification (`DeviceLinkNotifications`).
    case deviceLinked

    /// Category identifiers set by the local notification schedulers.
    static let exitCategory = "EXIT_PROGRESS"
    static let vtxoRefreshCategory = "VTXO_REFRESH"
    static let deviceLinkedCategory = "DEVICE_LINKED"

    /// How far before the notification's delivery a matched payment may be
    /// dated. The payloads carry no transaction id, so the payment routes
    /// match by recency; a receive older than this is not the one the
    /// notification announced (the refresh did not bring it in yet, or the
    /// push was delayed for hours), and the Activity list is shown instead
    /// of an unrelated old payment.
    static let paymentFreshnessWindow: TimeInterval = 60 * 60

    /// Returns nil for payloads that carry no routable information; the
    /// tap then keeps the pre-existing behaviour (foreground only).
    init?(userInfo: [AnyHashable: Any], categoryIdentifier: String) {
        if let type = userInfo["type"] as? String {
            switch type {
            case "mailbox_arkoor":
                // The relay sends the count as a JSON number; be lenient
                // about its Swift bridging and about a missing field.
                let count: Int
                if let n = userInfo["vtxo_count"] as? Int {
                    count = n
                } else if let n = userInfo["vtxo_count"] as? NSNumber {
                    count = n.intValue
                } else if let s = userInfo["vtxo_count"] as? String, let n = Int(s) {
                    count = n
                } else {
                    count = 1
                }
                self = .receivedPayment(count: max(count, 1))
                return
            case "mailbox_incoming_lightning_payment":
                self = .incomingLightningPayment
                return
            case "mailbox_lightning_send_finished":
                let success: Bool
                if let b = userInfo["success"] as? Bool {
                    success = b
                } else if let n = userInfo["success"] as? NSNumber {
                    success = n.boolValue
                } else {
                    success = false
                }
                self = .lightningSendFinished(success: success)
                return
            default:
                break
            }
        }

        if let action = userInfo["action"] as? String, action == "check_exit_progress" {
            self = .exitCheckIn
            return
        }

        switch categoryIdentifier {
        case Self.exitCategory: self = .exitCheckIn
        case Self.vtxoRefreshCategory: self = .vtxoRefresh
        case Self.deviceLinkedCategory: self = .deviceLinked
        default: return nil
        }
    }

    /// Whether the destination depends on wallet data that a refresh may
    /// still be loading. The consumer awaits a refresh before resolving and
    /// retries once when nothing fresh enough turned up.
    var needsRefreshedTransactions: Bool {
        switch self {
        case .receivedPayment, .lightningSendFinished, .incomingLightningPayment: return true
        case .exitCheckIn, .vtxoRefresh, .deviceLinked: return false
        }
    }

    /// Picks the screen for this route. `transactions` must be newest
    /// first, which is how `TransactionService.transactions` is fetched.
    /// `deliveredAt` is when the notification reached the device; a
    /// candidate payment must not be older than `paymentFreshnessWindow`
    /// before it. Payloads carry no transaction identifiers, so the two
    /// payment routes match by recency and fall back to the Activity list.
    func resolveTarget(transactions: [TransactionModel], deliveredAt: Date) -> NotificationTapTarget {
        let oldestAcceptable = deliveredAt.addingTimeInterval(-Self.paymentFreshnessWindow)

        switch self {
        case .receivedPayment(let count):
            guard count == 1,
                  let newest = transactions.first(where: { $0.type == .received }),
                  newest.date >= oldestAcceptable else {
                return .activity
            }
            return .transaction(newest)

        case .lightningSendFinished:
            // A received Lightning payment also has a payment hash, so the
            // direction has to be checked, not just the hash.
            guard let newest = transactions.first(where: {
                ($0.type == .sent || $0.type == .pending) && $0.paymentHash != nil
            }), newest.date >= oldestAcceptable else {
                return .activity
            }
            return .transaction(newest)

        case .incomingLightningPayment:
            // The push announces an unclaimed invoice, but the refresh the
            // banner triggered usually claims it before the tap (device log
            // 2026-11-23: claimed twice before the tap). Prefer the newest
            // fresh receive that carries a payment hash; a fresh receive
            // without one is still more likely the announced payment than
            // not; nothing fresh means the claim is still pending.
            let fresh = transactions.filter { $0.type == .received && $0.date >= oldestAcceptable }
            if let lightning = fresh.first(where: { $0.paymentHash != nil }) {
                return .transaction(lightning)
            }
            if let any = fresh.first {
                return .transaction(any)
            }
            return .activity
        case .exitCheckIn:
            return .exit
        case .vtxoRefresh:
            return .balance
        case .deviceLinked:
            return .linkedDevices
        }
    }
}

/// The screen a consumed route lands on. Mapped onto `ActivityDestination`
/// by `WalletView_iOS`; kept separate so the resolver stays platform-free.
nonisolated enum NotificationTapTarget: Equatable, Sendable {
    case activity
    case transaction(TransactionModel)
    case exit
    case balance
    case linkedDevices
}

/// One slot carrying the most recent tap until the wallet UI can act on it.
/// Written by `AppDelegate_iOS` on the main thread, consumed and cleared by
/// `WalletView_iOS` once `WalletManager.isInitialized` is true, and cleared
/// by the app when `isInitialized` drops (deletion), so a tap parked for one
/// wallet is never applied to the next. A later tap replaces an unconsumed
/// earlier one; only the latest intent matters.
@MainActor
@Observable
final class NotificationTapRouter {
    static let shared = NotificationTapRouter()

    private(set) var pendingRoute: NotificationRoute?
    private(set) var pendingDeliveredAt: Date?

    init() {}

    func park(_ route: NotificationRoute, deliveredAt: Date) {
        pendingRoute = route
        pendingDeliveredAt = deliveredAt
    }

    /// Returns and clears the parked tap, if any.
    func take() -> (route: NotificationRoute, deliveredAt: Date)? {
        guard let route = pendingRoute else { return nil }
        let deliveredAt = pendingDeliveredAt ?? Date()
        clear()
        return (route, deliveredAt)
    }

    func clear() {
        pendingRoute = nil
        pendingDeliveredAt = nil
    }
}
