//
//  RefreshExclusion.swift
//  Arke
//
//  Pure exclusion logic shared by the auto-refresh check and manual refresh.
//  Guard B: VTXOs with an in-progress unilateral exit (refreshing one spends
//  it and self-cancels the exit). Guard C: VTXOs already part of an in-flight
//  refresh (a duplicate delegated request makes the server drop the older
//  one, leaving orphaned local state — see Refresh_Deduplication.md).
//  Extracted as a pure function for unit testing.
//

import Foundation
import Bark

enum RefreshExclusion {

    /// Blocks-until-expiry at or below which the being-refreshed exclusion
    /// (Guard C) is ignored: a stuck pending refresh entry — a sync failure,
    /// or a server-replaced duplicate, which doesn't self-heal on our bark
    /// release — must never block a renewal this close to expiry. Worst case
    /// is a benign duplicate the server resolves by replacement; the
    /// alternative is losing the VTXO to expiry.
    ///
    /// This mirrors bark's own `vtxo_refresh_expiry_threshold` **mainnet
    /// default**, which we do not pin — `BarkWalletFFI+Configuration.swift`
    /// passes `nil` ("use defaults"), so the live value is bark's default and
    /// moves on a bindings bump: 144 up to bark 0.9.0, **216** from bark 0.9.1
    /// (36 on other networks, was 12). The live value is read back through
    /// `getConfig().vtxoRefreshThresholdBlocks` wherever the policy runs
    /// (`VTXORefreshService.liveExpiryThresholdBlocks`,
    /// `BalanceRefreshStatusViewModel`, both of which pass it on to the
    /// rejection back-off's valve); this constant is the fallback when that
    /// read throws and the default of the `thresholdBlocks:` parameters for
    /// callers without the config (tests), and
    /// `ArkConfigModel.vtxoRefreshThresholdBlocks` encodes the same fallback.
    /// `RefreshExclusionTests` pins the two together so a drift in either
    /// fails a test rather than silently narrowing the valve.
    static let hardExpiryThresholdBlocks = 216

    /// Smallest input total bark will build a refresh for: its `VTXO_DUST`
    /// (= `P2TR_DUST`, 330 sats), checked in `inner_build_refresh_participation`
    /// before any movement is written (read at `bark-0.7.1`), and enforced
    /// again by the server on the round output. Shared by the auto check,
    /// the manual path and the balance card so the CTA is driven by what the
    /// service would actually submit (Refresh_Deduplication.md §10). bark
    /// additionally requires total − fee ≥ dust, which is not pre-checked
    /// here; such a miss still fails cleanly before any write.
    static let minimumRefreshAmountSats: UInt64 = 330

    /// Filter VTXOs that may be handed to a refresh call.
    ///
    /// - Parameters:
    ///   - vtxos: Candidate VTXOs (already spendable per the SDK).
    ///   - exitingIds: IDs with an in-progress unilateral exit (Guard B).
    ///   - beingRefreshedIds: IDs already part of an in-flight refresh
    ///     (Guard C) — pending refresh movement inputs ∪ issued pending
    ///     round inputs.
    ///   - currentBlockHeight: For the near-expiry safety valve. When nil,
    ///     the valve cannot be evaluated and Guard C excludes unconditionally
    ///     (exit exclusion is unaffected).
    ///   - valveEnabled: Pass `false` while the wallet holds a live
    ///     server-side scheduled refresh (`Features/Scheduled_Refresh.md` §3.4): a
    ///     scheduled VTXO's pending entry is legitimately weeks old, and the
    ///     valve would re-schedule it on every launch inside the threshold,
    ///     costing one superseded row each time. The valve exists for a
    ///     stuck entry nobody acts on; a scheduled refresh is the server's to act on.
    static func filter(
        _ vtxos: [Vtxo],
        exitingIds: Set<String>,
        beingRefreshedIds: Set<String>,
        currentBlockHeight: Int?,
        valveEnabled: Bool = true,
        thresholdBlocks: Int = hardExpiryThresholdBlocks
    ) -> [Vtxo] {
        vtxos.filter { vtxo in
            !isExcluded(
                id: vtxo.id,
                expiryHeight: Int(vtxo.expiryHeight),
                exitingIds: exitingIds,
                beingRefreshedIds: beingRefreshedIds,
                currentBlockHeight: currentBlockHeight,
                valveEnabled: valveEnabled,
                thresholdBlocks: thresholdBlocks
            )
        }
    }

    /// The same decision keyed on id and expiry height, so the balance card
    /// (which holds `VTXOModel`s) excludes exactly what the service excludes.
    /// Before this the card dropped every in-flight id unconditionally and a
    /// VTXO with a stale Pending entry vanished from the card instead of
    /// going through the valve (Refresh_Deduplication.md §10, D8).
    static func isExcluded(
        id: String,
        expiryHeight: Int,
        exitingIds: Set<String>,
        beingRefreshedIds: Set<String>,
        currentBlockHeight: Int?,
        valveEnabled: Bool = true,
        thresholdBlocks: Int = hardExpiryThresholdBlocks
    ) -> Bool {
        if exitingIds.contains(id) {
            return true
        }
        guard beingRefreshedIds.contains(id) else {
            return false
        }
        // Safety valve: inside the expiry threshold, refresh even if an
        // in-flight entry claims this VTXO. `thresholdBlocks` is bark's live
        // value where the caller has it (12 on signet, where the 144
        // constant would re-admit every coin — review 2026-11-30, F10).
        guard valveEnabled, let height = currentBlockHeight else {
            return true
        }
        return expiryHeight - height > thresholdBlocks
    }
}
