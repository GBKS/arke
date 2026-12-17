//
//  ExpiryNoticeDismissalsTests.swift
//  ArkéTests
//
//  What dismissing the denied-permission expiry notice means: the calm
//  notice is acknowledged for good, the urgent one snoozed for a day, a
//  granted permission resets both, and the calm acknowledgement never
//  hides the urgent notice (Docs/Features/Expiry_Reminder_Permission_Banner.md §2.9).
//

import Testing
import Foundation

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Expiry Notice Dismissals Tests")
struct ExpiryNoticeDismissalsTests {

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let calm = ExpiryReminderNotice.renewal(blocksUntilReminder: 3_672)
    private static let urgent = ExpiryReminderNotice.dueCoins(amountSats: 48_954, blocksUntilEarliestExpiry: 210)

    @Test("Nothing dismissed: both notices show")
    func freshShowsBoth() {
        let dismissals = ExpiryNoticeDismissals()
        #expect(!dismissals.hides(Self.calm, now: Self.now))
        #expect(!dismissals.hides(Self.urgent, now: Self.now))
    }

    @Test("'Got it' hides the calm notice for good, and never the urgent one")
    func acknowledgementIsForGoodAndCalmOnly() {
        var dismissals = ExpiryNoticeDismissals()
        dismissals.dismiss(Self.calm, now: Self.now)
        #expect(dismissals.hides(Self.calm, now: Self.now))
        #expect(dismissals.hides(Self.calm, now: Self.now.addingTimeInterval(400 * 24 * 60 * 60)))
        #expect(!dismissals.hides(Self.urgent, now: Self.now))
    }

    @Test("'Not now' hides the urgent notice for a day, and not the calm one")
    func snoozeIsADay() {
        var dismissals = ExpiryNoticeDismissals()
        dismissals.dismiss(Self.urgent, now: Self.now)
        #expect(dismissals.hides(Self.urgent, now: Self.now))
        #expect(dismissals.hides(Self.urgent, now: Self.now.addingTimeInterval(23 * 60 * 60)))
        #expect(!dismissals.hides(Self.urgent, now: Self.now.addingTimeInterval(24 * 60 * 60)))
        #expect(!dismissals.hides(Self.calm, now: Self.now))
    }

    @Test("A permission seen granted forgets both dismissals")
    func grantResetsBoth() {
        var dismissals = ExpiryNoticeDismissals()
        dismissals.dismiss(Self.calm, now: Self.now)
        dismissals.dismiss(Self.urgent, now: Self.now)
        dismissals.permissionGranted()
        #expect(dismissals == ExpiryNoticeDismissals())
    }

    @Test("Pruning drops only an expired snooze and reports whether it did")
    func pruneDropsExpiredSnooze() {
        var dismissals = ExpiryNoticeDismissals()
        dismissals.dismiss(Self.urgent, now: Self.now)
        dismissals.dismiss(Self.calm, now: Self.now)
        #expect(dismissals.prune(now: Self.now.addingTimeInterval(60)) == false)
        #expect(dismissals.prune(now: Self.now.addingTimeInterval(24 * 60 * 60)) == true)
        #expect(dismissals.dueCoinsSnoozedUntil == nil)
        #expect(dismissals.renewalAcknowledged)
        #expect(dismissals.prune(now: Self.now.addingTimeInterval(48 * 60 * 60)) == false)
    }

    @Test("Round trip through defaults; the empty value removes the key")
    func persistence() throws {
        let suite = "ExpiryNoticeDismissalsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "dismissals"

        var dismissals = ExpiryNoticeDismissals()
        dismissals.dismiss(Self.calm, now: Self.now)
        dismissals.dismiss(Self.urgent, now: Self.now)
        dismissals.save(to: defaults, key: key)
        #expect(ExpiryNoticeDismissals.load(from: defaults, key: key) == dismissals)

        dismissals.permissionGranted()
        dismissals.save(to: defaults, key: key)
        #expect(defaults.data(forKey: key) == nil)
        #expect(ExpiryNoticeDismissals.load(from: defaults, key: key) == ExpiryNoticeDismissals())

        defaults.set(Data("garbage".utf8), forKey: key)
        #expect(ExpiryNoticeDismissals.load(from: defaults, key: key) == ExpiryNoticeDismissals())
    }
}
