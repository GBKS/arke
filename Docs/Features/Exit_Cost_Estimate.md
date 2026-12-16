# Exit Cost Estimate via `estimateEmergencyExitFee`

**Status:** DECIDED 2026-10-19 (Train 2, Tier 1 Exits; Christoph: "do it").
**BUILT 2026-11-23** against bindings v0.28.0+bark-0.9.0 (§2–§6 below),
adversarial passes and full suite recorded in §7; dust handling §8 and
the card redesign §9 DECIDED and built 2026-11-23/24. Card checked on the
phone 2026-11-24; the forced move itself is still owed (§6).
Premises rewritten for bark 0.8.0 / bindings v0.26.0 on 2026-10-25 and
re-verified at v0.28.0 on 2026-11-23; the 0.7.1 description is kept in §1
for the record. Error rule DECIDED 2026-10-19: a thrown estimate never
blocks the exit.

## 2. Premises re-verified at v0.28.0+bark-0.9.0 (2026-11-23)

Read in the DerivedData checkout (`SourcePackages/checkouts/bark-ffi-bindings`,
commit `1c65cc1`, the one `Package.resolved` pins) and at `bark-0.9.0` in
`~/workspace/arke/upstream/bark` (`git show bark-0.9.0:bark/src/exit/estimate.rs`).

- **verified** Signature on `WalletProtocol` and `Wallet`:
  `estimateEmergencyExitFee(vtxoIds: [String], feeRateSatPerVb: UInt64?,
  destination: String?, feeMargin: Double? = nil) async throws ->
  EmergencyExitFeeEstimate`. Fields: `exitBroadcastFeeSats` (margin
  included, "the onchain balance to fund the exit with"), `claimFeeSats`
  ("subtracted from the exited amount"), `totalFeeSats`, `feeRateSatPerVb`
  (broadcast leg, before margin), `txsToBroadcast`, `fundable` (doc:
  "Deprecated: bark dropped this field … goes away in a later release").
- **verified** `fee_margin` defaults to `DEFAULT_BROADCAST_FEE_MARGIN = 1.2`
  and scales the broadcast leg only; the claim leg is `fee_rate × weight` of
  a signed batched drain (`estimate_claim_fee`).
- **verified** With an explicit `fee_rate` both legs are priced at it; with
  `None` the broadcast leg uses `default_exit_fee_rate()` (fast) and the
  claim leg `wallet.chain().fee_rates().regular`. So off mainnet the capped
  app-side fast rate is passed and on mainnet nil, the same rule as
  `ExitProgressionService.exitFeeRateOverride`.
- **verified** bark's estimator never syncs or reads the onchain wallet
  ("pure weight arithmetic — it never touches the onchain wallet"). The
  0.7.1 premise "syncs the onchain wallet first" and the
  `OnchainWallet.default` precondition are void; no `onchainWallet != nil`
  guard in the FFI method. **Corrected by review F1 (CONFIRMED):** the
  bark-ffi wrapper (`773b171`, `src/core/wallet.rs`) does take one local
  `balance()` read of the onchain wallet, if present, to fill the
  deprecated `fundable`; no sync, no error without a wallet, but it waits
  on the onchain wallet's read lock behind an in-flight BDK sync or CPFP
  signing. Latency, not correctness.
- **verified** Already-confirmed tree transactions and packages already in
  the mempool at a sufficient fee rate cost nothing
  (`collect_unconfirmed_exit_parents`, `required_cpfp_fees` returning
  `None`); `txsToBroadcast` counts only what still needs a CPFP bump.
- **verified** Errors documented on the estimator: `InvalidFeeMargin`,
  `UnknownVtxo`, `DustLimit`, `VtxoAlreadyExited`, `VtxoAlreadySpent`,
  `VtxoSwept`; review F7 adds `NonStandardVtxo`, `InvalidWalletState`,
  `TransactionRetrievalFailure`, `TipRetrievalFailure`,
  `ClaimMissingSignableClause`, `ClaimSigningError` from the bodies. The
  mainnet `chain().fee_rates()` call does **not** fail: it returns bark's
  cache (seeded with the app's 10 sat/vB fallback, refreshed by
  `Wallet::sync` with a 30 s TTL), see §7 F4. All errors land in the catch
  that yields the "could not be estimated" outcome.
