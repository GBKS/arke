//
//  ExpiryReminderNoticeTests.swift
//  ArkéTests
//
//  The one decision behind the in-app notice that replaces a refresh
//  reminder iOS would not take: which permission states show it and what
//  each blocked reminder becomes. The table is
//  Docs/Features/Expiry_Reminder_Permission_Banner.md §2.2.
//

import Testing
import UserNotifications

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Expiry Reminder Notice Tests")
struct ExpiryReminderNoticeTests {

    private static func blocked(
        _ reminder: BlockedExpiryReminder.Reminder,
        _ authorization: UNAuthorizationStatus
    ) -> BlockedExpiryReminder {
        BlockedExpiryReminder(reminder: reminder, authorization: authorization)
    }

    @Test("A denied permission over due coins shows the urgent notice with the amount and the earliest expiry")
    func deniedOverDueCoinsIsUrgent() {
        let notice = ExpiryReminderNotice.resolve(
            Self.blocked(.unscheduledCoins(amountSats: 48_954, blocksUntilEarliestExpiry: 210), .denied)
        )
        #expect(notice == .dueCoins(amountSats: 48_954, blocksUntilEarliestExpiry: 210))
    }

    @Test("A coin already past its height keeps its non-positive lead; the view says 'now'")
    func pastExpiryKeepsTheSign() {
        let notice = ExpiryReminderNotice.resolve(
            Self.blocked(.unscheduledCoins(amountSats: 48_954, blocksUntilEarliestExpiry: -2_610), .denied)
        )
        #expect(notice == .dueCoins(amountSats: 48_954, blocksUntilEarliestExpiry: -2_610))
    }

    @Test("A denied permission over a renewal-only reminder shows the calm notice with the reminder's lead (B)")
    func deniedOverRenewalIsCalm() {
        let notice = ExpiryReminderNotice.resolve(Self.blocked(.renewal(blocksUntilReminder: 3_672), .denied))
        #expect(notice == .renewal(blocksUntilReminder: 3_672))
    }

    @Test("Undetermined is the system prompt's to resolve: no notice")
    func notDeterminedShowsNothing() {
        #expect(ExpiryReminderNotice.resolve(
            Self.blocked(.unscheduledCoins(amountSats: 48_954, blocksUntilEarliestExpiry: 210), .notDetermined)
        ) == nil)
        #expect(ExpiryReminderNotice.resolve(Self.blocked(.renewal(blocksUntilReminder: 3_672), .notDetermined)) == nil)
    }

    @Test("An authorized status is never a blocked reminder, and yields nothing if recorded")
    func authorizedShowsNothing() {
        for status in [UNAuthorizationStatus.authorized, .provisional, .ephemeral] {
            #expect(ExpiryReminderNotice.resolve(
                Self.blocked(.unscheduledCoins(amountSats: 5_000, blocksUntilEarliestExpiry: 100), status)
            ) == nil)
        }
    }

    @Test("No blocked reminder, no notice")
    func nilShowsNothing() {
        #expect(ExpiryReminderNotice.resolve(nil) == nil)
    }
}
