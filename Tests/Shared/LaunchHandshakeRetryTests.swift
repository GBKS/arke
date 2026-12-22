//
//  LaunchHandshakeRetryTests.swift
//  Arké
//
//  The bounded handshake retry of the first refresh after launch
//  (Docs/Initialization/Launch_Performance.md §4).
//

import Testing
#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@MainActor
struct LaunchHandshakeRetryTests {
    /// Runs the scripted results in order and reports how many were used
    private func run(_ results: [Bool?], delays: Int, dialTakes: Duration = .zero) async -> (Bool, Int) {
        var used = 0
        let succeeded = await WalletManager.attempt(
            retryDelays: Array(repeating: .zero, count: delays),
            budget: .seconds(8),
            elapsed: { dialTakes * used }
        ) {
            defer { used += 1 }
            return results[used]
        }
        return (succeeded, used)
    }

    @Test("A first success dials once")
    func firstSuccess() async {
        #expect(await run([true], delays: 2) == (true, 1))
    }

    @Test("A radio that comes up late is caught by a retry")
    func lateNetwork() async {
        #expect(await run([false, true], delays: 2) == (true, 2))
    }

    @Test("An unreachable server gives up after the last retry")
    func unreachable() async {
        #expect(await run([false, false, false], delays: 2) == (false, 3))
    }

    @Test("A dial that hangs past the budget is not repeated")
    func hangingDial() async {
        #expect(await run([false, true], delays: 2, dialTakes: .seconds(9)) == (false, 1))
    }

    @Test("The shipped delays fit the budget when dials fail at once")
    func shippedDelaysFit() {
        let total = WalletManager.openHandshakeRetryDelays.reduce(Duration.zero, +)
        #expect(total <= WalletManager.openHandshakeRetryBudget)
    }

    @Test("A wallet closed during the wait stops the attempts")
    func closedMeanwhile() async {
        #expect(await run([false, nil], delays: 2) == (false, 2))
    }

    @Test("A pass is stopped by a close, not by a wallet that was only opened headless")
    func closeDetection() {
        let manager = WalletManager(useMock: true)
        let generation = manager.closeGeneration
        #expect(!manager.isInitialized)
        #expect(!manager.walletClosed(since: generation))
        manager.closeGeneration += 1
        #expect(manager.walletClosed(since: generation))
    }
}
