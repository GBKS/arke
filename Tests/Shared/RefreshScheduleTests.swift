//
//  RefreshScheduleTests.swift
//  ArkéTests
//
//  The height rule behind scheduled refreshes: which block a VTXO's refresh
//  is scheduled for, and when it goes to the next round instead.
//  See Docs/Features/Scheduled_Refresh.md §3.2–3.3.
//

import Testing
import Foundation
import Bark

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Refresh Schedule Tests")
struct RefreshScheduleTests {

    private static let tip = 300_000
    private static let threshold = 144

    private static func vtxo(_ id: String, blocksUntilExpiry: Int, sats: UInt64 = 10_000) -> Vtxo {
        Vtxo(
            id: id,
            amountSats: sats,
            expiryHeight: UInt32(tip + blocksUntilExpiry),
            kind: "arkoor",
            state: .spendable,
            exitDepth: 1,
            exitTxWeightWu: 1_000,
            registered: true
        )
    }

    private static func round(_ id: UInt32, state: RoundFlowKind, scheduledHeight: Int? = nil) -> RoundState {
        RoundState(
            id: id,
            ongoing: state == .ongoing,
            state: state,
            scheduledHeight: scheduledHeight.map { UInt32($0) }
        )
    }

    // MARK: - Height rule

    @Test("A free window wider than the threshold schedules the threshold: one refresh per lifetime, as late as is safe")
    func wideFreeWindowSchedulesThreshold() {
        let target = RefreshSchedule.target(
            expiryHeight: Self.tip + 4_000,
            currentHeight: Self.tip,
            freeRefreshBlocks: 288,
            expiryThresholdBlocks: Self.threshold,
            bucketBlocks: 1
        )
        #expect(target == .height(Self.tip + 4_000 - Self.threshold))
    }

    @Test("A free window narrower than the threshold schedules its first free block")
    func narrowFreeWindowSchedulesFirstFreeBlock() {
        let target = RefreshSchedule.target(
            expiryHeight: Self.tip + 4_000,
            currentHeight: Self.tip,
            freeRefreshBlocks: 100,
            expiryThresholdBlocks: Self.threshold,
            bucketBlocks: 1
        )
        #expect(target == .height(Self.tip + 4_000 - 100 + 1))
    }

    @Test("A target already behind the tip schedules the next round, never the past")
    func targetBehindTip() {
        let target = RefreshSchedule.target(
            expiryHeight: Self.tip + 100,
            currentHeight: Self.tip,
            freeRefreshBlocks: 288,
            expiryThresholdBlocks: Self.threshold,
            bucketBlocks: 1
        )
        #expect(target == .nextRound)
    }

    @Test("A target at the tip is still scheduled, not sent to the next round (estimate may run ahead)")
    func targetAtTipIsScheduled() {
        let target = RefreshSchedule.target(
            expiryHeight: Self.tip + Self.threshold,
            currentHeight: Self.tip,
            freeRefreshBlocks: 288,
            expiryThresholdBlocks: Self.threshold,
            bucketBlocks: 1
        )
        #expect(target == .height(Self.tip))
    }

    @Test("Always-free schedule schedules the threshold too — no refresh on every launch")
    func alwaysFree() {
        let target = RefreshSchedule.target(
            expiryHeight: Self.tip + 4_000,
            currentHeight: Self.tip,
            freeRefreshBlocks: .max,
            expiryThresholdBlocks: Self.threshold,
            bucketBlocks: 1
        )
        #expect(target == .height(Self.tip + 4_000 - Self.threshold))
    }

    @Test("No free window schedules the expiry threshold and pays (DECIDED 2026-11-29)")
    func neverFree() {
        let target = RefreshSchedule.target(
            expiryHeight: Self.tip + 4_000,
            currentHeight: Self.tip,
            freeRefreshBlocks: nil,
            expiryThresholdBlocks: Self.threshold,
            bucketBlocks: 1
        )
        #expect(target == .height(Self.tip + 4_000 - Self.threshold))
    }

    @Test("A one-block free window still lands below expiry (server rejects at or past expiry)")
    func neverAtExpiry() {
        let expiry = Self.tip + 50
        let target = RefreshSchedule.target(
            expiryHeight: expiry,
            currentHeight: Self.tip,
            freeRefreshBlocks: 1,
            expiryThresholdBlocks: Self.threshold,
            bucketBlocks: 1
        )
        #expect(target == .height(expiry - 1))
    }

