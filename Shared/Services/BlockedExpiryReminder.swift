//
//  BlockedExpiryReminder.swift
//  Arke
//
//  The refresh reminder the service computed but could not arm because
//  the system notification permission stopped it, and the one decision
//  that turns it into an in-app notice. Pure so the decision table is a
//  unit test (Docs/Features/Expiry_Reminder_Permission_Banner.md §2.1, §2.2).
//

import Foundation
import UserNotifications

/// What `VTXORefreshService.scheduleNextRefreshNotification` would have
/// said, kept when iOS would not take the notification.
nonisolated struct BlockedExpiryReminder: Equatable {
    enum Reminder: Equatable {
        /// Source 1: coins bark calls due that nothing has in flight, at or
        /// above the floor. `blocksUntilEarliestExpiry` is at or below zero
        /// for a coin already past its expiry height.
        case unscheduledCoins(amountSats: Int, blocksUntilEarliestExpiry: Int)
        /// Source 2: the output of a server-run refresh that bark has not
        /// seen yet. Nothing to name; the lead is the reminder's own.
        case renewal(blocksUntilReminder: Int)
    }

    let reminder: Reminder
    /// The status the service saw when it stopped, so the decision below
    /// is a function of this value alone.
    let authorization: UNAuthorizationStatus
}

/// The in-app notice shown instead of the swallowed reminder.
nonisolated enum ExpiryReminderNotice: Equatable {
    /// Due coins nothing has in flight: the urgent notice, names the amount.
    case dueCoins(amountSats: Int, blocksUntilEarliestExpiry: Int)
    /// Only the renewal reminder was blocked: the calm notice, names the
    /// time within which the app must be opened again.
    case renewal(blocksUntilReminder: Int)

    /// A notice only for a denied permission. `notDetermined` belongs to
    /// the system prompt the service shows in the same call; an authorized
    /// status is never recorded as blocked, so it yields nothing even if
    /// it were.
    static func resolve(_ blocked: BlockedExpiryReminder?) -> ExpiryReminderNotice? {
        guard let blocked, blocked.authorization == .denied else { return nil }
        switch blocked.reminder {
        case .unscheduledCoins(let amountSats, let blocksUntilEarliestExpiry):
            return .dueCoins(amountSats: amountSats, blocksUntilEarliestExpiry: blocksUntilEarliestExpiry)
        case .renewal(let blocksUntilReminder):
            return .renewal(blocksUntilReminder: blocksUntilReminder)
        }
    }
}

/// What the user did with the notice (DECIDED 2026-12-17, §2.9): the calm
/// renewal notice is an acknowledgement and stays dismissed on this device;
/// the urgent due-coins notice is snoozed for a day, the reminder's own
/// grace unit. A permission seen granted resets both: the next denial is a
/// revisited choice and gets the notice once more. The calm acknowledgement
/// never hides the urgent notice.
nonisolated struct ExpiryNoticeDismissals: Equatable, Codable {
    static let snoozeInterval: TimeInterval = 24 * 60 * 60

    var renewalAcknowledged: Bool = false
    var dueCoinsSnoozedUntil: Date? = nil

    func hides(_ notice: ExpiryReminderNotice, now: Date) -> Bool {
        switch notice {
        case .renewal:
            return renewalAcknowledged
        case .dueCoins:
            guard let until = dueCoinsSnoozedUntil else { return false }
            return now < until
        }
    }

    mutating func dismiss(_ notice: ExpiryReminderNotice, now: Date) {
        switch notice {
        case .renewal:
            renewalAcknowledged = true
        case .dueCoins:
            dueCoinsSnoozedUntil = now.addingTimeInterval(Self.snoozeInterval)
        }
    }

    /// The permission was seen granted: forget both dismissals.
    mutating func permissionGranted() {
        renewalAcknowledged = false
        dueCoinsSnoozedUntil = nil
    }

    /// Drop an expired snooze. Returns whether anything changed.
    @discardableResult
    mutating func prune(now: Date) -> Bool {
        guard let until = dueCoinsSnoozedUntil, until <= now else { return false }
        dueCoinsSnoozedUntil = nil
        return true
    }

    // MARK: - Persistence

    /// Unreadable or missing data is "nothing dismissed": the notice shows.
    static func load(from defaults: UserDefaults, key: String) -> ExpiryNoticeDismissals {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(ExpiryNoticeDismissals.self, from: data) else {
            return ExpiryNoticeDismissals()
        }
        return decoded
    }

    func save(to defaults: UserDefaults, key: String) {
        if self == ExpiryNoticeDismissals() {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: key)
        }
    }
}
