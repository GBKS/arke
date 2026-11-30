//
//  BalanceRefreshCardStateTests.swift
//  ArkéTests
//
//  The balance card's one decision: which state the refresh row shows and
//  whether it offers a CTA. Tests the choices, not the arithmetic.
//  See Docs/Features/Refresh_Deduplication.md §10 and Scheduled_Refresh.md §3.5.
//

import Testing

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Balance Refresh Card State Tests")
struct BalanceRefreshCardStateTests {

    private static let minimum = 330

    private static func resolve(
        hasActiveRefresh: Bool = false,
        checkHasRun: Bool = true,
        candidates: (amount: Int, count: Int) = (0, 0),
        heldBack: (amount: Int, count: Int) = (0, 0),
        blocksUntilScheduledRefresh: Int? = nil
    ) -> BalanceRefreshCardState {
        BalanceRefreshCardState.resolve(
            hasActiveRefresh: hasActiveRefresh,
            checkHasRun: checkHasRun,
            candidateAmountSats: candidates.amount,
            candidateCount: candidates.count,
            heldBackAmountSats: heldBack.amount,
            heldBackCount: heldBack.count,
            blocksUntilScheduledRefresh: blocksUntilScheduledRefresh,
            minimumSats: minimum
        )
    }

    @Test("Every candidate refused by the server: refused state, no CTA, never 'no refresh needed'")
    func allHeldBackIsRefused() {
        // The divergence incident: three refused VTXOs, nothing submittable.
        let state = Self.resolve(heldBack: (19_995, 3))
        #expect(state == .refused(amountSats: 19_995))
        #expect(!state.showsAction)
    }

    @Test("A sub-floor sibling does not mask the refusal")
    func dustSiblingDoesNotMaskRefused() {
        // bark lists dust VTXOs alongside must-refresh ones, so the refused
        // wallet commonly carries a sub-floor candidate too. Nothing can be
        // scheduled either way; the refusal is what the user needs to hear.
        let state = Self.resolve(candidates: (200, 1), heldBack: (19_995, 3))
        #expect(state == .refused(amountSats: 19_995))
        #expect(!state.showsAction)
    }

    @Test("Candidates under bark's dust floor get no CTA and say why")
    func belowFloorIsTooSmall() {
        let state = Self.resolve(candidates: (200, 1))
        #expect(state == .tooSmall(amountSats: 200, minimumSats: Self.minimum))
        #expect(!state.showsAction)
    }

    @Test("At the floor the CTA shows")
    func atFloorIsRefreshNow() {
        let state = Self.resolve(candidates: (Self.minimum, 1))
        #expect(state == .refreshNow(amountSats: Self.minimum))
        #expect(state.showsAction)
    }

    @Test("Mixed set: the submittable part wins and keeps the CTA")
    func mixedSetKeepsAction() {
        // One fresh VTXO plus refused ones: the user can still refresh the
        // fresh one; the held-back amount travels alongside in the data.
        let state = Self.resolve(candidates: (5_000, 1), heldBack: (19_995, 3))
        #expect(state == .refreshNow(amountSats: 5_000))
    }

    @Test("A refresh in flight outranks a refusal")
    func refreshingOutranksRefused() {
        let state = Self.resolve(hasActiveRefresh: true, heldBack: (19_995, 3))
        #expect(state == .refreshing)
    }

    @Test("Before the launch pass, unscheduled VTXOs read as scheduled refresh, not as a CTA")
    func unscheduledBeforePassIsScheduling() {
        let state = Self.resolve(checkHasRun: false, candidates: (5_000, 1))
        #expect(state == .scheduling)
        #expect(!state.showsAction)
    }

    @Test("A live scheduled refresh shows as scheduled and outranks unscheduled dust")
    func scheduledOutranksDust() {
        #expect(Self.resolve(blocksUntilScheduledRefresh: 3_000) == .scheduled(blocks: 3_000))
        #expect(Self.resolve(candidates: (200, 1), blocksUntilScheduledRefresh: 3_000) == .scheduled(blocks: 3_000))
    }

    @Test("A refusal outranks a scheduled refresh; a CTA outranks both")
    func refusedAndActionOutrankScheduled() {
        #expect(Self.resolve(heldBack: (19_995, 3), blocksUntilScheduledRefresh: 3_000) == .refused(amountSats: 19_995))
        #expect(Self.resolve(candidates: (5_000, 1), blocksUntilScheduledRefresh: 3_000) == .refreshNow(amountSats: 5_000))
    }

    @Test("Nothing submittable, nothing held back and no scheduled refresh is idle")
    func idle() {
        #expect(Self.resolve(blocksUntilScheduledRefresh: 0) == .idle)
        #expect(Self.resolve() == .idle)
    }
}