    @Test("A one-block free window with bucketing still never lands on expiry")
    func bucketingNeverReachesExpiry() {
        let expiry = Self.tip + 50
        let target = RefreshSchedule.target(
            expiryHeight: expiry,
            currentHeight: Self.tip,
            freeRefreshBlocks: 1,
            expiryThresholdBlocks: Self.threshold
        )
        #expect(target == .height(expiry - 1))
    }

    // MARK: - Plan

    private static func candidate(_ id: String, sats: UInt64, blocksUntilExpiry: Int) -> RefreshSchedule.Candidate {
        RefreshSchedule.Candidate(id: id, amountSats: sats, expiryHeight: tip + blocksUntilExpiry)
    }

    private static func plan(
        _ candidates: [RefreshSchedule.Candidate],
        due: Set<String> = [],
        hosts: [RefreshSchedule.Candidate] = [],
        feeSatsNow: (RefreshSchedule.Candidate) -> UInt64 = flatPpm
    ) -> RefreshSchedule.Plan {
        RefreshSchedule.plan(
            candidates,
            mustRefreshNow: due,
            currentHeight: tip,
            freeRefreshBlocks: 288,
            expiryThresholdBlocks: threshold,
            floorSats: 330,
            bucketBlocks: 1,
            hosts: hosts,
            feeSatsNow: feeSatsNow
        )
    }

    /// Default fee model for the plan tests: 5000 ppm on everything, so a
    /// 1,950-sat coin costs 9 sats and a 90,000-sat coin 450.
    private static func flatPpm(_ candidate: RefreshSchedule.Candidate) -> UInt64 {
        candidate.amountSats * 5_000 / 1_000_000
    }

    @Test("bark's due set goes to the next round even with a future free height")
    func dueSetOverridesHeight() {
        let plan = Self.plan([
            Self.candidate("a", sats: 10_000, blocksUntilExpiry: 4_000),
            Self.candidate("b", sats: 10_000, blocksUntilExpiry: 4_000),
        ], due: ["a"])
        #expect(plan.nextRound.map(\.id) == ["a"])
        #expect(plan.scheduled.values.flatMap { $0 }.map(\.id) == ["b"])
        #expect(plan.paddedWith == nil)
    }

    @Test("Same expiry shares one scheduled refresh; different expiries get their own")
    func groupedByHeight() {
        let plan = Self.plan([
            Self.candidate("a", sats: 10_000, blocksUntilExpiry: 4_000),
            Self.candidate("b", sats: 10_000, blocksUntilExpiry: 4_000),
            Self.candidate("c", sats: 10_000, blocksUntilExpiry: 3_000),
        ])
        #expect(plan.nextRound.isEmpty)
        #expect(plan.scheduled.count == 2)
        #expect(plan.scheduled[Self.tip + 4_000 - Self.threshold]?.map(\.id) == ["a", "b"])
        #expect(plan.scheduled[Self.tip + 3_000 - Self.threshold]?.map(\.id) == ["c"])
    }

    // MARK: - Dust folding (§3.11)

    @Test("Small coins ride along with the latest scheduled refresh below their expiry, at no fee")
    func smallCoinsJoinLatestHostBelowExpiry() {
        let plan = Self.plan([
            Self.candidate("real-early", sats: 5_000, blocksUntilExpiry: 1_000),
            Self.candidate("real-late", sats: 5_000, blocksUntilExpiry: 3_900),
            Self.candidate("dust", sats: 2, blocksUntilExpiry: 4_000),   // own height would be tip+3856 and under the floor
        ])
        #expect(plan.nextRound.isEmpty)
        #expect(plan.unscheduled.isEmpty)
        // tip+3756 (real-late) is the latest height below the dust's expiry (tip+4000).
        #expect(plan.scheduled[Self.tip + 3_900 - Self.threshold]?.map(\.id) == ["real-late", "dust"])
        #expect(plan.scheduled[Self.tip + 1_000 - Self.threshold]?.map(\.id) == ["real-early"])
    }

    @Test("A small coin whose expiry is before every scheduled height cannot be scheduled and is left out")
    func smallCoinWithNoHostIsUnscheduled() {
        let plan = Self.plan([
            Self.candidate("real", sats: 5_000, blocksUntilExpiry: 4_000),   // height tip+3856
            Self.candidate("dust", sats: 2, blocksUntilExpiry: 3_000),       // expires before that height
        ])
        #expect(plan.scheduled[Self.tip + 4_000 - Self.threshold]?.map(\.id) == ["real"])
        #expect(plan.unscheduled.map(\.id) == ["dust"])
    }

