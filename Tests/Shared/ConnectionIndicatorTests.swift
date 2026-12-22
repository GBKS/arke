//
//  ConnectionIndicatorTests.swift
//  Arké
//
//  When the Activity connection icon may show during launch
//  (Docs/Features/Offline_Experience.md §1).
//

import Testing
import ArkeUI

struct ConnectionIndicatorTests {
    @Test("No verdict yet: hidden until the launch wait runs out")
    func undecided() {
        let status = ConnectionStatus()
        #expect(!status.showsLaunchIndicator(waitExpired: false))
        #expect(status.showsLaunchIndicator(waitExpired: true))
    }

    @Test("A failed handshake shows at once")
    func failed() {
        var status = ConnectionStatus()
        status.markDisconnected(error: "unreachable")
        #expect(status.showsLaunchIndicator(waitExpired: false))
    }

    @Test("A connected server stays hidden, even after the wait")
    func connected() {
        var status = ConnectionStatus()
        status.markConnected()
        #expect(!status.showsLaunchIndicator(waitExpired: true))
    }

    @Test("Losing the server after a success shows, even without a message")
    func lostAfterSuccess() {
        var status = ConnectionStatus()
        status.markConnected()
        status.markDisconnected()
        #expect(status.showsLaunchIndicator(waitExpired: false))
    }

    @Test("Clearing the verdict leaves the next wallet undecided and keeps the device role")
    func cleared() {
        var status = ConnectionStatus(isReadOnlyMode: true, readOnlyReason: .notPrimary)
        status.markDisconnected(error: "unreachable")
        status.clearVerdict()
        #expect(!status.hasConnectionVerdict)
        #expect(status.isReadOnlyMode)
        #expect(status.readOnlyReason == .notPrimary)
    }

    @Test("Read-only mode shows at once")
    func readOnly() {
        #expect(ConnectionStatus(isReadOnlyMode: true).showsLaunchIndicator(waitExpired: false))
    }
}
