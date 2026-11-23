//
//  NotificationTapRoutingTests.swift
//  ArkéTests
//
//  NotificationRoute — the decision over a tapped notification's payload
//  and the screen it resolves to (Features/Notification_Tap_Routing.md).
//  Created by Assistant on 11/23/26.
//

import Testing
import Foundation
import ArkeUI

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Notification Tap Routing")
struct NotificationTapRoutingTests {

    // MARK: - Parsing relay pushes

    @Test("Relay arkoor push routes to a received payment with its count")
    func arkoorPush() {
        let route = NotificationRoute(
            userInfo: ["type": "mailbox_arkoor", "vtxo_count": 3, "checkpoint": "42", "mailbox_id": "ab"],
            categoryIdentifier: ""
        )
        #expect(route == .receivedPayment(count: 3))
    }

    @Test("Arkoor push with a missing or malformed count still routes, as one payment")
    func arkoorPushWithoutCount() {
        #expect(NotificationRoute(userInfo: ["type": "mailbox_arkoor"], categoryIdentifier: "") == .receivedPayment(count: 1))
        #expect(NotificationRoute(userInfo: ["type": "mailbox_arkoor", "vtxo_count": "2"], categoryIdentifier: "") == .receivedPayment(count: 2))
        #expect(NotificationRoute(userInfo: ["type": "mailbox_arkoor", "vtxo_count": 0], categoryIdentifier: "") == .receivedPayment(count: 1))
    }

    @Test("Lightning pushes route by type and carry the success flag")
    func lightningPushes() {
        #expect(NotificationRoute(userInfo: ["type": "mailbox_incoming_lightning_payment", "amount_sat": 500], categoryIdentifier: "") == .incomingLightningPayment)
        #expect(NotificationRoute(userInfo: ["type": "mailbox_lightning_send_finished", "success": true], categoryIdentifier: "") == .lightningSendFinished(success: true))
        #expect(NotificationRoute(userInfo: ["type": "mailbox_lightning_send_finished", "success": false], categoryIdentifier: "") == .lightningSendFinished(success: false))
        #expect(NotificationRoute(userInfo: ["type": "mailbox_lightning_send_finished"], categoryIdentifier: "") == .lightningSendFinished(success: false))
    }

    @Test("Silent relay types and unknown payloads carry no route")
    func unroutablePayloads() {
        #expect(NotificationRoute(userInfo: ["type": "mailbox_round_participation_completed"], categoryIdentifier: "") == nil)
        #expect(NotificationRoute(userInfo: ["type": "mailbox_recovery_vtxo_ids"], categoryIdentifier: "") == nil)
        #expect(NotificationRoute(userInfo: ["type": "mailbox_auth_refresh"], categoryIdentifier: "") == nil)
        #expect(NotificationRoute(userInfo: ["ck": ["x": 1]], categoryIdentifier: "") == nil)
        #expect(NotificationRoute(userInfo: [:], categoryIdentifier: "SOMETHING_ELSE") == nil)
    }

    // MARK: - Parsing local notifications

    @Test("Exit check-in routes by its action key and by category alone")
    func exitCheckIn() {
        #expect(NotificationRoute(userInfo: ["action": "check_exit_progress", "checkNumber": 2], categoryIdentifier: "EXIT_PROGRESS") == .exitCheckIn)
        #expect(NotificationRoute(userInfo: ["action": "check_exit_progress"], categoryIdentifier: "") == .exitCheckIn)
        #expect(NotificationRoute(userInfo: [:], categoryIdentifier: "EXIT_PROGRESS") == .exitCheckIn)
    }

    @Test("Refresh reminder and new-device notifications route by category")
    func categoryOnlyLocals() {
        #expect(NotificationRoute(userInfo: [:], categoryIdentifier: "VTXO_REFRESH") == .vtxoRefresh)
        #expect(NotificationRoute(userInfo: [:], categoryIdentifier: "DEVICE_LINKED") == .deviceLinked)
    }

    // MARK: - Resolving targets

    private let deliveredAt = Date(timeIntervalSince1970: 1_800_000_000)

    private func tx(_ txid: String, _ type: TransactionTypeEnum, minutesBeforeDelivery: Int, paymentHash: String? = nil) -> TransactionModel {
        TransactionModel(
            txid: txid, movementId: nil, type: type, amount: 1000,
            date: deliveredAt.addingTimeInterval(TimeInterval(-minutesBeforeDelivery * 60)),
            status: .confirmed, address: nil, paymentHash: paymentHash
        )
    }

    private func resolve(_ route: NotificationRoute, _ transactions: [TransactionModel]) -> NotificationTapTarget {
        route.resolveTarget(transactions: transactions, deliveredAt: deliveredAt)
    }

    @Test("One received VTXO opens the newest received transaction, skipping newer sends")
    func singleReceiveOpensNewestReceive() {
        let newestSend = tx("send", .sent, minutesBeforeDelivery: 1)
        let receive = tx("recv", .received, minutesBeforeDelivery: 2)
        let older = tx("old", .received, minutesBeforeDelivery: 50)
        #expect(resolve(.receivedPayment(count: 1), [newestSend, receive, older]) == .transaction(receive))
    }

    @Test("Several received VTXOs land on the Activity list")
    func multipleReceivesLandOnActivity() {
        let receive = tx("recv", .received, minutesBeforeDelivery: 1)
        #expect(resolve(.receivedPayment(count: 2), [receive]) == .activity)
    }