    @Test("Expired dust pulls the smallest real VTXO into the next round and the rest of its group follows")
    func expiredDustPadsWithSmallestReal() {
        let plan = Self.plan([
            Self.candidate("big", sats: 90_000, blocksUntilExpiry: 4_000),
            Self.candidate("small-real", sats: 1_950, blocksUntilExpiry: 2_000),
            // 30 sats of expired dust; the 1,950-sat pad costs 9 sats at 5000 ppm, so it is worth it.
            Self.candidate("dust-1", sats: 20, blocksUntilExpiry: -400),
            Self.candidate("dust-2", sats: 10, blocksUntilExpiry: -400),
        ], due: ["dust-1", "dust-2"])
        #expect(plan.paddedWith?.id == "small-real")
        #expect(Set(plan.nextRound.map(\.id)) == ["small-real", "dust-1", "dust-2"])
        #expect(plan.scheduled[Self.tip + 4_000 - Self.threshold]?.map(\.id) == ["big"])
        #expect(plan.scheduled[Self.tip + 2_000 - Self.threshold] == nil)
        #expect(plan.unscheduled.isEmpty)
    }

    @Test("When a next-round call is being made anyway, every small coin joins it")
    func smallCoinsJoinNextRoundWhenItRuns() {
        let plan = Self.plan([
            Self.candidate("due", sats: 5_000, blocksUntilExpiry: 4_000),
            Self.candidate("dust-future", sats: 3, blocksUntilExpiry: 3_500),
            Self.candidate("dust-expired", sats: 2, blocksUntilExpiry: -10),
        ], due: ["due", "dust-expired"])
        #expect(plan.paddedWith == nil)
        #expect(Set(plan.nextRound.map(\.id)) == ["due", "dust-expired", "dust-future"])
        #expect(plan.scheduled.isEmpty)
        #expect(plan.unscheduled.isEmpty)
    }

    @Test("Dust alone that adds up to the floor refreshes together in the next round")
    func dustAloneAboveFloorConsolidates() {
        let coins = (0..<200).map { Self.candidate("d\($0)", sats: 2, blocksUntilExpiry: 500 + $0) }
        let plan = Self.plan(coins)
        #expect(plan.nextRound.count == 200)
        #expect(plan.scheduled.isEmpty)
        #expect(plan.unscheduled.isEmpty)
    }

    @Test("A wallet whose whole balance is dust under the floor has nothing to submit")
    func dustOnlyUnderFloorIsUnscheduled() {
        let plan = Self.plan([
            Self.candidate("d1", sats: 2, blocksUntilExpiry: -100),
            Self.candidate("d2", sats: 2, blocksUntilExpiry: 500),
        ], due: ["d1"])
        #expect(plan.isEmpty)
        #expect(Set(plan.unscheduled.map(\.id)) == ["d1", "d2"])
        #expect(plan.unscheduledSats == 4)
    }

    @Test("The pad is skipped when its fee exceeds the dust it rescues; the dust waits for the floor")
    func padIsFeeBounded() {
        // One large coin: 5000 ppm on 50,000,000 sats is 250,000 sats, far more than 3 sats of dust.
        let plan = Self.plan([
            Self.candidate("whale", sats: 50_000_000, blocksUntilExpiry: 4_000),
            Self.candidate("dust-1", sats: 2, blocksUntilExpiry: -400),
            Self.candidate("dust-2", sats: 1, blocksUntilExpiry: -400),
        ], due: ["dust-1", "dust-2"])
        #expect(plan.paddedWith == nil)
        #expect(plan.nextRound.isEmpty)
        #expect(plan.scheduled[Self.tip + 4_000 - Self.threshold]?.map(\.id) == ["whale"])
        #expect(Set(plan.unscheduled.map(\.id)) == ["dust-1", "dust-2"])

        // Same wallet when the server charges nothing right now: the pad goes ahead.
        let free = Self.plan([
            Self.candidate("whale", sats: 50_000_000, blocksUntilExpiry: 4_000),
            Self.candidate("dust-1", sats: 2, blocksUntilExpiry: -400),
        ], due: ["dust-1"], feeSatsNow: { _ in 0 })
        #expect(free.paddedWith?.id == "whale")
    }

