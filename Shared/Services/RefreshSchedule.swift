//
//  RefreshSchedule.swift
//  Arke
//
//  The policy behind scheduled refreshes: for each VTXO, which block to
//  schedule its refresh for (the latest safe height) or whether it goes to
//  the next round, and how coins under bark's dust floor get folded into a
//  refresh they could never have on their own. Pure so it can be unit tested
//  without a wallet (Features/Scheduled_Refresh.md §3.2, §3.3, §3.11).
//

import Foundation
import Bark

nonisolated enum RefreshSchedule {

    /// The three facts the policy needs about a VTXO.
    struct Candidate: Equatable, Hashable {
        let id: String
        let amountSats: UInt64
        let expiryHeight: Int
    }

    /// Where a VTXO's refresh gets scheduled.
    enum Target: Equatable, Hashable {
        /// `refreshVtxosDelegated`: the server includes it in the next round.
        case nextRound
        /// `refreshVtxosScheduled`: the server holds it until the tip reaches
        /// this height.
        case height(Int)
    }

    /// The calls to make: one delegated refresh for `nextRound`, one
    /// scheduled refresh per distinct height, plus what could not be placed.
    struct Plan: Equatable {
        var nextRound: [Candidate] = []
        var scheduled: [Int: [Candidate]] = [:]
        /// Coins under the floor with nothing to fold them into: a wallet
        /// whose whole balance is dust.
        var unscheduled: [Candidate] = []
        /// A real VTXO pulled into the next round before its own height so
        /// that expired small coins could ride along (§3.11, rule 2). It
        /// pays its fee now instead of nothing later.
        var paddedWith: Candidate?
        /// True when `paddedWith` already had a scheduled refresh with the
        /// server: submitting it again for the next round replaces that
        /// participation (S3) and leaves one superseded row behind.
        var padWasAlreadyScheduled = false

        var isEmpty: Bool { nextRound.isEmpty && scheduled.isEmpty }

        /// Everything the plan submits, across all calls.
        var submittable: [Candidate] {
            nextRound + scheduled.keys.sorted().flatMap { scheduled[$0] ?? [] }
        }

        var submittableSats: UInt64 {
            submittable.reduce(0) { $0 + $1.amountSats }
        }

        var unscheduledSats: UInt64 {
            unscheduled.reduce(0) { $0 + $1.amountSats }
        }
    }

    /// The latest safe height to refresh `expiryHeight`: bark's own
    /// must-refresh threshold, moved later only if the free window opens
    /// after it. One refresh per VTXO lifetime, as late as is safe, free
    /// whenever the server offers a free window at all.
    ///
    /// Scheduling the *first* free block instead would refresh as often as
    /// the free window is long (every launch, for a server whose window
    /// covers the whole lifetime) — the loop the deleted signet lifespan cap
    /// used to guard against (review 2026-11-29, F3).
    ///
    /// - Parameters:
    ///   - expiryHeight: the VTXO's expiry.
    ///   - currentHeight: the chain tip as the app knows it.
    ///   - freeRefreshBlocks: `FeeSchedule.freeRefreshBlocks` — free while
    ///     fewer than this many blocks from expiry; `.max` when always
    ///     free; `nil` when never free.
    ///   - expiryThresholdBlocks: bark's `vtxo_refresh_expiry_threshold`
    ///     (216 on mainnet, 36 on signet from bark 0.9.1). With no free window the refresh
    ///     lands here and pays the fee the daemon would have paid (DECIDED
    ///     2026-11-29).
    ///
    /// The result is always below `expiryHeight` (the server rejects a
    /// scheduled refresh at or past expiry). A height at the current tip is
    /// still scheduled, not sent to the next round: the app's tip is an
    /// estimate that can run one block ahead, and a scheduled refresh at or
    /// below the server tip is picked up next round and priced at the
    /// scheduled height, so it cannot cost more (review F6). Only a height
    /// already behind the tip means the next round, where bark's due set
    /// has it anyway.
    /// Heights are rounded down to a multiple of this many blocks so VTXOs
    /// with nearby expiries share one call: a wallet with hundreds of VTXOs
    /// would otherwise make hundreds of server calls on its first pass
    /// (review 2026-11-30). At most an hour of earliness, never below the
    /// first free block.
    static let defaultBucketBlocks = 6

    static func target(
        expiryHeight: Int,
        currentHeight: Int,
        freeRefreshBlocks: Int?,
        expiryThresholdBlocks: Int,
        bucketBlocks: Int = defaultBucketBlocks
    ) -> Target {
        let latestSafe = expiryHeight - expiryThresholdBlocks
        let wanted: Int
        var firstFree: Int?
        switch freeRefreshBlocks {
        case .none, .some(Int.max):
            wanted = latestSafe
        case .some(let free):
            // Free when blocksUntilExpiry < free, i.e. from
            // expiry − free + 1 onwards; never earlier than the threshold.
            firstFree = expiryHeight - free + 1
            wanted = max(latestSafe, expiryHeight - free + 1)
        }
        var height = min(wanted, expiryHeight - 1)
        if bucketBlocks > 1 {
            let bucketed = (height / bucketBlocks) * bucketBlocks
            // Rounding down must not leave the free window; and the free
            // floor must not push the height to expiry (a one-block window
            // puts `firstFree` at expiry itself — review 2026-11-30, F15).
            height = min(max(bucketed, firstFree ?? Int.min), expiryHeight - 1)
        }
        if height < currentHeight {
            return .nextRound
        }
        return .height(height)
    }

    /// Turn the unscheduled candidates into the calls to make.
    ///
    /// 1. Each candidate gets its target (§3.2); bark's own due set
    ///    (`mustRefreshNow`: exit depth, uneconomical, dust, near expiry)
    ///    goes to the next round whatever its height would be (§3.3).
    /// 2. Dust handling (§3.11, DECIDED 2026-11-30). A group under
    ///    `floorSats` cannot be submitted on its own, so:
    ///    - if the next-round group is under the floor, the **smallest real
    ///      VTXO** (one at or above the floor) is pulled into it and pays
    ///      its fee early, once — the only way expired small coins ever
    ///      move, since the server refuses expired inputs at a scheduled
    ///      height. Only when that fee (`feeSatsNow`) is at most the sats
    ///      being rescued: a wallet holding one large coin and a few
    ///      expired sats must not pay ppm on the large coin for them
    ///      (review 2026-11-30); the dust then waits for rule 4. When this
    ///      pass has no real VTXO of its own to schedule, one the server
    ///      already holds a scheduled refresh for (`hosts`) is used instead
    ///      and its participation is replaced;
    ///    - every small coin then rides along with the next-round call if
    ///      there is one, else with the **latest** scheduled refresh whose
    ///      height is still below the coin's expiry (its fee at any ppm
    ///      rounds to zero);
    ///    - small coins with no real VTXO to join still go to the next round
    ///      if they add up to the floor on their own;
    ///    - what is left is `unscheduled`: a wallet whose whole balance is
    ///      dust.
    static func plan(
        _ candidates: [Candidate],
        mustRefreshNow: Set<String>,
        currentHeight: Int,
        freeRefreshBlocks: Int?,
        expiryThresholdBlocks: Int,
        floorSats: UInt64,
        bucketBlocks: Int = defaultBucketBlocks,
        hosts: [Candidate] = [],
        feeSatsNow: (Candidate) -> UInt64
    ) -> Plan {
        var plan = Plan()

        // 1. Targets.
        for candidate in candidates {
            let target: Target
            if mustRefreshNow.contains(candidate.id) {
                target = .nextRound
            } else {
                target = Self.target(
                    expiryHeight: candidate.expiryHeight,
                    currentHeight: currentHeight,
                    freeRefreshBlocks: freeRefreshBlocks,
                    expiryThresholdBlocks: expiryThresholdBlocks,
                    bucketBlocks: bucketBlocks
                )
            }
            switch target {
            case .nextRound:
                plan.nextRound.append(candidate)
            case .height(let height):
                plan.scheduled[height, default: []].append(candidate)
            }
        }

        // 2a. Scheduled groups under the floor cannot be submitted; their
        //     coins look for a ride.
        var small: [Candidate] = []
        for (height, group) in plan.scheduled where Self.total(group) < floorSats {
            small.append(contentsOf: group)
            plan.scheduled.removeValue(forKey: height)
        }

        // 2b. A next-round group under the floor gets the smallest real VTXO,
        //     if refreshing it now costs no more than the sats it rescues.
        //     First choice: a real VTXO this pass is about to schedule.
        //     Second: one the server already holds a scheduled refresh for
        //     (`hosts`); submitting it again replaces that participation,
        //     which is how a wallet whose real coins are all scheduled still
        //     rescues its expired dust (phone export 2026-11-30: 107 small
        //     coins "with no host" next to five scheduled real ones).
        if !plan.nextRound.isEmpty && Self.total(plan.nextRound) < floorSats {
            let rescued = Self.total(plan.nextRound)
            let real = plan.scheduled
                .flatMap { height, group in group.map { (height: height, candidate: $0) } }
                .filter { $0.candidate.amountSats >= floorSats }
                .min { $0.candidate.amountSats < $1.candidate.amountSats }
            if let real, feeSatsNow(real.candidate) <= rescued {
                var remaining = plan.scheduled[real.height] ?? []
                remaining.removeAll { $0 == real.candidate }
                if remaining.isEmpty || Self.total(remaining) < floorSats {
                    small.append(contentsOf: remaining)
                    plan.scheduled.removeValue(forKey: real.height)
                } else {
                    plan.scheduled[real.height] = remaining
                }
                plan.nextRound.append(real.candidate)
                plan.paddedWith = real.candidate
            } else if let host = hosts
                .filter({ $0.amountSats >= floorSats && feeSatsNow($0) <= rescued })
                .min(by: { $0.amountSats < $1.amountSats }) {
                plan.nextRound.append(host)
                plan.paddedWith = host
                plan.padWasAlreadyScheduled = true
            }
        }

        // 2c. Small coins ride along: with the next round when it is being
        //     submitted, else with the latest scheduled refresh still below
        //     their expiry.
        if !plan.nextRound.isEmpty && Self.total(plan.nextRound) >= floorSats {
            plan.nextRound.append(contentsOf: small)
            small = []
        } else if !plan.nextRound.isEmpty {
            // Nothing real to pad with: the next-round coins are small too.
            small.append(contentsOf: plan.nextRound)
            plan.nextRound = []
        }

        var leftover: [Candidate] = []
        for coin in small {
            let host = plan.scheduled.keys
                .filter { $0 < coin.expiryHeight }
                .max()
            if let host {
                plan.scheduled[host, default: []].append(coin)
            } else {
                leftover.append(coin)
            }
        }

        // 2d. Small coins with no host still refresh together if they reach
        //     the floor on their own.
        if !leftover.isEmpty && Self.total(leftover) >= floorSats {
            plan.nextRound.append(contentsOf: leftover)
        } else {
            plan.unscheduled = leftover
        }

        return plan
    }

    private static func total(_ candidates: [Candidate]) -> UInt64 {
        candidates.reduce(0) { $0 + $1.amountSats }
    }

    /// Blocks from `currentHeight` to the earliest live scheduled refresh,
    /// for the balance card. Only future `delegatedPending` participations
    /// count; one whose height has passed is the server's to run and shows
    /// as refreshing instead.
    static func blocksUntilEarliestScheduledRefresh(
        _ rounds: [RoundState],
        currentHeight: Int
    ) -> Int? {
        let future = rounds.compactMap { round -> Int? in
            guard round.state == .delegatedPending,
                  let height = round.scheduledHeight,
                  Int(height) > currentHeight else { return nil }
            return Int(height) - currentHeight
        }
        return future.min()
    }

    /// Whether any pending round is something other than a future scheduled
    /// refresh: an interactive round, a next-round delegation, or a
    /// scheduled refresh whose height has arrived. Those are "refreshing";
    /// future ones are "scheduled".
    static func hasRefreshInFlight(
        _ rounds: [RoundState],
        currentHeight: Int
    ) -> Bool {
        rounds.contains { round in
            switch round.state {
            case .failed, .canceled:
                // Terminal rows linger until the next progression tick
                // removes them; nothing is in flight.
                return false
            case .delegatedPending:
                guard let height = round.scheduledHeight else { return true }
                return Int(height) <= currentHeight
            case .pending, .ongoing, .awaitingConfirmations:
                return true
            }
        }
    }
}

extension RefreshSchedule.Candidate {
    init(_ vtxo: Vtxo) {
        self.init(id: vtxo.id, amountSats: vtxo.amountSats, expiryHeight: Int(vtxo.expiryHeight))
    }
}