- **verified** `OnchainBalanceModel.confirmedSat` is bark's
  `OnchainBalance.confirmedSats` (`BarkWalletFFI+Balance.getOnchainBalance`),
  so it is the number the affordability compare uses.
- **verified** `Migrations/Bark-0.27.0-to-0.28.0/README.md` lists no change
  to the estimate; `Bark_Bindings_Unadopted_API.md` records `feeMargin: nil`
  (bark's 1.2) and `fundable` as deliberately unused.
- **derived** The binding doc says an empty `vtxoIds` prices the whole
  wallet; the app never relies on it and always passes the uncovered VTXO
  ids, the same set `startExit` confirms (an in-flight exit may still report
  its VTXOs as spendable).
- **assumed, not relied on** Latency of the estimate on device (signs a
  claim tx per call, one chain call on mainnet). The call runs under the
  existing `isEstimatingCost` spinner and is re-run on pull-to-refresh only.

## 3. Build (2026-11-23)

1. `BarkWalletProtocol.estimateEmergencyExitFee(vtxoIds:feeRateSatPerVb:destination:feeMargin:)`
   mirrors the FFI; `BarkWalletFFI+Exit` passes through (preview returns a
   fixed estimate); `MockBarkWallet` returns a fixed estimate.
2. `ExitProgressionLogic.exitFeeRateOverride(isMainnet:fastRate:)` holds the
   fee-rate rule once; `ExitProgressionService.exitFeeRateOverride` and the
   new `WalletManager.estimateExitCost(vtxoIds:)` both call it
   (`WalletManager+Fees`; passes `destination: nil`, `feeMargin: nil`).
3. ArkéUI `ExitCostEstimate` rebuilt Bark-free: `broadcastFeeSats`,
   `claimFeeSats`, `totalFeeSats`, `feeRateSatPerVb`,
   `transactionsToBroadcast`, `confirmedOnchainBalanceSats`; `canAfford`
   is `confirmedOnchainBalanceSats >= broadcastFeeSats` (the margin is in
   the bark number, the claim fee comes out of the moved amount);
   `shortfall` likewise. `ExitCostEstimateOutcome` (`.estimated` /
   `.unavailable`) carries the error rule: `blocksStart` is true only for
   an unaffordable estimate. Mapping `ExitCostEstimate(bark:confirmedOnchainBalanceSats:)`
   lives in Shared and ignores `fundable`.
4. `NoExitView` / `ExitCostEstimateCard` show the two legs as bark splits
   them ("Fee to start", paid from Savings now; "Fee at the end", taken
   from the moved amount), the transaction count, and a "could not be
   estimated" card that leaves Start enabled. Range strings, min/max
   transaction counts and the three scenarios go.
5. `ExitView_iOS`: `estimateExitCost` calls the manager, catches into
   `.unavailable`; the confirmation alert's insufficient-balance text uses
   the broadcast fee and the confirmed balance; `calculateExitCost`,
   `estimateCurrentFeeRate` and the weight-formula comment block deleted.
   After review: the confirmed balance is read from bark's BDK wallet at
   estimate time (`manager.getOnchainBalance()`, a local read, the same
   number `progressExits`' funding check sees) with the cached model as
   fallback (F2); runs are generation-counted so only the newest writes
   `costEstimate` (F3).

## 8. Dust and non-standard VTXOs (found on device 2026-11-23, DECIDED same day)

Christoph's first run on the signet wallet showed "cost could not be
estimated". Log: `Non-Standard VTXO 0bea8c05…:0: exit chain is not
relayable: the VTXO's own output is below the dust limit for its script
type`. Five of eleven spendable VTXOs were below the taproot dust limit
(251, 25, 2, 2, 2 sats; 282 sats of about 183,000); the 251-sat one is a
received Lightning payment, so mainnet users will hold such VTXOs too.

Read at `bark-0.9.0` (`bark/src/exit/mod.rs`, `bitcoin-ext/src/lib.rs`),
all **verified**:

- `P2TR_DUST_SAT` is 110 vB × 3 = 330. `check_standard` rejects a VTXO
  whose own output, or any output in its exit chain, is below the dust
  limit for its script type, or carries an unrecognised script.
- The estimator (`collect_unconfirmed_exit_parents`) returns the error at
  the first non-standard VTXO; nothing is priced.
- `start_exit_for_entire_wallet` (the app's `startExit()`) skips
  non-standard VTXOs with a log warning and exits the rest; when all are
  non-standard it logs and returns `Ok(())` with nothing started.
- `start_exit_for_vtxos` (the app's `startExitForVTXOs`, used when an
  exit was in flight) fails at the first sub-dust VTXO (`DustLimit`), so
  that path could not start at all on this wallet. Pre-existing, surfaced
  by the device run; ledger line.
- `start_exit_for_vtxos_including_non_standard` exists in the bindings
  but is only for nodes that accept non-standard transactions; not used.
- A sub-dust VTXO can only leave cooperatively: the refresh estimate in
  the same log priced all eleven at 907 sats.

The bindings' `Vtxo` carries no standardness flag; the amount predicts
the own-output case, bark's error text (`Non-Standard VTXO <id>`) names
the chain-level cases.

**DECIDED 2026-11-23 (Christoph: "do 1 to 3 now"):**

1. Partition by amount before estimating (`ExitEligibility.partition`,
   limit 330). The card prices, and `startExit` passes, the movable set
   only, **always by explicit ids** (no more entire-wallet start), so the
   number shown is the number that moves and the in-flight path works.
   The card shows the leftovers as one "Stays behind" line with the
   refresh hint.
2. The estimate excludes and retries on `NonStandardVtxo`
   (`ExitEligibility.estimateExcludingNonStandard`, cap 10, parsed id must
   be a candidate); exclusions join the "stays behind" line for display
   and start, and reset on the next load.
3. When nothing is movable the screen says so and offers no Start
   (`NoExitView` dust-only state); with an exit in flight the underway
   view wins.

Not built, PROPOSED for later: per-piece economics (a 1163-sat VTXO at
exit depth 4 or a 477-sat one at depth 6 likely costs more from Savings
than it recovers; bark's estimate is one aggregate, so showing it needs
one estimate call per VTXO).

Tests: `ExitEligibilityTests` (boundary 329/330, the real non-standard
and dust-limit texts parse, other VTXO-naming errors do not,
exclude-and-retry, several exclusions in bark's order, all-excluded is
nil not an error, foreign id and unknown error rethrow, cap). Device check
§6 now also reads the "Stays behind" line (5 pieces, 282 sats on this
wallet) and the `Exit started for 6 VTXO(s), 5 left behind` log line.

### Second review (2026-11-23, fault-class-reviewer, on the §8 delta)

- **F1 CONFIRMED mechanism, class 4/2.** bark's explicit-ids start
  (`ExitInner::start_exit_for_vtxos`) persists each exit before checking
  the next id, so an ineligible VTXO the estimate did not see (estimate
  unavailable, exclusion cap hit, superseded run) would start the ids
  before it and fail; the entire-wallet start pre-filtered atomically.
  Fixed: the start runs through the same exclude-and-retry loop
  (`performExcludingIneligible`, now parsing `DustLimit` text too); bark
  skips ids already in the exit process on the retry, so the set
  completes. The failure path reloads and starts monitoring, so a partial
  start is never left unwatched. Ledger line.
- **F2 CONFIRMED delta, DECIDE.** The entire-wallet start took
  `UNSPENT_STATES` = Spendable + Locked; the app's set is `.spendable`
  only, so a VTXO locked by an in-flight Lightning send, round, offboard
  or board is no longer exited and is not shown in "Stays behind" either.
  Not changed: whether bark releases such a lock without the server, and
  whether exiting a VTXO committed to an HTLC is even right, was not
  verified. Filed as a DECIDE entry in Tier 1 Exits.
- **F3 CONFIRMED, class 3.** The Start-tap alert opened even when that
  run's estimate had been superseded by a pull-to-refresh run. Fixed:
  `estimateExitCost` returns whether its result landed and the alert opens
  only then. Ledger line.
- **F4 CONFIRMED, class 5.** Copy called estimate-excluded VTXOs "below
  the dust limit"; those are ≥ 330 sats with sub-dust outputs in their
  chain. Copy now says "they, or the chain behind them". Ledger line.
- **F5 PLAUSIBLE, class 2.** The explicit start trusted the VTXO list from
  the last load; a refresh in between could hand bark a consumed VTXO
  (exit ends "already spent"). Fixed: the start re-reads the VTXOs and
  passes only the confirmed ids still spendable.
- Sound: no writes outside view state and bark's exit table; 330 and the
  strict compare match bark on both sides; cancelled exits do not trip the
  "already in the exit process" skip; the empty-ids hazard (bark prices
  the whole wallet) is guarded twice, protocol comment added.

Reviewer did not verify: any device run; whether the signet wallet holds
a chain-level non-standard VTXO (the 2-sat pieces make siblings likely);
bark's Locked lifecycle without the server; the full suite after the delta.
Full mobile suite after the second-pass fixes, 2026-11-24 via `xcodebuild`
on the `Arke Tests` simulator: 805 tests in 110 suites passed.

## 9. Card redesign (DECIDED 2026-11-24, Christoph: "Do it"; built the same day)

Christoph's device screenshot of the §8 card (2026-11-24): too wordy; the
piece count ("20 small piece") means nothing to a user; "Fee to start" /
"Fee at the end" is wrong, the fees are paid per transaction as the chain
walks out; and the `^[…](inflect: true)` markup rendered raw, because
automatic grammar agreement only runs through `Text`'s localized
initializer or `AttributedString(localized:)`, not `String(localized:)`,
which the package components use (the CLAUDE.md plural rule holds for the
former path only).

**DECIDED 2026-11-24 (Christoph):** the collapsed card's "Estimated fees"
shows the **total** (both legs). "We don't want to hide anything."

PROPOSED layout, the fee detail card's summary-plus-chevron pattern
(`FeeDetailCardView`: spring animation, `chevron.right`, one expanded
state), as a small disclosure card in ArkéUI:

| Collapsed row | Value |
|---|---|
| Amount to move | movable sum |
| Estimated fees | `totalFeeSats` |
| Too small to move | unmovable sum, only when present |
| Details | chevron |

Expanded under Details:
- Exit transactions · n · `broadcastFeeSats`. "Paid from your Savings as
  each one goes out."
- Final transaction · 1 · `claimFeeSats`. "Taken from the moved amount."
- Too small to move · sum. "Amounts this small can only be moved with the
  server's help. Refresh while it is available."

The "Increase your savings" warning stays visible collapsed (it explains
the disabled button); the "could not be estimated" card becomes one
collapsed row ("Estimated fee · Unknown") with the same note. No piece
counts anywhere; no model change, the view passes what it passes today.

Built: `ExitCostEstimateCard` (rows + `ExitCostDetailRow`),
`ExitCostUnavailableCard` as one row, the dust-only state in `NoExitView`
reworded without a count. **Revised the same day on Christoph's second
screenshot:** no chevron and no "Details" row; the whole card is tappable
and swaps the summary rows for the breakdown and back, `withAnimation`,
exactly as `BalanceDetailCard` does for its pending items. Expanded, the
"Estimated fee" row is replaced by the two legs with their help lines and
the "Too small to move" row gains its help line. Device check §6:
collapsed card shows Amount to move / Estimated fee (total) / Too small
to move; a tap anywhere on the card shows the per-transaction legs.

## 10. Loading state (DECIDED 2026-11-25, Christoph: "Do it")

On the phone the card appeared only after the first estimate landed
(after `loadExitData`'s `syncExits` and bark's claim-draft signing), so
the start screen showed nothing there and then shifted. `NoExitView` now
renders `ExitCostLoadingCard` for the nil state: "Amount to move" and
"Too small to move" are filled (known from the VTXO load and the dust
partition), "Estimated fee" carries a small spinner. Pull-to-refresh
keeps the previous estimate visible while re-estimating, as before, so
the loader shows on first load only. View-only; no tests.

## 7. Review record (2026-11-23, fault-class-reviewer, uncommitted diff)

Seven findings, no CONFIRMED money-path bug.

- **F1 CONFIRMED, class 5/4.** "The estimate never reads the onchain
  wallet" was true of bark core and false of the bark-ffi wrapper, which
  takes one local `balance()` read to fill the deprecated `fundable`.
  Latency only (waits on the onchain wallet's read lock). §2 and the FFI
  comment corrected; no guard added (nil wallet → `fundable: false`, no
  error). Ledger line.
- **F2 PLAUSIBLE, class 2.** The two sides of `canAfford` had different
  freshness: bark's number was current, the balance was the cached model
  from the last refresh (nil → 0 before the first refresh, so Start
  blocked). Fixed: the view reads bark's BDK balance at estimate time, the
  cached model only as fallback. Residual by design: BDK's number is as
  fresh as the last onchain sync, which is exactly what `progressExits`
  funds from, so preview and broadcast agree; a confirmed receive since
  the last sync shows after the next refresh.
- **F3 PLAUSIBLE, class 3.** A pull-to-refresh estimate finishing after a
  Start-tap estimate rewrote `costEstimate` under the open alert, whose
  buttons and text are computed live. Fixed with a generation counter.
- **F4 PLAUSIBLE, class 4.** On mainnet with `nil` the broadcast rate is
  bark's cached chain rate (seeded 10 sat/vB from the app's fallback,
  refreshed by `Wallet::sync` on every refresh, 30 s TTL), not a live
  FeeRateService fetch as before. **Kept as designed:** it is the very
  cache `progressExits(nil)` pays at, so the card shows the rate the exit
  would use. Exposure: a cold-start card before the first refresh shows
  the fallback rate; the device check reads the `at N sat/vB` log line
  against FeeRateService's fast rate.
- **F5 sweep miss, class 1.** `UnilateralExitListView_iOS` carried an
  inline copy of the fee rule; marked exempt by the plan. Routed through
  the shared rule. Ledger line.
- **F6 doc.** `Bark_Bindings_Unadopted_API.md` still listed the estimate
  under v0.23 "still unadopted" with the 0.7.1 claims; struck and moved to
  Adopted-since.
- **F7 premises.** `chain().fee_rates()` does not fail (cache); error list
  widened; "skips in-mempool transactions" narrowed to "at the target
  rate, else priced as RBF". §2 and the view comment corrected.

Reviewer did not verify: any device run (owed §6), estimate latency with
many VTXOs, the cold-start fallback rate on a real phone, the read-only
secondary case (the estimate would throw into `.unavailable` with Start
enabled; whether the screen is reachable there was not traced), and the
full suite. Full mobile suite after the fixes, 2026-11-23 via `xcodebuild`
on the `Arke Tests` simulator: 795 tests in 109 suites passed.

## 4. Sibling sweep

| Site | Status |
|---|---|
| `ExitView_iOS.calculateExitCost` | replaced (only caller was `estimateExitCost`) |
| `ExitView_iOS` confirmation alert (`estimate.totalCost`, `.shortfall`, `.onchainBalance`) | covered, rewritten on the new fields |
| `NoExitView` Start button `canAfford` gate | covered, now `outcome.blocksStart` |
| `ExitCostEstimateCard` | covered, two legs |
| `ExitProgressionService.exitFeeRateOverride` | covered: delegates to the shared rule, behaviour unchanged (nil on mainnet, fast rate otherwise) |
| `UnilateralExitListView_iOS.syncAndProgressExits` fee rate | **missed by the plan** (marked exempt, "no cost estimate"); it carried an inline, behaviour-equivalent copy of the fee rule. Found by review F5, now routed through the shared rule. Ledger line. |
| `ExitFeeAttribution`, `OnchainRoughFeeEstimate` | exempt: fee of a finished exit / of an onchain send, not a pre-flight |
| `ArkeDesktop` | exempt: no exit start view (grep for `ExitCostEstimate`, `NoExitView`: iOS and ArkéUI only) |
| `ArkeWidgets` | exempt: no cost display |

## 5. Tests

`Tests/Shared/ExitCostEstimateTests.swift`: the compare uses the broadcast
fee, not the total; the boundary is inclusive; `fundable` is ignored both
ways; `shortfall` is zero when affordable; `.unavailable` never blocks the
start while an unaffordable estimate does; the fee-rate rule returns nil
on mainnet and the fast rate otherwise.

## 6. Device check

**Done 2026-11-24 (Christoph, signet phone):** the card on the live
wallet, collapsed and expanded, with the dust partition in effect (20
pieces, 317 sats "Too small to move"; 15 exit transactions priced).
"Looks good." **Still owed:** the forced move itself, below.

One forced move on the signet wallet, with the estimate card read before
Start: the two legs and the transaction count against the `Estimated exit
cost` log line, then the actual CPFP fees once the exit confirms. The same
exit covers the owed cold-start exit check-in tap
(`Features/Notification_Tap_Routing.md` §9): kill the app, wait for the
hourly check-in notification, tap it, confirm the log order
`Notification tap routed` → `Wallet opened successfully` → `User checked in`.
Also worth one look: the "could not be estimated" card, reachable in the
simulator by pulling to refresh with the server unreachable on mainnet
config, or by passing an unknown id.

**Done 2026-12-16 (Christoph, signet phone, build 28, four screenshots and
the `arke-debug-20261216-165737.log` export).** One forced move of a single
211,000-sat VTXO, started about 14:09 local.

| | Card before Start | Actual |
|---|---|---|
| Exit transactions | 2, 765 sats ("Paid from your Savings as each one goes out") | 2: tx 1 confirmed at block 335391; tx 2 (CPFP child, 41,297 sats) fee 317 sats, 21 confirmations at 17:31 |
| Final transaction (claim) | 1, 129 sats ("Taken from the moved amount") | `Drain PSBT created (fee: 129 sats)`, claim `a1425…87a71`, confirmed at block 335408, 6 confirmations at 17:32 |
| Total | 894 sats | Activity row "Force moved 211.000 ₿ · −798 ₿" |

**Verdicts.** The transaction count matched (2 + 1). The claim leg was
exact (129 = 129). The exit leg, **derived** from the activity row (798 −
129 = 669 sats actual against 765 estimated), was 14 % over, consistent
with bark's `feeMargin`. The "Refresh scheduled" warning showed above the
card (a refresh due in about 19h 40m) and the move finished well inside
it: claim confirmed about 2 h 50 m after Start, signet at 1 sat/vB. The
card's two legs are the right split; nothing to change.

**What the log covers and does not.** The export's scope is "current
session": it starts at the 16:56 local cold launch (31.9 s to wallet
ready), whose exit check found the exit spendable, auto-progressed it
and auto-claimed it in one pass (`Found 1 claimable exit(s) -
auto-claiming…`, 7.72 s check). The `Exit cost estimate for 1 VTXO(s)`
and `Unilateral exit started for 1 VTXOs` lines from 14:09 fell outside
the export, so the card-versus-log comparison above rests on the
screenshots. Christoph did tap a check-in notification before exporting,
but the export holds no `Notification tap routed` line (a notice-level
line, so it would have persisted). He may have force-quit and relaunched
after the tap, and `DebugLogExporter` reads `OSLogStore` with
`.currentProcessIdentifier` scope, so the tapped process's lines are not
in the file; the background journal shows a 14:41 launch that could have
been the process still alive at the tap. The owed cold-start check-in tap
(`Features/Notification_Tap_Routing.md` §9) is therefore **not evidenced**
and stays open; the next time, export before relaunching, or collect the
phone's unified log over USB (`log collect --device`, not yet a Setup.md
recipe). Not verified either:
that the five check-in reminders re-armed at 16:57:30, after the claim
broadcast but before its confirmation, were cancelled when the exit
completed (`ExitProgressionService+LiveActivity` cancels them on activity
end; no later log).

**One display finding, filed Tier 3 Exits.** The Force Move Status header
read "Network Fees 446 ₿" (317 + 129) while the activity row read −798 ₿.
Transaction 1's step showed only txid, status and block, no amount or fee,
so its fee (352 sats, **derived**) is missing from the header's sum.
**Assumed** cause: `ExitStatusDetailView_iOS.loadLinkedTransactions`
matches a wallet-origin CPFP child or the exit txid itself, and a
confirmed `ExitTxStatus` no longer carries the child, so no wallet record
is found for it. Not a money-path defect; the row's figure is right.

Moved verbatim from `Open_Follow_Ups.md` on 2026-11-10 (backlog hygiene pass, relocation only; the open entry is now a stub pointing here).

## 1. The backlog entry as ruled

- [ ] **Replace the hand-rolled exit cost estimate with
  `estimateEmergencyExitFee`** (DECIDED 2026-10-19 as a Train 2 Tier 1
  item, Christoph: "do it"; supersedes the Tier 3 "exit pre-flight" line,
  which was an addition — this is a replacement). **Premises changed at
  bark 0.8.0 (bindings v0.26.0, 2026-10-25): `fundable` is deprecated and
  no longer computed from confirmed coins, the estimate never syncs or reads
  the onchain wallet, `exitBroadcastFeeSats` already includes a `feeMargin`
  (default 1.2). Rewrite the build steps below per
  `Migrations/Bark-0.25.0-to-0.26.0/01-api-changes.md` §1.4 before
  building: compare `exitBroadcastFeeSats` against the confirmed onchain
  balance in the app; the "unconfirmed funds pass our check" argument is
  moot.** The 0.7.1 description follows for the record. Today
  `ExitView_iOS.calculateExitCost` (`:285-358`) prices a forced move
  itself: no tree-tx deduplication, guessed depth 1–3, a 1.5–2.0× CPFP
  multiplier, a 10–15 % margin, three scenarios rendered as a range by
  `ExitCostEstimateCard`, and `canAfford` checked against
  `manager.onchainBalance?.totalSat` (`:115-116`). Bark's estimator at
  `bark-0.7.1` (`bark/src/exit/estimate.rs`, read at the tag 2026-10-19)
  resolves each VTXO's real exit chain, skips confirmed txs, dedupes shared
  txids, prices in-mempool packages as RBF replacements, simulates the
  serial CPFP walk against **confirmed** coins to produce `fundable`, and
  signs a real claim tx for its weight; it returns
  `exitBroadcastFeeSats` / `claimFeeSats` / `txsToBroadcast` separately.
  So this is a correctness fix as well: unconfirmed onchain funds pass our
  check and stall bark's walk. Build: (1) protocol method + `MockBarkWallet`
  stub (`estimateEmergencyExitFee(vtxoIds:feeRateSatPerVb:destination:)`,
  on `WalletProtocol` at v0.25.0, `Bark.swift:2183`); (2) map
  `EmergencyExitFeeEstimate` into the ArkéUI model — show the two legs as
  bark splits them (broadcast paid now from Savings, claim deducted later
  from the recovered amount), `fundable` replaces `canAfford`, the
  low/mid/high scenarios and min/max transaction counts go; (3) same
  fee-rate rule as `ExitProgressionService.exitFeeRateOverride`: nil on
  mainnet, capped fast rate off mainnet (with an explicit rate bark prices
  both legs at it, matching today's approximation); (4) delete the
  weight-formula comment block at the top of `ExitView_iOS.swift`.
  **Error rule DECIDED 2026-10-19:** when the estimate throws (unknown /
  already-exited / spent / non-standard VTXO, or an FFI error) the exit is
  **not** blocked — a forced move is a recovery action; show "cost could
  not be estimated" and keep Start enabled with the warning. Today the
  estimate never fails, so this is new behaviour. Preconditions verified:
  the app passes bark's BDK-backed `OnchainWallet.default` at `Wallet.open`
  (`BarkWalletFFI+WalletLifecycle.swift:262`), which the binding requires
  (callback-backed wallets error). Caveats: slow — the binding doc says it
  syncs the onchain wallet first (doc claim, not traced in the Rust);
  latency on device not measured. Review: adversarial pass (exit money
  path), then a signet forced move on device with one unconfirmed onchain
  input to see `fundable == false` behave. Sibling sites that keep their
  own rate logic and are *not* touched: `ExitProgressionService:170-173`,
  `UnilateralExitListView_iOS:239`.

## 11. Locked VTXOs in a forced move — research for the F2 DECIDE (2026-12-09)

Question (Christoph): include locked VTXOs when the server is unreachable,
exclude them when it is reachable? Read at `bark-0.9.0`:

- **verified** — `start_exit_for_entire_wallet` takes `UNSPENT_STATES`
  (Spendable and Locked); the exit progression accepts a never-exited
  Locked VTXO like a Spendable one (`exit/mod.rs`). Bark itself does not
  refuse to exit a locked VTXO.
- **verified** — what holds a lock: a Lightning send holds its HTLC output
  VTXOs as `Locked { holder: Action }` while the payment is in flight
  (`lightning/pay.rs`); boards, rounds and offboards lock their inputs;
  seed recovery stages server-returned VTXOs as Locked and never releases
  them because they "may be spent" (`actions/mod.rs`
  `release_action_locks`, `actions/recovery.rs`).
- **verified** — bark has its own exit path for a stuck Lightning send:
  `allow_lightning_send_to_exit(hash)` opts the send into exiting its HTLCs
  once revocation has failed and the HTLC nears expiry
  (`Progress::RevocationStuck`). It is not in the Swift bindings at
  v0.28.0 (grep of the DerivedData checkout), and neither is the lock
  holder, so the app cannot tell which action holds a lock.
- **derived, not traced in code** — exiting an HTLC VTXO early pays exit
  fees for coins the server may still claim with the preimage if the
  payment went through; exiting round inputs whose forfeits were signed
  risks the server claiming them through the forfeit once the round
  completed; exiting recovery-staged VTXOs may exit already-spent coins.

Consequence for the proposal: "server unreachable" is the condition under
which none of these holders can be asked whether the coin is still ours,
so it is the worst moment to exit them blind, not the best.

PROPOSED: never pass locked VTXOs to the forced move, online or offline.
Show them as a third line on the card ("Held by a payment in progress,
n sats — not included"), and file the bindings ask for
`allow_lightning_send_to_exit` plus the lock holder, so a later change can
route stuck Lightning HTLCs through bark's own expiry-aware exit.

Not decided (Christoph, 2026-12-09): research and decide when the item is
tackled; the recommendation above is a starting point, not a ruling. The
bindings ask is filed as `Bark_Bindings_Feedback.md` §2.10 (ask 26).