    @Test("Heights are bucketed down to six blocks, but never below the first free block")
    func bucketing() {
        // tip is a multiple of 6; 3856 rounds down to 3852.
        let bucketed = RefreshSchedule.target(
            expiryHeight: Self.tip + 4_000,
            currentHeight: Self.tip,
            freeRefreshBlocks: 288,
            expiryThresholdBlocks: Self.threshold
        )
        #expect(bucketed == .height(Self.tip + 3_852))

        // Narrow window: first free block is expiry − 100 + 1 = tip + 3901; rounding
        // down would give 3900, outside the window, so it stays at 3901.
        let pinned = RefreshSchedule.target(
            expiryHeight: Self.tip + 4_000,
            currentHeight: Self.tip,
            freeRefreshBlocks: 100,
            expiryThresholdBlocks: Self.threshold
        )
        #expect(pinned == .height(Self.tip + 3_901))
    }

    @Test("With every real coin already scheduled, expired dust pulls the smallest scheduled one into the next round")
    func expiredDustUsesAnAlreadyScheduledHost() {
        // The phone on 2026-11-30: five scheduled real coins, 107 small ones "with no host".
        let plan = Self.plan([
            Self.candidate("dust-1", sats: 100, blocksUntilExpiry: -400),
            Self.candidate("dust-2", sats: 63, blocksUntilExpiry: -400),
        ], due: ["dust-1", "dust-2"], hosts: [
            Self.candidate("host-big", sats: 91_549, blocksUntilExpiry: 2_400),
            Self.candidate("host-small", sats: 1_950, blocksUntilExpiry: 3_100),
        ])
        #expect(plan.paddedWith?.id == "host-small")
        #expect(plan.padWasAlreadyScheduled)
        #expect(Set(plan.nextRound.map(\.id)) == ["host-small", "dust-1", "dust-2"])
        #expect(plan.unscheduled.isEmpty)
    }

    @Test("A scheduled host is only used when the pass has no real coin of its own, and only within the fee bound")
    func hostIsSecondChoiceAndFeeBounded() {
        // An unscheduled real coin wins over a host.
        let own = Self.plan([
            Self.candidate("own", sats: 2_000, blocksUntilExpiry: 3_000),
            Self.candidate("dust", sats: 50, blocksUntilExpiry: -10),
        ], due: ["dust"], hosts: [Self.candidate("host", sats: 1_950, blocksUntilExpiry: 3_100)])
        #expect(own.paddedWith?.id == "own")
        #expect(!own.padWasAlreadyScheduled)

        // A host whose fee exceeds the rescued sats is left alone.
        let tooDear = Self.plan([
            Self.candidate("dust", sats: 3, blocksUntilExpiry: -10),
        ], due: ["dust"], hosts: [Self.candidate("host", sats: 1_950, blocksUntilExpiry: 3_100)])
        #expect(tooDear.paddedWith == nil)
        #expect(tooDear.unscheduled.map(\.id) == ["dust"])
    }

    // MARK: - Card inputs

    @Test("Earliest future scheduled refresh is measured in blocks from the tip; past scheduled refreshes do not count")
    func earliestScheduledRefresh() {
        let rounds = [
            Self.round(1, state: .delegatedPending, scheduledHeight: Self.tip + 500),
            Self.round(2, state: .delegatedPending, scheduledHeight: Self.tip + 200),
            Self.round(3, state: .delegatedPending, scheduledHeight: Self.tip - 10),
        ]
        #expect(RefreshSchedule.blocksUntilEarliestScheduledRefresh(rounds, currentHeight: Self.tip) == 200)
    }

    @Test("Only future scheduled refreshes are 'scheduled'; everything else pending is 'refreshing'")
    func inFlightVersusScheduled() {
        let onlyFuture = [Self.round(1, state: .delegatedPending, scheduledHeight: Self.tip + 500)]
        #expect(RefreshSchedule.hasRefreshInFlight(onlyFuture, currentHeight: Self.tip) == false)

        let dueSchedule = [Self.round(1, state: .delegatedPending, scheduledHeight: Self.tip)]
        #expect(RefreshSchedule.hasRefreshInFlight(dueSchedule, currentHeight: Self.tip))

        let nextRound = [Self.round(1, state: .delegatedPending, scheduledHeight: nil)]
        #expect(RefreshSchedule.hasRefreshInFlight(nextRound, currentHeight: Self.tip))

        let interactive = [Self.round(1, state: .ongoing)]
        #expect(RefreshSchedule.hasRefreshInFlight(interactive, currentHeight: Self.tip))

        // Terminal rows linger until the next progression tick removes them.
        let terminal = [Self.round(1, state: .failed), Self.round(2, state: .canceled)]
        #expect(RefreshSchedule.hasRefreshInFlight(terminal, currentHeight: Self.tip) == false)
    }
}