    @Test("A receive with no transaction yet falls back to Activity")
    func receiveWithoutDataFallsBack() {
        #expect(resolve(.receivedPayment(count: 1), []) == .activity)
        #expect(resolve(.receivedPayment(count: 1), [tx("s", .sent, minutesBeforeDelivery: 1)]) == .activity)
    }

    @Test("A newest receive older than the freshness window is not the announced one")
    func staleReceiveFallsBack() {
        // The refresh has not brought the new payment in yet (or the push
        // was delayed for hours): showing a two-day-old receive would be
        // wrong, the list is the honest answer.
        let twoDaysOld = tx("old", .received, minutesBeforeDelivery: 2 * 24 * 60)
        #expect(resolve(.receivedPayment(count: 1), [twoDaysOld]) == .activity)

        let justInside = tx("edge", .received, minutesBeforeDelivery: 59)
        #expect(resolve(.receivedPayment(count: 1), [justInside]) == .transaction(justInside))
    }

    @Test("A receive dated after delivery (clock skew) is still accepted")
    func receiveAfterDeliveryAccepted() {
        let skewed = TransactionModel(
            txid: "skew", movementId: nil, type: .received, amount: 1,
            date: deliveredAt.addingTimeInterval(120), status: .confirmed, address: nil
        )
        #expect(resolve(.receivedPayment(count: 1), [skewed]) == .transaction(skewed))
    }

    @Test("Lightning send finished opens the newest outgoing transaction with a payment hash")
    func lightningSendPicksOutgoingWithHash() {
        let lightningReceive = tx("ln-in", .received, minutesBeforeDelivery: 1, paymentHash: "aa")
        let plainArkSend = tx("ark-send", .sent, minutesBeforeDelivery: 2)
        let pendingLightningSend = tx("ln-out", .pending, minutesBeforeDelivery: 3, paymentHash: "bb")
        #expect(resolve(.lightningSendFinished(success: true), [lightningReceive, plainArkSend, pendingLightningSend]) == .transaction(pendingLightningSend))
    }

    @Test("Lightning send finished with no fresh matching send falls back to Activity")
    func lightningSendWithoutMatchFallsBack() {
        let onlyReceive = tx("ln-in", .received, minutesBeforeDelivery: 1, paymentHash: "aa")
        #expect(resolve(.lightningSendFinished(success: false), [onlyReceive]) == .activity)

        let staleSend = tx("ln-old", .sent, minutesBeforeDelivery: 3 * 60, paymentHash: "cc")
        #expect(resolve(.lightningSendFinished(success: true), [staleSend]) == .activity)
    }

    @Test("Incoming Lightning opens the claimed receive, preferring one with a payment hash")
    func incomingLightningOpensClaimedReceive() {
        // Claimed before the tap (the usual foreground case)
        let arkReceive = tx("ark-in", .received, minutesBeforeDelivery: 1)
        let lightningReceive = tx("ln-in", .received, minutesBeforeDelivery: 2, paymentHash: "aa")
        let send = tx("send", .sent, minutesBeforeDelivery: 0, paymentHash: "bb")
        #expect(resolve(.incomingLightningPayment, [send, arkReceive, lightningReceive]) == .transaction(lightningReceive))

        // A fresh receive without a hash is still the best candidate
        #expect(resolve(.incomingLightningPayment, [send, arkReceive]) == .transaction(arkReceive))
    }

    @Test("Incoming Lightning not yet claimed falls back to Activity")
    func incomingLightningUnclaimedFallsBack() {
        let stale = tx("old", .received, minutesBeforeDelivery: 3 * 60, paymentHash: "aa")
        #expect(resolve(.incomingLightningPayment, [stale]) == .activity)
        #expect(resolve(.incomingLightningPayment, []) == .activity)
    }

    @Test("Static routes resolve without transaction data")
    func staticRoutes() {
        #expect(resolve(.exitCheckIn, []) == .exit)
        #expect(resolve(.vtxoRefresh, []) == .balance)
        #expect(resolve(.deviceLinked, []) == .linkedDevices)
    }

    @Test("Only the payment routes wait for refreshed transactions")
    func refreshGate() {
        #expect(NotificationRoute.receivedPayment(count: 1).needsRefreshedTransactions)
        #expect(NotificationRoute.lightningSendFinished(success: true).needsRefreshedTransactions)
        #expect(NotificationRoute.incomingLightningPayment.needsRefreshedTransactions)
        #expect(!NotificationRoute.exitCheckIn.needsRefreshedTransactions)
        #expect(!NotificationRoute.vtxoRefresh.needsRefreshedTransactions)
        #expect(!NotificationRoute.deviceLinked.needsRefreshedTransactions)
    }

    // MARK: - Router

    @Test("The router hands out a parked tap once and a later tap replaces an earlier one")
    @MainActor
    func routerTakeAndReplace() {
        let router = NotificationTapRouter()
        #expect(router.take() == nil)

        router.park(.vtxoRefresh, deliveredAt: deliveredAt)
        router.park(.exitCheckIn, deliveredAt: deliveredAt.addingTimeInterval(5))
        let tap = router.take()
        #expect(tap?.route == .exitCheckIn)
        #expect(tap?.deliveredAt == deliveredAt.addingTimeInterval(5))
        #expect(router.take() == nil)

        router.park(.deviceLinked, deliveredAt: deliveredAt)
        router.clear()
        #expect(router.pendingRoute == nil)
    }
}
